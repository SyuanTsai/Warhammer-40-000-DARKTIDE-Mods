"""Regression tests for live identification of deferred removed-route PRs."""

import copy
import json
import unittest
from types import SimpleNamespace
from unittest.mock import patch

from scripts.mod_update_orchestrate.tests import test_removed_route_fix2 as fixtures
from scripts.mod_update_orchestrate.tests.test_pipeline import comment, marker
from scripts.mod_update_orchestrate.tests.test_removed_route import ENTRY, README


class LiveRemovedRouteTests(unittest.TestCase):
    setUp = fixtures.RemovedRouteMergeCheckTests.setUp
    cli = fixtures.RemovedRouteMergeCheckTests.cli
    discover = fixtures.RemovedRouteMergeCheckTests.discover
    merge = fixtures.RemovedRouteMergeCheckTests.merge
    legacy = "auto/mod-update/123"

    def open_pulls(self, branch):
        if self.listed and branch in (None, self.listed["head"]["ref"]):
            return [self.listed]
        return []

    def registry(self, name):
        mod = (SimpleNamespace(name=name, nexus_id=123, baseline_version="1", hash_file=None)
               if name is not None else None)
        self.enterContext(patch("scripts.mod_update_orchestrate.main.registry_mod", return_value=mod))
        self.enterContext(patch("scripts.mod_update_orchestrate.main.load_registry",
                                return_value=([mod] if mod else [], [])))

    def use_legacy(self, *, receipt=False):
        self.pull["head"]["ref"] = self.legacy
        if not receipt:
            self.pull["body"] = self.marker
        self.listed = copy.deepcopy(self.pull)
        self.git.return_value = f"{self.head}\trefs/heads/{self.legacy}"

    def assert_worker_blocks(self, reason):
        code, output = self.merge(route="update")
        self.assertEqual(code, 0, output)
        self.assertIn(reason, output)
        self.github.merge_pr.assert_not_called()

    # Scenario: An update row is scheduled; the reread PR loses only its receipt.
    # Purpose: Keep the removed classification when the body changes.
    def test_InterT10_update_live_receipt_disappears(self):
        self.registry("Retired")
        matrix, notes = self.discover()
        self.assertEqual(notes, [])
        self.assertEqual([(row["route"], row["action"]) for row in matrix], [("update", "merge-check")])
        self.pull["body"] = self.marker
        self.assert_worker_blocks("removedRoute")

    # Scenario: The listed version PR has no removed receipt.
    # Purpose: A version branch still identifies the PR in discovery.
    def test_InterT20_update_discover_requires_receipt(self):
        self.registry("Retired")
        self.listed["body"] = self.marker
        self.assertEqual(self.discover(), ([], []))

    # Scenario: C1 fails because an active entry duplicates the removed entry.
    # Purpose: Apply C1 to discovery and worker even when routed as update.
    def test_InterT30_version_branch_cross_section_duplicate(self):
        self.registry("Retired")
        self.readme.write_bytes(ENTRY.encode() + README)
        matrix, notes = self.discover()
        self.assertEqual(matrix, [])
        self.assertIn("C1", "\n".join(notes))
        self.assert_worker_blocks("C1")

    # Scenario: C1 fails on the same duplicate, with an ordinary-looking legacy PR.
    # Purpose: A README conflict blocks any PR for the Nexus ID.
    def test_InterT35_legacy_branch_cross_section_duplicate(self):
        self.registry("Retired")
        self.use_legacy()
        self.readme.write_bytes(ENTRY.encode() + README)
        matrix, notes = self.discover()
        self.assertEqual(matrix, [])
        self.assertIn("C1", "\n".join(notes))
        self.assert_worker_blocks("C1")

    # Scenario: The worker registry returns None after an update row is scheduled.
    # Purpose: Use the current C1 name for a confirmed file ID.
    def test_InterT40_removed_name_without_registry(self):
        self.registry(None)
        code, output = self.merge(route="update")
        self.assertEqual(code, 0, output)
        self.github.pulls.assert_any_call(self.branch)
        self.github.merge_pr.assert_called_once_with(22, self.head)

    # Scenario: The registry name differs from the unique removed README name.
    # Purpose: Resolve the current version branch using the README in both stages.
    def test_InterT45_removed_name_overrides_registry_name(self):
        self.registry("Different Registry Name")
        matrix, notes = self.discover()
        self.assertEqual(notes, [])
        self.assertEqual([(row["route"], row["action"]) for row in matrix], [("update", "merge-check")])
        self.github.pulls.reset_mock()
        code, output = self.merge(route="update")
        self.assertEqual(code, 0, output)
        self.github.pulls.assert_any_call(self.branch)
        self.assertNotIn("Update/Different-Registry-Name-2",
                         [call.args[0] for call in self.github.pulls.call_args_list])
        self.github.merge_pr.assert_called_once_with(22, self.head)

    # Scenario: The registry cannot resolve an update, but C1 has a unique name.
    # Purpose: The removed merge path does not require a successful registry read.
    def test_InterT46_removed_merge_does_not_read_registry(self):
        with patch("scripts.mod_update_orchestrate.main.registry_mod",
                   side_effect=ValueError("registry unavailable")) as registry:
            code, output = self.merge(route="update")
        self.assertEqual(code, 0, output)
        registry.assert_not_called()
        self.github.merge_pr.assert_called_once_with(22, self.head)

    # Scenario: Another Nexus ID posts a later MAIN on an unknown-file Issue.
    # Purpose: Select the last MAIN of the requested Nexus ID and merge it.
    def test_InterT50_later_other_nexus_main_does_not_shadow_receipt(self):
        job = self.github.issue.return_value
        job["body"] = job["body"].replace("latest_file_id=9001", "latest_file_id=unknown")
        self.github.list_open_issues.return_value = [job]
        self.github.comments.return_value = [
            comment(marker()), comment(marker().replace("nexus_id=123", "nexus_id=124")),
        ]
        matrix, notes = self.discover()
        self.assertEqual(notes, [])
        self.assertEqual([(row["file_id"], row["action"]) for row in matrix], [(9001, "merge-check")])
        code, output = self.merge(route="update")
        self.assertEqual(code, 0, output)
        self.github.merge_pr.assert_called_once_with(22, self.head)

    # Scenario: A version PR still has its receipt after its removed entry disappears.
    # Purpose: A live receipt independently requires C1.
    def test_InterT60_live_version_receipt_requires_removed_entry(self):
        self.registry("Retired")
        self.readme.write_text("# Active\n", encoding="utf-8")
        self.assert_worker_blocks("C1")

    # Scenario: An unrelated open PR carries a removedRoute receipt.
    # Purpose: The ordinary target is classified using its own live PR body.
    def test_InterT66_unrelated_removed_receipt_does_not_block(self):
        unrelated = self.listed
        unrelated["body"] = unrelated["body"].replace("nexus_id=123", "nexus_id=124")
        self.registry(None)
        self.readme.write_text("# Active\n", encoding="utf-8")
        self.use_legacy()
        self.github.pulls.side_effect = lambda branch: (
            [self.listed, unrelated] if branch is None else self.open_pulls(branch))
        code, output = self.merge(route="update")
        self.assertEqual(code, 0, output)
        self.github.merge_pr.assert_called_once_with(22, self.head)

    # Scenario: A non-version PR gains only a removedRoute receipt on reread.
    # Purpose: A live receipt identifies the PR independently of its branch or listing.
    def test_InterT70_live_legacy_receipt_requires_removed_entry(self):
        self.registry(None)
        self.readme.write_text("# Active\n", encoding="utf-8")
        body = self.pull["body"]
        self.use_legacy()
        self.pull["body"] = body
        self.assert_worker_blocks("C1")

    # Scenario: A stale registry still resolves a version PR but C1 returns no name.
    # Purpose: Discovery must apply the C1 gate even when the receipt remains valid.
    def test_InterT75_discover_version_pr_requires_removed_entry(self):
        self.registry("Retired")
        self.readme.write_text("# Active\n", encoding="utf-8")
        self.assertEqual(self.discover(), ([], []))

    # Scenario: A normal version PR is outside the removed section and has no receipt.
    # Purpose: Shared Update/ naming must preserve ordinary scheduling and merging.
    def test_InterT76_ordinary_version_pr_is_scheduled_and_merges(self):
        self.registry("Retired")
        self.readme.write_text("# Active\n", encoding="utf-8")
        self.listed["body"] = self.pull["body"] = self.marker
        matrix, notes = self.discover()
        self.assertEqual(notes, [])
        self.assertEqual([(row["route"], row["action"]) for row in matrix], [("update", "merge-check")])
        code, output = self.merge(route="update")
        self.assertEqual(code, 0, output)
        self.github.merge_pr.assert_called_once_with(22, self.head)

    # Scenario: A legacy branch has only a removedRoute line to identify it.
    # Purpose: Discovery applies the removed gates even to a non-version branch.
    def test_InterT77_discover_detects_removed_receipt_alone(self):
        self.registry("Retired")
        self.readme.write_text("# Active\n", encoding="utf-8")
        self.use_legacy(receipt=True)
        self.assertEqual(self.discover(), ([], []))

    # Scenario: A version PR has a receipt in the listing but not in the reread body.
    # Purpose: With no removed README entry only the worker's current PR body counts.
    def test_InterT78_worker_uses_live_body_without_removed_entry(self):
        self.registry("Retired")
        self.readme.write_text("# Active\n", encoding="utf-8")
        self.pull["body"] = self.marker
        self.assertEqual(self.discover(), ([], []))
        code, output = self.merge(route="update")
        self.assertEqual(code, 0, output)
        self.github.merge_pr.assert_called_once_with(22, self.head)

    # Scenario: A removed PR's receipt is changed in only one field at a time.
    # Purpose: Validate each field in both the listed and live PR bodies.
    def test_InterT80_receipt_fields_are_checked_independently(self):
        self.registry("Retired")
        for field, value in (
            ("readmeSection", "Active"),
            ("deletionCommit", "g" * 40),
            ("baselineCommit", "g" * 40),
            ("baselineFiles", {"Retired.mod": "g" * 64}),
        ):
            with self.subTest(field=field):
                changed = self.marker + "\nremovedRoute: " + json.dumps({**self.receipt, field: value})
                self.listed["body"] = changed
                self.assertEqual(self.discover(), ([], []))
                self.listed["body"] = self.marker + "\nremovedRoute: " + json.dumps(self.receipt)
                self.pull["body"] = changed
                self.assert_worker_blocks("removedRoute")

    # Scenario: The confirmed Issue remains unchanged but the latest MAIN file changes.
    # Purpose: A removed worker must bind the current receipt to its file ID.
    def test_InterT85_removed_worker_requires_matching_main_file(self):
        self.registry("Retired")
        self.github.comments.return_value = [comment(marker(file=9002))]
        self.assert_worker_blocks("收件")
