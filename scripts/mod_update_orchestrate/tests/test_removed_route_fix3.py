"""Fail-closed merge identity and independent removed-route receipt checks."""
import copy
import json
import unittest
from types import SimpleNamespace
from unittest.mock import patch

from scripts.mod_update_orchestrate.records import has_removed_route_receipt
from scripts.mod_update_orchestrate.tests import test_removed_route_fix2 as fixtures
from scripts.mod_update_orchestrate.tests.test_pipeline import comment, issue, marker
from scripts.mod_update_orchestrate.tests.test_removed_route import ENTRY, README


class RemovedMergeIdentityTests(unittest.TestCase):
    setUp = fixtures.RemovedRouteMergeCheckTests.setUp
    cli = fixtures.RemovedRouteMergeCheckTests.cli
    discover = fixtures.RemovedRouteMergeCheckTests.discover
    merge = fixtures.RemovedRouteMergeCheckTests.merge

    def open_pulls(self, branch):
        if self.listed and (branch is None or branch == self.listed["head"]["ref"]):
            return [self.listed]
        return []

    def registered(self):
        return self.enterContext(patch(
            "scripts.mod_update_orchestrate.main.registry_mod",
            return_value=SimpleNamespace(name="Retired")))

    def unknown(self):
        self.github.issue.return_value = issue().copy()
        self.github.issue.return_value["body"] = issue()["body"].replace(
            "latest_file_id=9001", "latest_file_id=unknown")
        self.github.list_open_issues.return_value = [self.github.issue.return_value]

    def assert_blocked(self, *, route="new", reason=None):
        # When
        code, output = self.merge(route=route)
        # Then
        self.assertIn(code, (0, 1))
        self.github.merge_pr.assert_not_called()
        if reason:
            self.assertIn(reason, output)
        return output

    # Scenario: An active entry is added while a removed version PR is open.
    # Purpose: Recheck C1 even if discovery now classifies the MOD as update.
    def test_InterT10_active_duplicate_blocks_update_worker(self):
        # Given
        self.readme.write_bytes(ENTRY.encode() + README)
        self.registered()
        self.assert_blocked(route="update", reason="C1")

    # Scenario: Two removed entries coexist and a restored hash gives route=update.
    # Purpose: Fail closed on removed duplicates regardless of matrix route.
    def test_InterT15_removed_duplicate_blocks_update_worker(self):
        # Given
        self.readme.write_bytes(README + b"\n" + ENTRY.encode())
        self.registered()
        self.assert_blocked(route="update", reason="C1")

    # Scenario: A valid C1 entry exists at dispatch but changes during PR reads.
    # Purpose: Check README again immediately before proceeding to merge gates.
    def test_InterT20_new_worker_rechecks_c1_after_reading_pr(self):
        # Given
        def live_pull(_):
            self.readme.write_bytes(README + b"\n" + ENTRY.encode())
            return self.pull
        self.github.pull.side_effect = live_pull
        self.assert_blocked(reason="C1")

    # Scenario: The removed entry disappears while the version PR remains open.
    # Purpose: Require a current removed entry, not merely absence of duplicates.
    def test_InterT25_missing_removed_entry_blocks_update_worker(self):
        # Given
        self.readme.write_text("# Active\n", encoding="utf-8")
        self.registered()
        self.assert_blocked(route="update", reason="C1")

    # Scenario: C1 remains valid for either discovery route.
    # Purpose: Preserve successful update merge gates and verified-head merge.
    def test_InterT30_unique_removed_entry_merges_both_routes(self):
        # Given
        self.registered()
        for route in ("new", "update"):
            with self.subTest(route=route):
                self.github.merge_pr.reset_mock()
                # When
                code, output = self.merge(route=route)
                # Then
                self.assertEqual(code, 0, output)
                self.github.merge_pr.assert_called_once_with(22, self.head)

    # Scenario: Issue target is unknown but its latest MAIN receipt matches the PR.
    # Purpose: Confirm identity like initial publication, then use update gates.
    def test_InterT40_unknown_target_matching_main_merges(self):
        # Given
        self.unknown()
        # When
        matrix, notes = self.discover()
        code, output = self.merge()
        # Then
        self.assertEqual(notes, [])
        self.assertEqual(matrix[0]["action"], "merge-check")
        self.assertEqual(code, 0, output)
        self.github.merge_pr.assert_called_once_with(22, self.head)

    # Scenario: A restored hash gives route=update while the Issue target is unknown.
    # Purpose: Recognize the same removed version PR independent of registry route.
    def test_InterT42_unknown_registered_removed_target_merges(self):
        # Given
        self.unknown()
        self.registered()
        # When
        code, output = self.merge(route="update")
        # Then
        self.assertEqual(code, 0, output)
        self.github.merge_pr.assert_called_once_with(22, self.head)

    # Scenario: Only the latest MAIN receipt file ID differs from the worker/PR.
    # Purpose: Reject a stale matrix instead of accepting any new-route receipt.
    def test_InterT45_unknown_receipt_file_mismatch_blocks(self):
        # Given
        self.unknown()
        self.github.comments.return_value = [comment(marker(file=9002))]
        self.assert_blocked()
        self.github.comments.assert_called_once_with(7)
        self.github.pulls.assert_not_called()

    # Scenario: The latest MAIN changes to another file between identity and PR reads.
    # Purpose: Bind version resolution to the file ID as well as the initial read.
    def test_InterT47_unknown_receipt_changed_during_check_blocks(self):
        # Given
        self.unknown()
        self.github.comments.side_effect = [[comment(marker())], [comment(marker(file=9002))]]
        self.assert_blocked()

    # Scenario: Only the latest MAIN version differs from the PR version branch.
    # Purpose: Bind the unknown target to the receipted version.
    def test_InterT50_unknown_receipt_version_mismatch_blocks(self):
        # Given
        self.unknown()
        self.github.comments.return_value = [comment(marker(version="3"))]
        self.assert_blocked()

    # Scenario: Only the live PR branch changes after listing.
    # Purpose: Validate live identity rather than trusting the discovered branch.
    def test_InterT55_unknown_live_branch_mismatch_blocks(self):
        # Given
        self.unknown()
        self.pull["head"]["ref"] = "Update/Retired-3"
        self.assert_blocked(reason="來源或目標分支")

    # Scenario: Only the MAIN receipt Nexus ID differs.
    # Purpose: Prevent a different MOD's intake from establishing identity.
    def test_InterT60_unknown_receipt_nexus_mismatch_blocks(self):
        # Given
        self.unknown()
        self.github.comments.return_value = [comment(marker().replace("nexus_id=123", "nexus_id=124"))]
        self.assert_blocked()

    # Scenario: Only the receipt category is OPTIONAL instead of MAIN.
    # Purpose: Keep the initial new-route MAIN rule at deferred merge time.
    def test_InterT65_unknown_non_main_receipt_blocks(self):
        # Given
        self.unknown()
        self.github.comments.return_value = [comment(marker(category="OPTIONAL"))]
        self.assert_blocked()

    # Scenario: An older matching receipt precedes a newer different MAIN receipt.
    # Purpose: Use the latest intake rather than searching for any historical match.
    def test_InterT68_unknown_latest_receipt_wins(self):
        # Given
        self.unknown()
        self.github.comments.return_value = [comment(marker()), comment(marker(file=9002))]
        self.assert_blocked()

    # Scenario: The unknown Issue has closed while all PR/intake data still matches.
    # Purpose: Retain the existing closed-Issue skip before reading comments.
    def test_InterT70_closed_unknown_issue_is_skipped(self):
        # Given
        self.unknown()
        self.github.issue.return_value["state"] = "closed"
        output = self.assert_blocked()
        self.assertEqual(output, "Issue #7 已關閉或目標已變更，略過合併檢查。\n")
        self.github.comments.assert_not_called()

    # Scenario: The open Issue explicitly points at a different file ID.
    # Purpose: Keep the confirmed-target skip instead of falling back to new rules.
    def test_InterT75_other_confirmed_target_is_skipped(self):
        # Given
        self.github.issue.return_value["body"] = issue()["body"].replace("9001", "9002")
        output = self.assert_blocked()
        self.assertEqual(output, "Issue #7 已關閉或目標已變更，略過合併檢查。\n")
        self.github.comments.assert_not_called()

    # Scenario: Unknown target and matching receipt, but live removed proof is gone.
    # Purpose: Keep the required fail-closed removed-route receipt gate.
    def test_InterT80_unknown_live_removed_receipt_required(self):
        # Given
        self.unknown()
        self.pull["body"] = self.marker
        self.assert_blocked(reason="removedRoute")

    # Scenario: Unknown target is confirmed but review discussions remain unresolved.
    # Purpose: Apply the same pause message and note as ordinary updates.
    def test_InterT85_unknown_target_keeps_update_pause(self):
        # Given
        self.unknown()
        self.github.discussions_resolved.return_value = False
        output = self.assert_blocked()
        self.assertIn(fixtures.UNRESOLVED_THREADS, output)
        self.github.note.assert_called_once_with(22, "auto-merge", fixtures.UNRESOLVED_THREADS)


class RemovedReceiptFieldTests(unittest.TestCase):
    def setUp(self):
        self.receipt = {
            "readmeSection": "移除的MOD", "deletionCommit": "b" * 40,
            "baselineCommit": "c" * 40, "baselineFiles": {"Retired.mod": "d" * 64},
        }

    def rejects_only(self, field, value):
        # Given: the unchanged control is valid; mutate exactly one field.
        self.assertTrue(has_removed_route_receipt("removedRoute: " + json.dumps(self.receipt)))
        changed = copy.deepcopy(self.receipt)
        changed[field] = value
        # When / Then
        self.assertFalse(has_removed_route_receipt("removedRoute: " + json.dumps(changed)))

    # Scenario: Only the removed-section name is wrong.
    # Purpose: Independently protect the section check.
    def test_UnitT10_wrong_section_is_rejected(self):
        self.rejects_only("readmeSection", "Active")

    # Scenario: Only one commit SHA has invalid hexadecimal syntax.
    # Purpose: Independently protect validation of both baseline commit fields.
    def test_UnitT20_invalid_commit_sha_is_rejected(self):
        for field in ("deletionCommit", "baselineCommit"):
            with self.subTest(field=field):
                self.rejects_only(field, "g" * 40)

    # Scenario: Only the baseline file digest is not a valid SHA-256.
    # Purpose: Independently protect the file hash check.
    def test_UnitT30_invalid_file_hash_is_rejected(self):
        self.rejects_only("baselineFiles", {"Retired.mod": "g" * 64})
