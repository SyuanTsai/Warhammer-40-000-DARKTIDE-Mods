"""Regression tests for removed-route discovery and the real Git lifecycle."""
import hashlib
import io
import tempfile
import unittest
import zipfile
from functools import partial
from pathlib import Path
from unittest.mock import Mock, patch

from scripts.mod_update_orchestrate.pr import resolve_update, run_git, update_branch
from scripts.mod_update_orchestrate.tests import test_removed_route as fixture

p = fixture.p


class RemovedRouteLifecycleTests(unittest.TestCase):
    setUp = fixture.RemovedRouteTests.setUp
    write_old = fixture.RemovedRouteTests.write_old
    remove_old = fixture.RemovedRouteTests.remove_old
    commit = fixture.RemovedRouteTests.commit

    def local_origin(self):
        self.git("branch", "-M", "main")
        origin = self.root.parent / "origin.git"
        self.git("clone", "-q", "--bare", str(self.root), str(origin))
        self.git("remote", "add", "origin", str(origin))
        return origin

    def shallow_checkout(self):
        origin = self.local_origin()
        shallow = self.root.parent / "shallow"
        self.git("clone", "-q", "--depth=1", origin.as_uri(), str(shallow))
        git = partial(run_git, shallow)
        self.assertEqual(git("rev-parse", "--is-shallow-repository"), "true")
        return git

    def process_main(self, *, dry_run=False, fail_gate=False):
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w") as archive:
            for name, content in self.archive_files.items():
                archive.writestr(name, content)
        blob = buffer.getvalue()
        marker = fixture.marker(filename="retired.zip", uploaded_at="2026-12-01T00:00:00Z")
        self.github.comments.return_value = [
            fixture.comment(marker.replace("a" * 32, hashlib.md5(blob).hexdigest()))
        ]
        drive = Mock()
        drive.download.side_effect = lambda _, path, limit: path.write_bytes(blob)
        loc = Mock(relative="Retired_localization.lua", localized_source_lint_keys=frozenset())
        workset = {"units": [], "translationBinding": {"rulesSha256": "rules", "glossarySha256": "terms"}}
        loc.generate.return_value = workset
        loc.translate.return_value = (0, {}, workset)
        loc.apply.return_value = (fixture.APPLIED, [])
        gate = p.validate_git

        def validate_git(*args):
            gate(*args)
            if fail_gate:
                self.assertTrue(self.git("diff", "--cached", "--name-only"))
                raise p.TreeError("fixture rejected staged candidate")

        self.git_calls = []

        def git(*args, **kwargs):
            self.git_calls.append(args)
            return self.git(*args, **kwargs)

        with (patch.object(p, "Localization", return_value=loc),
              patch.object(p, "load_localization", side_effect=fixture.runtime),
              patch.object(p, "preserve_layout", side_effect=fixture._preserve_layout),
              patch.object(p, "lint_changes"),
              patch.object(p, "validate_git", side_effect=validate_git)):
            p.process(self.root, git, self.github, drive, "processed", 7, 123, 9001,
                      self.root, self.scratch, self.scratch / "cache",
                      route="new", dry_run=dry_run, emit=self.logs.append)
        return drive

    def assert_clean(self):
        self.assertEqual(self.git("status", "--porcelain", "--untracked-files=all"), "")
        self.assertEqual(self.git("rev-parse", "HEAD"), self.base)
        self.assertEqual(self.readme.read_bytes(), fixture.README)
        self.assertFalse((self.root / self.path).exists())
        self.assertFalse((self.root / ".hash/Retired.hash").exists())
        # Some Git versions tolerate a missing source path in a mixed restore.
        # Verify the actual invocation is safe even on versions that reject it.
        self.assertFalse(any(args[0] == "restore" and self.path in args for args in self.git_calls))

    # Scenario: A depth-one checkout has the deletion at its shallow boundary.
    # Purpose: Obtain the parent history before C3 searches for the deletion.
    def test_InterT10_shallow_history_resolves_exact_deletion(self):
        # Given
        git = self.shallow_checkout()
        # When
        with patch.object(p, "load_localization", side_effect=fixture.runtime):
            baseline = p.removed_baseline(git, self.base, "Retired")
        # Then
        self.assertEqual(git("rev-parse", "--is-shallow-repository"), "false")
        self.assertEqual(baseline, ("Retired", self.deletion, self.parent, self.files))

    # Scenario: The local origin cannot supply history to a shallow checkout.
    # Purpose: Surface unavailable C3 history instead of reporting zero deletions.
    def test_InterT20_unavailable_shallow_history_blocks(self):
        # Given
        git = self.shallow_checkout()
        git("remote", "set-url", "origin", str(self.root.parent / "missing.git"))
        # When / Then
        with self.assertRaisesRegex(p.TreeError, "BLOCKED：README 已有相同 Nexus ID.*C3.*歷史不可得"):
            p.removed_baseline(git, self.base, "Retired")
        self.assertEqual(git("rev-parse", "--is-shallow-repository"), "true")

    # Scenario: A dry run completes Apply and stages the restored directory.
    # Purpose: Clean the real index and worktree after emitting the preview.
    def test_InterT30_dry_run_restores_checkout(self):
        # Given / When
        self.process_main(dry_run=True)
        # Then
        self.assertTrue(any("Apply、Receipt、Gate 通過" in line for line in self.logs))
        self.assert_clean()
        self.github.write_pr.assert_not_called()

    # Scenario: A receipt changes between candidate creation and publication.
    # Purpose: Remove candidate paths that were absent at the frozen base.
    def test_InterT40_stale_receipt_restores_checkout(self):
        # Given
        self.local_origin()
        self.github.issue.side_effect = [fixture.issue(), fixture.issue(state="closed")]
        # When
        self.process_main()
        # Then
        self.assertIn("Issue 目標或收件標記已變更，略過", self.logs)
        self.assert_clean()
        self.github.write_pr.assert_not_called()

    # Scenario: The Git gate raises after candidate files enter the index.
    # Purpose: A handled processing exception must leave the checkout reusable.
    def test_InterT50_staged_candidate_exception_restores_checkout(self):
        # Given / When
        self.process_main(dry_run=True, fail_gate=True)
        # Then
        self.assertIn("fixture rejected staged candidate", self.logs)
        self.assert_clean()
        self.github.write_pr.assert_not_called()

    # Scenario: An active registry entry appears after discovery queued route=new.
    # Purpose: Use the existing registry-changed result and avoid needs-human.
    def test_InterT60_new_route_skips_already_registered_active_mod(self):
        # Given
        self.readme.write_bytes(b"# Active\n" + fixture.ENTRY.encode())
        self.write_old()
        self.base = self.commit("active MOD registered")
        self.local_origin()
        # When
        drive = self.process_main()
        # Then
        self.assertEqual(self.logs, ["MOD 登錄已變更，略過並等候重新探索"])
        self.github.needs_human.assert_not_called()
        drive.download.assert_not_called()

    # Scenario: Real publication creates a versioned candidate on a local bare origin.
    # Purpose: Validate the remote candidate and reuse the same clean checkout.
    def test_InterT70_real_publication_leaves_reusable_checkout(self):
        # Given
        origin = self.local_origin()
        opened = {}

        def write_pr(previous, branch, title, body, draft):
            head = run_git(origin, "rev-parse", f"refs/heads/{branch}")
            opened[branch] = {"number": 22, "state": "open", "base": {"ref": "main"},
                              "head": {"ref": branch, "sha": head}, "body": body, "draft": draft}
            self.github.pull_review_state.return_value = (body, frozenset())
            return opened[branch]

        self.github.write_pr.side_effect = write_pr
        self.github.pulls.side_effect = lambda branch: [opened[branch]] if branch in opened else []
        # When
        self.process_main()
        # Then
        pull = opened[update_branch("Retired", "2")]
        sha = pull["head"]["sha"]
        self.assertEqual(run_git(origin, "rev-parse", sha + "^"), self.base)
        self.assertIn("repo_directory=Retired", run_git(origin, "show", f"{sha}:.hash/Retired.hash"))
        self.assert_clean()
        retry = self.process_main()
        self.assertIn("同主檔已有開啟中的 PR，略過", self.logs)
        retry.download.assert_not_called()
        self.github.write_pr.assert_called_once()
        self.assert_clean()


class RemovedRouteDiscoveryTests(unittest.TestCase):
    def setUp(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        (root / "README.md").write_bytes(fixture.README)
        self.root = root
        self.github = Mock()
        self.github.list_open_issues.return_value = [fixture.issue()]
        self.github.comments.return_value = [fixture.comment(fixture.marker())]
        self.branch = update_branch("Retired", "2")
        self.pulls = Mock(return_value=[])
        self.current = Mock(return_value=False)

    def discover(self):
        return fixture.discover(self.root, self.github, {}, mode="auto", current=self.current,
                                lookup_update=partial(resolve_update, self.pulls))

    # Scenario: The removed MAIN receipt already has a verified versioned PR.
    # Purpose: Suppress redundant scheduled process jobs.
    def test_UnitT10_existing_versioned_pr_suppresses_process(self):
        # Given
        sha = "a" * 40
        pull = {"number": 22, "state": "open", "base": {"ref": "main"},
                "head": {"ref": self.branch, "sha": sha},
                "body": f"<!-- mod-update-orchestrate:pr nexus_id=123 file_id=9001 verified_head={sha} route=update -->"}
        self.pulls.side_effect = lambda branch: [pull] if branch == self.branch else []
        # When
        matrix, notes = self.discover()
        # Then
        self.assertEqual((matrix, notes), ([], []))
        self.pulls.assert_any_call(self.branch)
        self.current.assert_not_called()

    # Scenario: The removed MAIN receipt has no open PR.
    # Purpose: Schedule it with the route accepted by the existing workflow CLI.
    def test_UnitT20_missing_versioned_pr_schedules_new_route(self):
        # Given / When
        matrix, notes = self.discover()
        # Then
        self.assertEqual(notes, [])
        self.assertEqual([(row["route"], row["action"]) for row in matrix], [("new", "update")])
        self.pulls.assert_any_call(self.branch)
        self.current.assert_not_called()
