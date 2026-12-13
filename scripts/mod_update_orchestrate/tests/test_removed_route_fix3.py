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

    # Scenario: C1 identifies a unique removed entry for either workflow route.
    # Purpose: Treat both stale route values identically.
    def test_InterT30_unique_removed_entry_skips_both_routes(self):
        self.registered()
        for route in ("new", "update"):
            with self.subTest(route=route):
                self.assert_blocked(route=route, reason="移除區 PR 需人工合併")

    # Scenario: An unknown-file Issue has a matching MAIN and an open removed PR.
    # Purpose: Skip deferred merge despite a matching MAIN receipt.
    def test_InterT40_unknown_target_matching_main_stays_manual(self):
        self.unknown()
        self.assertEqual(self.discover(), ([], []))
        self.assert_blocked(reason="移除區 PR 需人工合併")

    # Scenario: A restored hash exists while the removed Issue still has an unknown file ID.
    # Purpose: Keep the known removed PR manual after the registry picks the update route.
    def test_InterT42_unknown_registered_removed_target_stays_manual(self):
        self.unknown()
        self.registered()
        self.assert_blocked(route="update", reason="移除區 PR 需人工合併")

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
