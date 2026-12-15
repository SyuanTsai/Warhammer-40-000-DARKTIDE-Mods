"""Regression coverage for removed-route evidence and staged README bytes."""

import json
import unittest
from unittest.mock import Mock, patch

from scripts.mod_update_orchestrate import pr
from scripts.mod_update_orchestrate.records import has_removed_route_receipt, removed_route_lines
from scripts.mod_update_orchestrate.tests import test_removed_route as fixture
from scripts.mod_update_orchestrate.tests import test_removed_route_fix6 as old
from scripts.mod_update_watch.issues import GitHubError


FORMATS = (
    ("plain", "removedRoute: {}"),
    ("indent", "  \tremovedRoute: {}"),
    ("dash", "- removedRoute: {}"),
    ("asterisk", "* removedRoute: {}"),
    ("plus", "+ removedRoute: {}"),
    ("number", "  42. removedRoute: {}"),
    ("paren", "8) removedRoute: {}"),
    ("quote", "> removedRoute: {}"),
    ("nested quote", ">> > removedRoute: {}"),
    ("inline code", "`removedRoute: {}`"),
    ("key code", "`removedRoute`: {}"),
    ("fence", "~~~json\nremovedRoute: {}\n~~~"),
    ("case", "rEmOvEdRoUtE: {}"),
    ("nested formatting", "> 4. ``REMOVEDROUTE: {} ``  "),
)


def receipt():
    return "removedRoute: " + json.dumps({
        "readmeSection": "移除的MOD", "deletionCommit": old.OLD, "baselineCommit": old.NEW,
        "baselineFiles": {"Retired.mod": "e" * 64},
    }, ensure_ascii=False)


class Publication(old.RemotePublication):
    def __init__(self, *, fail_read=None, **kwargs):
        self.fail_read = fail_read
        super().__init__(**kwargs)

    def transport(self, method, url, headers, data):
        endpoint = url.split("/repos/owner/mods/")[-1]
        if (method, endpoint) == ("GET", self.fail_read):
            self.calls.append((method, endpoint))
            return 503, {}, b"{}"
        return super().transport(method, url, headers, data)


class ReceiptFormatTests(unittest.TestCase):
    # Scenario: A receipt uses Markdown wrappers with arbitrary payload content.
    # Purpose: Recognize each supported syntax and preserve only the original evidence lines.
    def test_UnitT10_detection_preserves_original_receipt_lines(self):
        for name, source in FORMATS:
            with self.subTest(format=name):
                expected = tuple(line for line in source.splitlines() if "removedroute:" in line.lower()
                                 or "removedroute`:" in line.lower())
                self.assertEqual(removed_route_lines(source), expected)
        self.assertEqual(removed_route_lines("A description mentions removedRoute: here."), ())

    # Scenario: A generated receipt has a valid payload inside Markdown.
    # Purpose: Publication reuses the same detection for validation and rejects an invalid payload.
    def test_UnitT20_publication_validates_wrapped_receipt_payload(self):
        self.assertTrue(has_removed_route_receipt("> - `" + receipt() + "`"))
        self.assertFalse(has_removed_route_receipt("> - `removedRoute: {}`"))

    # Scenario: A first publication has a malformed Markdown receipt.
    # Purpose: Fail closed before changing the branch or writing the PR.
    def test_InterT30_first_publication_rejects_invalid_wrapped_receipt(self):
        publication = Publication()
        with self.assertRaisesRegex(ValueError, "removedRoute"):
            publication.run(body=old.MARKER + "\n> - `removedRoute: {}`")
        self.assertEqual(publication.ref, "")
        self.assertIsNone(publication.written)

    # Scenario: An old PR contains only Markdown evidence and has no human review label.
    # Purpose: Reissue both PR types with the exact old line and manual review.
    def test_InterT40_markdown_receipt_is_preserved_by_both_publishers(self):
        line = "> 3. `ReMoVeDrOuTe: invalid`  "
        for private in (False, True):
            with self.subTest(private=private):
                publication = Publication(private=private, previous=True, live_old_body="\n" + line)
                publication.run()
                self.assertIn(line, publication.written.splitlines())
                self.assertTrue(publication.old_label)
                self.assertFalse(publication.merged)

    # Scenario: The live PR has only indented and quoted receipt evidence.
    # Purpose: Detect manual status through the shared final-guard recognizer.
    def test_InterT50_guard_blocks_markdown_evidence(self):
        publication = Publication(late=True)
        with patch.object(old, "RECEIPT", "> - `ReMoVeDrOuTe: broken`"):
            publication.run()
        self.assertFalse(publication.merged)
        self.assertIn(old.NOTICE, str(publication.emit.call_args_list))


class RepublicationTests(unittest.TestCase):
    # Scenario: A preexisting receipt needs a label that the server refuses.
    # Purpose: Both publishers leave the remote head and PR body unchanged.
    def test_InterT10_label_failure_does_not_move_either_remote_head(self):
        for private in (False, True):
            with self.subTest(private=private):
                publication = Publication(private=private, previous=True, live_old_body="\n" + old.RECEIPT,
                                          label_error=True)
                with self.assertRaisesRegex(GitHubError, "needs-human"):
                    publication.run()
                self.assertEqual(publication.ref, old.OLD)
                self.assertIsNone(publication.written)

    # Scenario: The existing receipt exceeds the remaining PR body budget.
    # Purpose: Abort either reissue before pushing its branch.
    def test_InterT20_oversize_receipt_does_not_move_either_remote_head(self):
        for private in (False, True):
            with self.subTest(private=private):
                publication = Publication(private=private, previous=True,
                                          live_old_body="\nremovedRoute: " + "x" * 65536)
                with self.assertRaisesRegex(ValueError, "removedRoute"):
                    publication.run()
                self.assertEqual(publication.ref, old.OLD)
                self.assertIsNone(publication.written)

    # Scenario: Another receipt appears after push and before the existing body is overwritten.
    # Purpose: Reread twice and retain both preflight and newly added evidence.
    def test_InterT30_receipt_added_after_push_is_also_preserved(self):
        first, late = "removedRoute: old", "> removedRoute: later"
        for private in (False, True):
            with self.subTest(private=private):
                publication = Publication(private=private, previous=True, live_old_body="\n" + first,
                                          old_label=True)
                run_git = publication.git

                def git(command, *args):
                    result = run_git(command, *args)
                    if command == "push":
                        self.assertIn(("GET", "pulls/22"), publication.calls)
                        publication.live_old_body += "\n" + late
                    return result

                publication.git = git
                publication.run()
                self.assertEqual(publication.ref, old.NEW)
                self.assertIn(first, publication.written.splitlines())
                self.assertIn(late, publication.written.splitlines())
                self.assertEqual(publication.calls[:5], [("GET", "pulls/22")] * 3
                                 + [("PATCH", "pulls/22"), ("GET", "pulls/22")])
                self.assertFalse(publication.merged)

    # Scenario: A first receipt appears after push while the earlier snapshot was ordinary.
    # Purpose: The second read preserves the new evidence even with no previously saved lines.
    def test_InterT40_first_receipt_added_after_push_is_preserved(self):
        for private in (False, True):
            with self.subTest(private=private):
                publication = Publication(private=private, previous=True)
                run_git = publication.git

                def git(command, *args):
                    result = run_git(command, *args)
                    if command == "push":
                        publication.live_old_body = "\n- " + old.RECEIPT
                    return result

                publication.git = git
                publication.run()
                self.assertIn("- " + old.RECEIPT, publication.written.splitlines())
                self.assertTrue(publication.old_label)
                self.assertFalse(publication.merged)

    # Scenario: A candidate brings its own receipt to a formerly ordinary PR and cannot set the label.
    # Purpose: Set the required label before publishing the new head even when the prior body had no receipt.
    def test_InterT50_new_candidate_receipt_requires_label_before_push(self):
        for private in (False, True):
            with self.subTest(private=private):
                publication = Publication(private=private, previous=True, label_error=True)
                with self.assertRaisesRegex(GitHubError, "needs-human"):
                    publication.run(body=old.MARKER + "\n" + receipt())
                self.assertEqual(publication.ref, old.OLD)
                self.assertIsNone(publication.written)


class GuardReadFailureTests(unittest.TestCase):
    # Scenario: Either final read returns HTTP 503 for an otherwise ordinary private PR.
    # Purpose: Skip normally without persisting a manual label from temporary read failure.
    def test_InterT10_private_guard_read_failure_does_not_label(self):
        for endpoint in ("pulls/22", "contents/README.md?ref=main"):
            with self.subTest(endpoint=endpoint):
                publication = Publication(private=True, fail_read=endpoint)
                self.assertEqual(publication.run(), 22)
                self.assertFalse(publication.merged)
                self.assertFalse(publication.old_label)
                self.assertNotIn(("POST", "issues/22/labels"), publication.calls)
                self.assertIn("無法確認即時資料", str(publication.emit.call_args_list))

    # Scenario: The guard confirms a receipt, without a preexisting human label.
    # Purpose: Verified evidence still permits the private publisher to add its human label.
    def test_InterT20_private_guard_confirmed_receipt_labels(self):
        publication = Publication(private=True, late=True)
        self.assertEqual(publication.run(), 22)
        self.assertFalse(publication.merged)
        self.assertTrue(publication.old_label)
        self.assertIn(("POST", "issues/22/labels"), publication.calls)


class FrozenReadmeTests(unittest.TestCase):
    setUp = fixture.RemovedRouteTests.setUp
    write_old = fixture.RemovedRouteTests.write_old
    remove_old = fixture.RemovedRouteTests.remove_old
    commit = fixture.RemovedRouteTests.commit
    execute = fixture.RemovedRouteTests.execute

    def prepare(self, *, checkout_crlf):
        normalized = fixture.README.replace(b"\r\n", b"\n")
        self.readme.write_bytes(normalized)
        self.base = self.commit("LF readme blob")
        self.git("config", "core.autocrlf", "true")
        if checkout_crlf:
            # Simulate the working-tree bytes produced by a CRLF checkout.
            self.readme.write_bytes(normalized.replace(b"\n", b"\r\n"))
        self.assertNotIn(b"\r\n", self.git("cat-file", "blob", f"{self.base}:README.md", raw=True))
        self.assertEqual(b"\r\n" in self.readme.read_bytes(), checkout_crlf)

    def accept_simulated_checkout(self):
        # Keep real Git staging and blob reads. Only the synthetic checkout status is substituted.
        run_git = self.git
        self.git = lambda *args, **kwargs: (
            "" if args == ("status", "--porcelain", "--untracked-files=all") else run_git(*args, **kwargs))

    # Scenario: An LF base checks out as CRLF (core.autocrlf=true) before a removed update.
    # Purpose: The edit starts from the base blob, so checkout newlines never reach the staged README.
    def test_InterT10_crlf_checkout_keeps_lf_base_bytes(self):
        self.prepare(checkout_crlf=True)
        self.accept_simulated_checkout()
        self.execute()
        self.assertEqual(len(self.published), 1, self.logs)
        self.assertNotIn(b"\r\n", self.published[0]["readme"])
        self.assertIn("- 移除原因：keep exactly\n".encode(), self.published[0]["readme"])

    # Scenario: The same LF base has equivalent working bytes under core.autocrlf=true.
    # Purpose: With no newline changes, the allowed metadata updates pass C7.
    def test_InterT20_lf_staged_metadata_passes_with_autocrlf_enabled(self):
        self.prepare(checkout_crlf=False)
        self.execute()
        self.assertEqual(len(self.published), 1, self.logs)
        self.assertNotIn(b"\r\n", self.published[0]["readme"])

    # Scenario: Git attributes normalize the staged README even though its working bytes are CRLF.
    # Purpose: Publish from the LF base blob rather than the working file's line endings.
    def test_InterT25_normalized_index_is_used_instead_of_crlf_worktree(self):
        self.prepare(checkout_crlf=False)
        (self.root / ".gitattributes").write_text("README.md text eol=lf\n", encoding="utf-8")
        self.base = self.commit("normalize staged README")
        self.readme.write_bytes(self.readme.read_bytes().replace(b"\n", b"\r\n"))
        self.accept_simulated_checkout()
        self.execute()
        self.assertEqual(len(self.published), 1, self.logs)
        self.assertNotIn(b"\r\n", self.published[0]["readme"])

    # Scenario: Only the final staged README has unauthorized bytes.
    # Purpose: Publication validates the exact index blob even if the worktree passed earlier.
    def test_UnitT30_publish_rejects_changed_index_blob(self):
        base = fixture.README.replace(b"\r\n", b"\n")

        def git(command, *args, **kwargs):
            if command == "diff":
                return "README.md\0"
            if command == "cat-file":
                return base if args[-1] == f"{old.OLD}:README.md" else base.replace(b"keep exactly", b"changed")
            if command == "hash-object":
                return old.NEW
            return ""

        github = Mock()
        github.write_pr.return_value = {
            "number": 22, "head": {"sha": old.NEW, "ref": pr.update_branch("Retired", "2")},
            "body": old.MARKER.replace(" -->", f" verified_head={old.NEW} route=update -->"),
            "base": {"ref": "main"}, "state": "open", "draft": False, "labels": [],
        }
        git = Mock(side_effect=git)
        with patch.object(pr, "commit_tree", return_value=old.NEW):
            with self.assertRaisesRegex(ValueError, "C7"):
                pr.publish(git, github, None, 123, "Removed", old.MARKER + "\n" + receipt(),
                           "manual", [], old.OLD, old.PATHS, branch=pr.update_branch("Retired", "2"),
                           keep_checkout=True)
        self.assertFalse(any(item.args[0] == "push" for item in git.call_args_list))
        github.write_pr.assert_not_called()


class RemovedOwnershipTests(unittest.TestCase):
    setUp = fixture.RemovedRouteTests.setUp
    write_old = fixture.RemovedRouteTests.write_old
    remove_old = fixture.RemovedRouteTests.remove_old
    commit = fixture.RemovedRouteTests.commit

    def prepare_hash(self, fields):
        hashes = self.root / ".hash"
        hashes.mkdir()
        (hashes / "Other.hash").write_text(fields, encoding="utf-8")
        self.enterContext(patch.object(fixture.p, "removed_baseline", return_value="baseline"))

    # Scenario: An unrelated hash has no filename and the candidate name is all Chinese.
    # Purpose: Empty ASCII normalizations do not establish a collision.
    def test_UnitT10_no_filename_does_not_claim_chinese_directory(self):
        self.prepare_hash("nexus_id=999\nmod=Other\nrepo_directory=Other\n")
        mod, baseline = fixture.p.removed_mod(self.root, self.git, self.base, 123, "體統")
        self.assertEqual((mod.directory, baseline), ("體統", "baseline"))

    # Scenario: Unrelated Chinese names occur in both a README heading and a filename.
    # Purpose: Do not equate distinct non-ASCII originals through empty normalization.
    def test_UnitT20_distinct_chinese_names_do_not_collide(self):
        self.prepare_hash("nexus_id=999\nmod=其他\nfilename=其他-999.zip\n")
        self.readme.write_bytes(self.readme.read_bytes() +
                                "\n### [不同](https://www.nexusmods.com/warhammer40kdarktide/mods/99)\n".encode())
        mod, _ = fixture.p.removed_mod(self.root, self.git, self.base, 123, "體統")
        self.assertEqual(mod.directory, "體統")

    # Scenario: The existing hash mod field really matches the non-ASCII candidate.
    # Purpose: Retain exact, case-insensitive ownership when normalization is empty.
    def test_UnitT30_same_chinese_original_blocks_c5(self):
        self.prepare_hash("nexus_id=999\nmod=體統\n")
        with self.assertRaisesRegex(ValueError, "C5"):
            fixture.p.removed_mod(self.root, self.git, self.base, 123, "體統")

    # Scenario: ASCII originals differ in punctuation but normalize to the same nonempty name.
    # Purpose: Keep established ASCII ownership checks while rejecting empty aliases.
    def test_UnitT40_matching_ascii_alias_blocks_c5(self):
        self.prepare_hash("nexus_id=999\nmod=A B\n")
        with self.assertRaisesRegex(ValueError, "C5"):
            fixture.p.removed_mod(self.root, self.git, self.base, 123, "A-B")
