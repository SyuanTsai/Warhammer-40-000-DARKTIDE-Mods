"""Exercise the three merge paths against late remote evidence."""

import base64
import json
import os
import unittest
from types import SimpleNamespace
from unittest.mock import Mock, patch

from scripts.mod_update_orchestrate import pr
from scripts.mod_update_orchestrate.github import GitHub
from scripts.mod_update_orchestrate.private_fix import MARKER_MERGE_SKIP, publish_private
from scripts.mod_update_orchestrate.tests import test_removed_route_fix2 as fixtures
from scripts.mod_update_orchestrate.tests.test_removed_route import ENTRY, README
from scripts.mod_update_watch.issues import GitHubError

ACTIVE = "# Active\n" + ENTRY
DUPLICATE = ENTRY + README.decode()
RECEIPT = 'removedRoute: { "old": true }  '
OLD, NEW = "a" * 40, "b" * 40
NOTICE = "移除區 PR 需人工合併"
PATHS = ("Warhammer 40,000 DARKTIDE/mods/Retired", "README.md", ".hash/Retired.hash")
MARKER = "<!-- mod-update-orchestrate:pr nexus_id=123 file_id=9001 -->"


class RemotePublication:
    """A GitHub transport captures the real POST/PATCH payload and subsequent GETs."""

    def __init__(self, *, private=False, previous=False, late=False, readme=ACTIVE, live_old_body="",
                 old_label=False, label_error=False):
        self.private = private
        self.branch = "auto/private-fix/123" if private else pr.update_branch("Retired", "2")
        self.late = late
        self.readme = readme
        self.live_old_body = live_old_body
        self.old_label = old_label
        self.label_error = label_error
        self.written = None
        self.merged = False
        self.finished_discussions = False
        self.calls = []
        self.old = self.pull(self.verified(OLD), OLD) if previous else None
        self.ref = OLD if previous else ""
        with patch.dict(os.environ, {"GITHUB_REPOSITORY": "owner/mods", "GITHUB_TOKEN": "fixture"}):
            self.github = GitHub(self.transport)
        self.emit = Mock()

    def verified(self, head):
        return MARKER.replace(" -->", f" verified_head={head} route=update -->")

    def pull(self, body, sha):
        return {"number": 22, "state": "open", "draft": False, "labels": [], "node_id": "pr22",
                "head": {"sha": sha, "ref": self.branch}, "base": {"ref": "main"}, "body": body}

    def git(self, command, *args):
        if command == "ls-remote":
            if self.ref:
                return f"{self.ref}\trefs/heads/{self.branch}"
        elif command == "push":
            self.ref = NEW
        elif command == "rev-parse":
            return NEW
        elif command == "diff":
            return "README.md\0.hash/Retired.hash\0"
        return ""

    def transport(self, method, url, headers, data):
        path = url.split("/repos/owner/mods/")[-1] if "/repos/owner/mods/" in url else "/graphql"
        self.calls.append((method, path))
        if path == "pulls/22" and method == "GET":
            if self.written is None:
                body = self.verified(OLD) + self.live_old_body
                response = self.pull(body, self.ref)
                if self.old_label:
                    response["labels"] = [{"name": "needs-human"}]
            else:
                body = self.written + ("\n" + RECEIPT if self.late and self.finished_discussions else "")
                response = self.pull(body, NEW)
                if self.old_label:
                    response["labels"] = [{"name": "needs-human"}]
        elif (method, path) in (("POST", "pulls"), ("PATCH", "pulls/22")):
            self.written = json.loads(data)["body"]
            response = self.pull(self.written, NEW)
        elif path == "contents/README.md?ref=main":
            response = {"encoding": "base64", "type": "file",
                        "content": base64.b64encode(self.readme.encode()).decode("ascii")}
        elif path == "/graphql":
            self.finished_discussions = True
            response = {"data": {"node": {"reviewThreads": {
                "nodes": [], "pageInfo": {"hasNextPage": False}}}}}
        elif path == "pulls/22/merge":
            self.merged = True
            response = {"merged": True}
        elif path == "issues/22/labels":
            if self.label_error:
                return 403, {}, b"{}"
            self.old_label = True
            response = [{"name": "needs-human"}]
        else:
            raise AssertionError((method, path))
        return 200, {}, json.dumps(response).encode()

    def run(self, *, body=None):
        if not self.private:
            return pr.publish(self.git, self.github, self.old, 123, "Update", body or MARKER,
                              "auto", [], OLD, PATHS, branch=self.branch, emit=self.emit)
        with patch("scripts.mod_update_orchestrate.private_fix.commit_tree", return_value=NEW):
            return publish_private(self.git, self.github, 123, OLD, OLD, "Private", body or "new body",
                                   "auto", [], PATHS[0], PATHS[2], branch=self.branch, previous=self.old,
                                   mark=True, localization=None, changed_paths=PATHS[1:],
                                   emit=self.emit)


class FinalPublicationGuardTests(unittest.TestCase):
    def assert_refused(self, fx):
        self.assertEqual(fx.run(), 22)
        self.assertFalse(fx.merged)
        self.assertIn(NOTICE, str(fx.emit.call_args_list))

    # Scenario: A regular update gains a receipt while discussion eligibility is checked.
    # Purpose: A GET after discussions must veto publication's pending merge.
    def test_InterT10_publish_blocks_late_receipt(self):
        fx = RemotePublication(late=True)
        self.assert_refused(fx)
        self.assertGreater(fx.calls.index(("GET", "pulls/22")), fx.calls.index(("POST", "/graphql")))

    # Scenario: Update publication's checkout is ordinary while main has duplicate sections.
    # Purpose: Apply C1 to the remote README.
    def test_InterT20_publish_blocks_remote_duplicate(self):
        self.assert_refused(RemotePublication(readme=DUPLICATE))

    # Scenario: Nothing identifies a regular update as removed or paused.
    # Purpose: Preserve immediate merge and its final read order.
    def test_InterT30_publish_merges_ordinary_update(self):
        fx = RemotePublication()
        self.assertEqual(fx.run(), 22)
        self.assertTrue(fx.merged)
        self.assertEqual(fx.calls[-4:], [("POST", "/graphql"), ("GET", "pulls/22"),
                                        ("GET", "contents/README.md?ref=main"), ("PUT", "pulls/22/merge")])

    # Scenario: A private PR starts untagged and the live GET gains a malformed receipt.
    # Purpose: The write response cannot authorize private auto merge.
    def test_InterT40_private_blocks_late_receipt(self):
        self.assert_refused(RemotePublication(private=True, late=True))

    # Scenario: Private fix runs with an ordinary historical checkout and remote duplicate.
    # Purpose: Read main rather than trusting the earlier after commit.
    def test_InterT50_private_blocks_remote_duplicate(self):
        self.assert_refused(RemotePublication(private=True, readme=DUPLICATE))

    # Scenario: Private fix marker PR has a matching head and no manual merge evidence.
    # Purpose: The same final observations still run, but a PR that records private_fix_commit
    # always waits for a human (the ordinary-update merge order stays covered by InterT30).
    def test_InterT60_private_marker_keeps_final_observations_without_merge(self):
        fx = RemotePublication(private=True)
        self.assertEqual(fx.run(), 22)
        self.assertFalse(fx.merged)
        self.assertNotIn(("PUT", "pulls/22/merge"), fx.calls)
        self.assertEqual(fx.calls[-3:], [("POST", "/graphql"), ("GET", "pulls/22"),
                                        ("GET", "contents/README.md?ref=main")])
        last_read = len(fx.calls) - 1 - fx.calls[::-1].index(("GET", "contents/README.md?ref=main"))
        self.assertFalse([call for call in fx.calls[last_read + 1:]
                          if call[0] in ("PUT", "PATCH", "POST") and call[1].startswith("pulls/22")])
        self.assertIn(MARKER_MERGE_SKIP, str(fx.emit.call_args_list))

    # Scenario: The latest PR has needs-human but carries no receipt.
    # Purpose: The label alone vetoes auto merge.
    def test_InterT70_publish_blocks_live_needs_human_label(self):
        self.assert_refused(RemotePublication(old_label=True))


class ReceiptPreservationTests(unittest.TestCase):
    def assert_preserved(self, private):
        fx = RemotePublication(private=private, previous=True, live_old_body="\r\n" + RECEIPT)
        self.assertEqual(fx.run(), 22)
        self.assertIn(RECEIPT, fx.written.splitlines())
        self.assertTrue(fx.old_label)
        self.assertFalse(fx.merged)
        self.assertLess(fx.calls.index(("GET", "pulls/22")), fx.calls.index(("PATCH", "pulls/22")))

    # Scenario: Only the immediately reread old update PR contains the receipt.
    # Purpose: The real PATCH body preserves its exact original text and manual label.
    def test_InterT10_publish_patch_preserves_receipt(self):
        self.assert_preserved(False)

    # Scenario: A private-fix PATCH would overwrite an existing removed-route receipt.
    # Purpose: Apply the same preservation rule to the second publication path.
    def test_InterT20_private_patch_preserves_receipt(self):
        self.assert_preserved(True)

    # Scenario: The old receipt PR needs a label but GitHub rejects setting it.
    # Purpose: Stop either publisher before overwriting protected evidence.
    def test_InterT30_label_failure_stops_republication(self):
        for private in (False, True):
            with self.subTest(private=private):
                fx = RemotePublication(private=private, previous=True, live_old_body="\n" + RECEIPT,
                                       label_error=True)
                with self.assertRaisesRegex(GitHubError, "needs-human"):
                    fx.run()
                self.assertNotIn(("PATCH", "pulls/22"), fx.calls)
                self.assertFalse(fx.merged)

    # Scenario: The candidate and live prior PR have different receipts.
    # Purpose: Keep the old body rather than replacing it with conflicting evidence.
    def test_InterT40_conflicting_receipts_stop_republication(self):
        valid = ('removedRoute: {"readmeSection":"移除的MOD",'
                 '"deletionCommit":"' + OLD + '","baselineCommit":"' + NEW +
                 '","baselineFiles":{"Retired.mod":"' + "e" * 64 + '"}}')
        for private in (False, True):
            with self.subTest(private=private):
                fx = RemotePublication(private=private, previous=True, live_old_body="\n" + RECEIPT)
                with self.assertRaisesRegex(ValueError, "removedRoute"):
                    fx.run(body=MARKER + "\n" + valid)
                self.assertNotIn(("PATCH", "pulls/22"), fx.calls)


class FinalWorkerGuardTests(unittest.TestCase):
    setUp = fixtures.RemovedRouteMergeCheckTests.setUp
    open_pulls = fixtures.RemovedRouteMergeCheckTests.open_pulls
    cli = fixtures.RemovedRouteMergeCheckTests.cli
    merge = fixtures.RemovedRouteMergeCheckTests.merge

    def prepare(self, *, late=False, readme=ACTIVE):
        self.readme.write_text(ACTIVE, encoding="utf-8")
        self.pull["body"] = self.listed["body"] = self.marker
        self.enterContext(patch("scripts.mod_update_orchestrate.main.registry_mod",
                                return_value=SimpleNamespace(name="Retired")))

        def review_state(number):
            self.github.discussions_resolved.assert_called_once()
            return self.marker + ("\n" + RECEIPT if late else ""), frozenset()

        self.github.pull_review_state.side_effect = review_state
        self.github.main_readme.side_effect = lambda: readme

    # Scenario: The worker initially reads an ordinary PR before the receipt arrives.
    # Purpose: A stale initial PR read cannot authorize merge.
    def test_InterT10_worker_blocks_late_receipt(self):
        self.prepare(late=True)
        code, output = self.merge(route="update")
        self.assertEqual(code, 0, output)
        self.assertIn(NOTICE, output)
        self.github.merge_pr.assert_not_called()

    # Scenario: Checkout is ordinary, but current main contains an active/removed duplicate.
    # Purpose: Reject the PR from fresh main's C1 result.
    def test_InterT20_worker_blocks_remote_duplicate(self):
        self.prepare(readme=DUPLICATE)
        code, output = self.merge(route="update")
        self.assertEqual(code, 0, output)
        self.assertIn(NOTICE, output)
        self.github.merge_pr.assert_not_called()

    # Scenario: Both remote identities remain ordinary through the final guard.
    # Purpose: Preserve the worker's verified-head merge and read the live PR again.
    def test_InterT30_worker_merges_ordinary_update(self):
        self.prepare()
        code, output = self.merge(route="update")
        self.assertEqual(code, 0, output)
        self.github.pull_review_state.assert_called_once_with(22)
        self.github.main_readme.assert_called_once_with()
        self.github.merge_pr.assert_called_once_with(22, self.head)
