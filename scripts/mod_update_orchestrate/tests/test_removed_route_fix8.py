"""Regression coverage for README bytes and removed-route PR republication."""

import unittest
from unittest.mock import patch

from scripts.mod_update_orchestrate import pr
from scripts.mod_update_orchestrate.records import has_removed_route_receipt, mentions_removed_route
from scripts.mod_update_orchestrate.tests import test_removed_route as lifecycle
from scripts.mod_update_orchestrate.tests import test_removed_route_fix6 as remote
from scripts.mod_update_orchestrate.tests.test_removed_route_fix7 import receipt
from scripts.mod_update_watch.issues import GitHubError


class RestoredReadmeTests(unittest.TestCase):
    setUp = lifecycle.RemovedRouteTests.setUp
    write_old = lifecycle.RemovedRouteTests.write_old
    remove_old = lifecycle.RemovedRouteTests.remove_old
    commit = lifecycle.RemovedRouteTests.commit
    execute = lifecycle.RemovedRouteTests.execute

    def restore_mod(self):
        self.write_old()
        hashes = self.root / ".hash"
        hashes.mkdir()
        (hashes / "Retired.hash").write_text("nexus_id=123\nrepo_directory=Retired\nversion=1\n", encoding="utf-8")
        self.commit("Manually merge the restoration")

    def test_next_update_rejects_unrelated_readme_bytes(self):
        self.restore_mod()
        self.execute(route="update", readme_tamper=True)
        self.assertFalse(self.published)
        self.assertTrue(any("C7" in line for line in self.logs), self.logs)

    def test_next_update_rejects_line_ending_rewrite(self):
        self.restore_mod()
        update = lifecycle.p.update_readme

        def rewrite_endings(*args, **kwargs):
            result = update(*args, **kwargs)
            self.readme.write_bytes(self.readme.read_bytes().replace(b"\r\n", b"\n"))
            return result

        with patch.object(lifecycle.p, "update_readme", side_effect=rewrite_endings):
            self.execute(route="update")
        self.assertFalse(self.published)
        self.assertTrue(any("C7" in line for line in self.logs), self.logs)

    def test_next_update_accepts_intended_changes(self):
        self.restore_mod()
        self.execute(route="update")
        published, = self.published
        self.assertIn(b"Version 2\r\n", published["readme"])
        self.assertTrue(published["options"]["removed_review"])
        self.assertNotIn("keep_checkout", published["options"])


class ReceiptTests(unittest.TestCase):
    def test_emphasized_receipts_parse_and_block_auto_merge(self):
        _, payload = receipt().split(": ", 1)
        for line in (f"**removedRoute:** {payload}", f"**removedRoute**: {payload}",
                     f"__removedRoute:__ {payload}", f"*removedRoute*: {payload}",
                     f"> - **`removedRoute: {payload}`**"):
            with self.subTest(line=line):
                self.assertTrue(mentions_removed_route(line))
                self.assertTrue(has_removed_route_receipt(line))
                publication = remote.RemotePublication(late=True)
                with patch.object(remote, "RECEIPT", line):
                    publication.run()
                self.assertFalse(publication.merged)

    def test_unparseable_live_mention_is_preserved_and_blocks_merge(self):
        line = "Reviewer flagged `removedRoute` without the receipt JSON."
        self.assertTrue(mentions_removed_route(line))
        self.assertFalse(has_removed_route_receipt(line))
        publication = remote.RemotePublication(previous=True, live_old_body="\n" + line)
        publication.run()
        self.assertIn(line, publication.written.splitlines())
        self.assertTrue(publication.old_label)
        self.assertFalse(publication.merged)


class PublicationRaceTests(unittest.TestCase):
    def test_reviewed_republication_keeps_a_human_added_receipt(self):
        line = "**removedRoute:** reviewed by a human  "
        publication = remote.RemotePublication(previous=True, live_old_body="\n\n" + line)
        pr.publish(publication.git, publication.github, publication.old, 123, "Update", remote.MARKER,
                   "manual", [], remote.OLD, remote.PATHS, branch=publication.branch, review={"units": []})
        self.assertIn(line, publication.written.splitlines())
        self.assertIn("<!-- reviewed-translation-v1 ", publication.written)
        self.assertTrue(publication.old_label)
        self.assertFalse(publication.merged)

    def test_receipt_added_after_post_push_read_is_preserved(self):
        line = "**removedRoute:** human evidence"
        for private in (False, True):
            with self.subTest(private=private):
                publication = remote.RemotePublication(private=private, previous=True)
                read = publication.github.pull_review_state

                def read_then_edit(number):
                    snapshot = read(number)
                    if publication.ref == remote.NEW and not publication.live_old_body:
                        publication.live_old_body = "\n" + line
                    return snapshot

                with patch.object(publication.github, "pull_review_state", side_effect=read_then_edit):
                    publication.run()
                self.assertIn(line, publication.written.splitlines())
                self.assertTrue(publication.old_label)
                self.assertFalse(publication.merged)

    def test_disappeared_receipt_stops_publication(self):
        for private in (False, True):
            with self.subTest(private=private):
                publication = remote.RemotePublication(private=private, previous=True,
                                                       live_old_body="\n" + remote.RECEIPT)
                read = publication.github.pull_review_state

                def drop_receipt(number):
                    body, labels = read(number)
                    return (body.replace(remote.RECEIPT, "") if publication.written else body), labels

                with patch.object(publication.github, "pull_review_state", side_effect=drop_receipt):
                    with self.assertRaisesRegex(GitHubError, "removedRoute"):
                        publication.run()
                self.assertTrue(publication.old_label)
                self.assertFalse(publication.merged)
