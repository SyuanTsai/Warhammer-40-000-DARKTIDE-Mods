"""Regression coverage for deferred auto merge of removed-route updates."""
import copy
import io
import json
import os
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import Mock, patch

from scripts.mod_update_orchestrate.main import main
from scripts.mod_update_orchestrate.pr import UNRESOLVED_THREADS, update_branch
from scripts.mod_update_orchestrate.tests.test_pipeline import comment, issue, marker
from scripts.mod_update_orchestrate.tests.test_removed_route import ENTRY, README


class RemovedRouteMergeCheckTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.readme = self.root / "README.md"
        self.readme.write_bytes(README)
        self.head = "a" * 40
        self.branch = update_branch("Retired", "2")
        self.ref = f"refs/heads/{self.branch}"
        self.receipt = {
            "readmeSection": "移除的MOD", "deletionCommit": "b" * 40,
            "baselineCommit": "c" * 40, "baselineFiles": {"Retired.mod": "d" * 64},
        }
        self.marker = (f"<!-- mod-update-orchestrate:pr nexus_id=123 file_id=9001 "
                       f"verified_head={self.head} route=update -->")
        self.pull = {
            "number": 22, "state": "open", "draft": False, "labels": [],
            "head": {"ref": self.branch, "sha": self.head}, "base": {"ref": "main"},
            "body": self.marker + "\n\nremovedRoute: " + json.dumps(self.receipt),
        }
        self.listed = copy.deepcopy(self.pull)
        self.github = Mock()
        self.github.list_open_issues.return_value = [issue()]
        self.github.issue.return_value = issue()
        self.github.comments.return_value = [comment(marker())]
        self.github.pulls.side_effect = self.open_pulls
        self.github.pull.return_value = self.pull
        self.github.discussions_resolved.return_value = True
        self.git = Mock(return_value=f"{self.head}\t{self.ref}")
        self.enterContext(patch.dict(os.environ, {}, clear=True))
        self.enterContext(patch("scripts.mod_update_orchestrate.main.GitHub", return_value=self.github))
        self.enterContext(patch("scripts.mod_update_orchestrate.main.run_git", self.git))

    def open_pulls(self, branch):
        if self.listed and branch == self.listed["head"]["ref"]:
            return [self.listed]
        return []

    def cli(self, *args):
        stdout = io.StringIO()
        with redirect_stdout(stdout):
            result = main(list(args), root=self.root)
        return result, stdout.getvalue()

    def discover(self, mode="auto"):
        code, output = self.cli("discover", "--review-mode", mode)
        self.assertEqual(code, 0, output)
        lines = output.splitlines()
        return json.loads(lines[-1])["include"], lines[:-1]

    def merge(self, *, route="new", mode="auto"):
        return self.cli("process", "--merge-check", "--route", route, "--review-mode", mode,
                        "--nexus-id", "123", "--file-id", "9001", "--issue", "7")

    # Scenario: A removed update has an open, verified versioned PR.
    # Purpose: Schedule the workflow handoff without queuing another build.
    def test_InterT10_discover_queues_removed_merge_check(self):
        matrix, notes = self.discover()
        self.assertEqual(notes, [])
        self.assertEqual([(row["route"], row["action"]) for row in matrix], [("new", "merge-check")])

    # Scenario: Workflow sends route=new plus --merge-check.
    # Purpose: Read the versioned PR, verify its Git head and merge it as an update.
    def test_InterT20_cli_merges_verified_removed_update(self):
        code, output = self.merge()
        self.assertEqual(code, 0)
        self.assertIn("已合併", output)
        self.github.pulls.assert_any_call(self.branch)
        self.git.assert_called_once_with(self.root, "ls-remote", "--heads", "origin", self.ref)
        self.github.merge_pr.assert_called_once_with(22, self.head)

    # Scenario: The same PR is discovered in manual mode.
    # Purpose: Leave the merge decision to the reviewer.
    def test_InterT30_manual_mode_leaves_pr_open(self):
        self.assertEqual(self.discover("manual"), ([], []))
        self.assertEqual(self.merge(mode="manual"), (0, "目前為 manual 審查模式，略過合併檢查。\n"))
        self.github.merge_pr.assert_not_called()

    # Scenario: The versioned PR is absent.
    # Purpose: Queue the initial update and never queue a merge-check without a PR.
    def test_InterT40_no_open_pr_queues_only_initial_update(self):
        self.listed = None
        matrix, notes = self.discover()
        self.assertEqual(notes, [])
        self.assertEqual([(row["route"], row["action"]) for row in matrix], [("new", "update")])
        self.github.merge_pr.assert_not_called()

    # Scenario: An ordinary new MOD has an open legacy PR.
    # Purpose: Preserve the existing discovery and merge-check results verbatim.
    def test_InterT50_ordinary_new_pr_remains_manual(self):
        self.readme.write_text("# Active\n", encoding="utf-8")
        self.pull["head"]["ref"] = "auto/mod-update/123"
        self.pull["body"] = self.marker.replace("route=update", "route=new")
        self.listed = copy.deepcopy(self.pull)
        self.assertEqual(self.discover(), ([], []))
        self.assertEqual(self.merge(), (0, "PR #22 略過自動合併，PR 標記為 route=new。\n"))
        self.github.merge_pr.assert_not_called()

    # Scenario: The same Nexus ID appears twice in the removed section.
    # Purpose: Reject C1 in discovery and when an earlier matrix reaches the worker.
    def test_InterT60_duplicate_removed_id_blocks_both_entry_points(self):
        self.readme.write_bytes(README + b"\n# Removed entry repeated\n" + ENTRY.encode())
        matrix, notes = self.discover()
        code, output = self.merge()
        self.assertEqual(matrix, [])
        self.assertIn("C1", "\n".join(notes))
        self.assertEqual(code, 0)
        self.assertIn("C1", output)
        self.github.merge_pr.assert_not_called()

    # Scenario: The live PR loses the removed-route receipt after discovery.
    # Purpose: Deny merge when live evidence no longer identifies a removed update.
    def test_InterT70_live_pr_receipt_is_required(self):
        self.pull["body"] = self.marker
        code, output = self.merge()
        self.assertEqual(code, 0)
        self.assertIn("removedRoute", output)
        self.github.merge_pr.assert_not_called()

    # Scenario: The versioned PR never had an authentic removed-route receipt.
    # Purpose: Preserve fix1 deduplication for ordinary or malformed PR bodies.
    def test_InterT75_invalid_receipt_is_not_scheduled(self):
        for body in (self.marker + "\nremovedRoute: {}", self.pull["body"] + "\nremovedRoute: {}"):
            with self.subTest(body=body):
                self.listed["body"] = body
                self.assertEqual(self.discover(), ([], []))

    # Scenario: The PR has a removed-route receipt but is on the legacy branch.
    # Purpose: Require the versioned update branch in discovery and at merge time.
    def test_InterT78_legacy_branch_does_not_qualify(self):
        self.pull["head"]["ref"] = "auto/mod-update/123"
        self.listed = copy.deepcopy(self.pull)
        self.git.return_value = f"{self.head}\trefs/heads/auto/mod-update/123"
        self.assertEqual(self.discover(), ([], []))
        code, output = self.merge()
        self.assertEqual(code, 0)
        self.assertIn("版本分支", output)
        self.github.merge_pr.assert_not_called()

    # Scenario: The removed update still has unresolved review discussions.
    # Purpose: Keep the existing pause message and note instead of merging.
    def test_InterT80_unresolved_threads_use_existing_update_pause(self):
        self.github.discussions_resolved.return_value = False
        code, output = self.merge()
        self.assertEqual((code, output), (0, f"PR #22 略過自動合併，{UNRESOLVED_THREADS}\n"))
        self.github.note.assert_called_once_with(22, "auto-merge", UNRESOLVED_THREADS)
        self.github.merge_pr.assert_not_called()
