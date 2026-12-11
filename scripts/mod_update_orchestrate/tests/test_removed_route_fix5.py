"""Manual merge policy for restored MOD pull requests."""

import copy
import unittest
from functools import partial
from types import SimpleNamespace
from unittest.mock import patch

from scripts.mod_update_orchestrate.pr import run_git, should_merge
from scripts.mod_update_orchestrate.tests import test_removed_route_fix1 as lifecycle
from scripts.mod_update_orchestrate.tests import test_removed_route_fix2 as fixtures
from scripts.mod_update_orchestrate.tests import test_private_fix as private
from scripts.mod_update_orchestrate.tests.test_removed_route import ENTRY, README

REVIEW_BODY = "移除區還原 PR，需人工合併"
SKIP_REASON = "移除區 PR 需人工合併"


class RemovedPublicationTests(unittest.TestCase):
    setUp = lifecycle.RemovedRouteLifecycleTests.setUp
    write_old = lifecycle.RemovedRouteLifecycleTests.write_old
    remove_old = lifecycle.RemovedRouteLifecycleTests.remove_old
    commit = lifecycle.RemovedRouteLifecycleTests.commit
    local_origin = lifecycle.RemovedRouteLifecycleTests.local_origin
    process_main = lifecycle.RemovedRouteLifecycleTests.process_main

    def mock_publication(self):
        origin = self.local_origin()

        def write_pr(previous, branch, title, body, draft):
            self.github.pull_review_state.return_value = (body, frozenset())
            return {"number": 22, "state": "open", "base": {"ref": "main"},
                    "head": {"ref": branch, "sha": run_git(origin, "rev-parse", f"refs/heads/{branch}")},
                    "body": body, "draft": draft, "labels": []}

        self.github.pulls.return_value = []
        self.github.write_pr.side_effect = write_pr
        self.github.discussions_resolved.return_value = True

    def assert_manual_publication(self, mode):
        # Given: a real local Git checkout and an offline PR endpoint.
        self.mock_publication()
        # When
        with (patch.object(lifecycle.p, "process", partial(lifecycle.p.process, mode=mode)),
              patch("scripts.mod_update_orchestrate.pr.should_merge", wraps=should_merge) as eligible):
            self.process_main()
        # Then: use subtests so each publication requirement is independently visible.
        self.github.write_pr.assert_called_once()
        with self.subTest(check="merge"):
            self.github.merge_pr.assert_not_called()
            eligible.assert_not_called()
        with self.subTest(check="body"):
            self.assertEqual(self.github.write_pr.call_args.args[3].splitlines().count(REVIEW_BODY), 1)
        with self.subTest(check="label"):
            self.github.label.assert_any_call(22, "needs-human", True)

    # Scenario: Auto mode restores an eligible MOD with no conflicts.
    # Purpose: Publish a reviewable PR and keep it out of immediate auto merge.
    def test_InterT10_auto_publication_requires_human_merge(self):
        self.assert_manual_publication("auto")

    # Scenario: Manual mode restores the same eligible MOD.
    # Purpose: Keep the same PR explanation and review label in manual mode.
    def test_InterT20_manual_publication_requires_human_merge(self):
        self.assert_manual_publication("manual")

    # Scenario: A generated removed-route receipt is missing from the candidate.
    # Purpose: Preserve first-publication receipt validation and avoid publishing unproven restores.
    def test_InterT30_missing_publication_receipt_blocks(self):
        self.mock_publication()
        candidate = lifecycle.p.candidate

        def without_receipt(*args, **kwargs):
            title, body, conflicts, expected_readme = candidate(*args, **kwargs)
            return title, "\n".join(line for line in body.splitlines()
                                    if not line.startswith("removedRoute:")), conflicts, expected_readme

        with patch.object(lifecycle.p, "candidate", side_effect=without_receipt):
            self.process_main()
        self.github.write_pr.assert_not_called()
        self.github.merge_pr.assert_not_called()
        self.assertTrue(any("removedRoute" in entry for entry in self.logs), self.logs)

    # Scenario: A later update uses the hash from a manually restored MOD.
    # Purpose: README classification protects registry-backed publications without a restore receipt.
    def test_InterT40_registered_removed_update_requires_human_merge(self):
        self.write_old()
        hashes = self.root / ".hash"
        hashes.mkdir(exist_ok=True)
        (hashes / "Retired.hash").write_text("nexus_id=123\nrepo_directory=Retired\nversion=1\n",
                                           encoding="utf-8")
        self.base = self.commit("restore directory and hash for the next update")
        self.mock_publication()
        process = lifecycle.p.process

        def update(*args, **kwargs):
            return process(*args, **{**kwargs, "route": "update", "mode": "auto"})

        with patch.object(lifecycle.p, "process", side_effect=update):
            self.process_main()
        self.github.write_pr.assert_called_once()
        lines = self.github.write_pr.call_args.args[3].splitlines()
        self.assertIn(REVIEW_BODY, lines)
        self.assertFalse(any(line.startswith("removedRoute:") for line in lines))
        self.github.label.assert_any_call(22, "needs-human", True)
        self.github.merge_pr.assert_not_called()


class RemovedMergePolicyTests(unittest.TestCase):
    setUp = fixtures.RemovedRouteMergeCheckTests.setUp
    cli = fixtures.RemovedRouteMergeCheckTests.cli
    discover = fixtures.RemovedRouteMergeCheckTests.discover
    merge = fixtures.RemovedRouteMergeCheckTests.merge

    def open_pulls(self, branch):
        return [self.listed] if self.listed and branch in (None, self.listed["head"]["ref"]) else []

    def registered(self):
        mod = SimpleNamespace(name="Retired", nexus_id=123, baseline_version="1", hash_file=None)
        self.enterContext(patch("scripts.mod_update_orchestrate.main.registry_mod", return_value=mod))
        self.enterContext(patch("scripts.mod_update_orchestrate.main.load_registry", return_value=([mod], [])))

    def unknown(self):
        issue = self.github.issue.return_value
        issue["body"] = issue["body"].replace("latest_file_id=9001", "latest_file_id=unknown")
        self.github.list_open_issues.return_value = [issue]

    def assert_worker_skips(self, route="update"):
        code, output = self.merge(route=route)
        self.assertEqual(code, 0, output)
        self.assertIn(SKIP_REASON, output)
        self.github.merge_pr.assert_not_called()

    # Scenario: Registry is empty and MAIN file ID is confirmed.
    # Purpose: Suppress removed merge checks on the new route.
    def test_InterT10_discover_removed_new_confirmed_is_not_scheduled(self):
        self.assertEqual(self.discover(), ([], []))

    # Scenario: A restored hash supplies an update registry entry and MAIN is confirmed.
    # Purpose: Suppress removed merge checks on the update route even without a receipt.
    def test_InterT20_discover_removed_registered_confirmed_is_not_scheduled(self):
        self.registered()
        self.listed["body"] = self.marker
        self.assertEqual(self.discover(), ([], []))

    # Scenario: Registry is empty and MAIN file ID is still unknown.
    # Purpose: Suppress the removed merge check even with a matching MAIN receipt.
    def test_InterT30_discover_removed_new_unknown_is_not_scheduled(self):
        self.unknown()
        self.assertEqual(self.discover(), ([], []))

    # Scenario: Registry still has the removed MOD and MAIN file ID is unknown.
    # Purpose: Do not create a merge job or a replacement update job for the open PR.
    def test_InterT40_discover_removed_registered_unknown_is_not_scheduled(self):
        self.registered()
        self.unknown()
        matrix, _ = self.discover()
        self.assertEqual(matrix, [])

    # Scenario: A version PR has a receipt for a MOD outside the removed section.
    # Purpose: A receipt alone blocks discover even if the PR otherwise looks ordinary.
    def test_InterT45_discover_receipted_update_is_not_scheduled(self):
        self.registered()
        self.readme.write_text("# Active\n", encoding="utf-8")
        self.assertEqual(self.discover(), ([], []))

    # Scenario: README still lists the removed MOD but the PR has lost its receipt.
    # Purpose: The worker still skips successfully and does not need PR or MAIN lookup.
    def test_InterT50_worker_c1_alone_requires_manual_merge(self):
        self.registered()
        self.listed["body"] = self.pull["body"] = self.marker
        self.assert_worker_skips()
        self.github.pulls.assert_not_called()

    # Scenario: Only the live PR body carries the removed receipt.
    # Purpose: A stale listing and absent entry cannot bypass the worker.
    def test_InterT60_worker_live_receipt_alone_requires_manual_merge(self):
        self.registered()
        self.readme.write_text("# Active\n", encoding="utf-8")
        self.listed["body"] = self.marker
        self.assert_worker_skips()

    # Scenario: C1 detects the same Nexus ID in both README sections.
    # Purpose: Even a legacy PR without a receipt must require manual merge.
    def test_InterT70_worker_c1_duplicate_blocks_legacy_pr(self):
        self.registered()
        self.pull["head"]["ref"] = "auto/mod-update/123"
        self.pull["body"] = self.marker
        self.listed = copy.deepcopy(self.pull)
        self.git.return_value = f"{self.head}\trefs/heads/auto/mod-update/123"
        self.readme.write_bytes(ENTRY.encode() + README)
        self.assert_worker_skips()

    # Scenario: The removed entry appears only after the worker rereads the PR.
    # Purpose: Recheck C1 immediately before a previously ordinary merge.
    def test_InterT75_worker_rechecks_readme_before_merging(self):
        self.registered()
        self.readme.write_text("# Active\n", encoding="utf-8")
        self.listed["body"] = self.pull["body"] = self.marker

        self.github.main_readme.side_effect = lambda: README.decode()
        self.assert_worker_skips()

    # Scenario: A normal version PR has neither removed identity signal.
    # Purpose: Preserve ordinary discovery and verified-head merging.
    def test_InterT80_ordinary_version_pr_still_schedules_and_merges(self):
        self.registered()
        self.readme.write_text("# Active\n", encoding="utf-8")
        self.listed["body"] = self.pull["body"] = self.marker
        matrix, notes = self.discover()
        self.assertEqual(notes, [])
        self.assertEqual([(row["route"], row["action"]) for row in matrix], [("update", "merge-check")])
        code, output = self.merge(route="update")
        self.assertEqual(code, 0, output)
        self.github.merge_pr.assert_called_once_with(22, self.head)


class RemovedPrivateFixTests(unittest.TestCase):
    setUp = private.PrivateFixTests.setUp
    make_mod = private.PrivateFixTests.make_mod
    run_git = private.PrivateFixTests.run_git
    run_detection = private.PrivateFixTests.run_detection

    def assert_private_stays_manual(self, *, receipt=False):
        self.github.discussions_resolved.return_value = True

        def write_pr(previous, branch, title, body, draft):
            self.expected = private.HEAD
            return {"number": 7, "head": {"sha": private.HEAD}, "labels": [], "draft": False,
                    "body": body}

        self.github.write_pr.side_effect = write_pr
        self.github.pull_review_state.return_value = ("\nremovedRoute: {}" if receipt else "", frozenset())
        self.github.main_readme.side_effect = lambda: (self.root / "README.md").read_text(encoding="utf-8")
        self.run_detection(mode="auto")
        self.github.write_pr.assert_called_once()
        self.github.label.assert_any_call(7, "needs-human", True)
        self.github.merge_pr.assert_not_called()

    # Scenario: A private-fix job sees the same ID in the active and removed sections.
    # Purpose: Cover the independent auto-merge call for this Nexus ID.
    def test_InterT10_private_fix_does_not_merge_cross_section_duplicate(self):
        path = self.root / "README.md"
        path.write_bytes(path.read_bytes() + README)
        self.assert_private_stays_manual()

    # Scenario: Private publication returns a PR whose body carries removed-route evidence.
    # Purpose: Reject the second identity signal even when C1 finds no removed entry.
    def test_InterT20_private_fix_does_not_merge_receipted_pr(self):
        self.assert_private_stays_manual(receipt=True)
