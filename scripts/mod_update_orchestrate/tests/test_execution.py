import base64
import hashlib
import json
import re
import subprocess
import os
import tempfile
import unittest
import zipfile
from dataclasses import replace
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock, call, patch

from scripts.localization_lint import LocalizationSyntaxError
from scripts.localization_lint.runtime import LocalizationValidationError
from scripts.mod_update_orchestrate.github import GitHub
from scripts.mod_update_orchestrate.blocking import classify_workset_result
from scripts.mod_update_orchestrate.loc_layout import FALLBACK_NOTE, decode_lua_string
from scripts.mod_update_orchestrate.main import main
from scripts.mod_update_orchestrate.localization import LocalizationBlocked, LocalizationError
from scripts.mod_update_orchestrate.pr import update_branch
from scripts.mod_update_orchestrate.process import NeedsHuman, candidate, process
from scripts.mod_update_orchestrate.tree import TreeError
from scripts.mod_update_orchestrate.reviewed import review_template
from scripts.mod_update_watch.handoff import Received
from scripts.mod_update_watch.registry import _read_hash

MOD = "Warhammer 40,000 DARKTIDE/mods/Example"
PATHS = (MOD, "README.md", ".hash/example.hash")
RECEIPT = Received(123, 9001, "drive", "a" * 32, "MAIN", "2")
ISSUE = {"number": 7, "state": "open", "body": (
    "<!-- mod-update-watch:nexus_id=123 -->\n<!-- mod-update-watch:latest_file_id=9001 -->")}
PENDING = {"units": [{"key": "start", "unitId": "a", "action": "AI_REQUIRED",
                      "reviewStatus": "pending", "new": {"sourceExpression": {"raw": '"Start"'}}}]}
FLAGGED = {"unitId": "a", "key": "start", "source": "Start Shot Recovery",
           "terms": ["Shot Recovery"], "translation": "開始射擊恢復"}
READY = {"units": [{**PENDING["units"][0], "reviewStatus": "approved",
                   "suggestedZhTwExpression": '"開始射擊恢復"'}],
         "translationBinding": {"rulesSha256": "rules", "glossarySha256": "terms"}}
# Distinct, valid Lua blobs keep review hashes meaningful through runtime validation.
REVIEW_OLD, REVIEW_NEW = b"return {}\n", b"return { }\n"


class ExecutionTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.scratch = Path(tmp.name)
        self.root = self.scratch / "repo"
        (self.root / MOD).mkdir(parents=True)
        self.github = Mock()
        self.github.pull_review_state.return_value = ("", frozenset())
        self.github.main_readme.return_value = "# Active\n"
        self.github.issue.return_value = ISSUE
        self.github.comments.return_value = []
        self.github.pulls.return_value = []
        self.github.term_review_issue.return_value = 31
        self.github.pull_url.return_value = "https://github.com/owner/mods/pull/22"
        self.loc = self.enterContext(patch("scripts.mod_update_orchestrate.process.Localization")).return_value
        self.loc.generate.return_value = PENDING
        self.mod = SimpleNamespace(nexus_id=123, directory="Example", name="範例", baseline_version="1",
                                   hash_file=None)
        self.git = Mock()
        self.git.side_effect = lambda command, *args, raw=False: (
            self.readme_bytes() if command == "cat-file"
            else "" if command == "status" else "a" * 40)
        self.baseline = self.enterContext(patch("scripts.mod_update_orchestrate.process.read_repo_tree",
                                                return_value={}))
        self.emit = Mock()

    def readme_bytes(self):
        path = self.root / "README.md"
        return path.read_bytes() if path.is_file() else b""

    def build_candidate(self, *, dry_run=False):
        return candidate(
            self.root, self.git, self.github, Mock(), "processed", ISSUE, 7, RECEIPT,
            self.mod, PATHS, self.scratch / "new-archive", {"Example_localization.lua": b"return {}"},
            self.scratch, self.scratch / "cache", self.scratch / "skill", "a" * 40,
            max_items=1, dry_run=dry_run, emit=self.emit,
        )

    # Scenario: 干跑預覽一項待送，尚未回填任何核准。
    # Purpose: 只報摘要與路徑預檢，不執行 Apply、Gate 或 Issue 寫入。
    def test_UnitT10_dry_run_ai_stops_at_path_preflight(self):
        self.loc.translate.return_value = (0, {"apiItemCount": 1, "maxItems": 1,
                                               "estimate": {"estimatedUsd": 0.004}}, PENDING)
        with patch("scripts.mod_update_orchestrate.process.validate_git") as gate:
            self.assertIsNone(self.build_candidate(dry_run=True))
        self.loc.apply.assert_not_called()
        gate.assert_not_called()
        self.assertFalse(self.github.mock_calls)
        self.assertIn("Apply、Receipt、Gate 未執行", self.emit.call_args.args[0])

    def test_UnitT11_review_dry_run_passes_localized_source_keys_to_lint(self):
        localization_path = "Example_localization.lua"
        lint_key = 'return["loading_overlay_hotkey"]'
        document = {"units": [], "translationBinding": {"rulesSha256": "rules", "glossarySha256": "terms"}}
        self.loc.generate.return_value = document
        self.loc.relative = localization_path
        self.loc.localized_source_lint_keys = frozenset({lint_key})
        self.loc.apply.return_value = (b"return {}\n", [])
        self.baseline.return_value = {localization_path: b"return {}\n"}
        archive = self.scratch / "archive.zip"
        archive.write_bytes(b"archive")

        with (patch("scripts.mod_update_orchestrate.process.find_base", return_value=None),
              patch("scripts.mod_update_orchestrate.process.folder_id", return_value=None),
              patch("scripts.mod_update_orchestrate.process.apply_review", return_value=document),
              patch("scripts.mod_update_orchestrate.process.verify_resume"),
              patch("scripts.mod_update_orchestrate.process.validate_paths"),
              patch("scripts.mod_update_orchestrate.process.validate_git"),
              patch("scripts.mod_update_orchestrate.process.stage_raw"),
              patch("scripts.mod_update_orchestrate.process.update_readme", return_value=b""),
              patch("scripts.mod_update_orchestrate.process.update_hash"),
              patch("scripts.mod_update_orchestrate.process.updates", return_value={
                  "filename": "new.zip", "nexus_last_updated": "2026-11-25T00:00:00Z",
                  "version": "2", "downloaded": "2026-11-25", "acquisition_method": "drive-intake",
              }),
              patch("scripts.mod_update_orchestrate.process.change_summary", return_value=[]),
              patch("scripts.mod_update_orchestrate.process.pr_body", return_value="body"),
              patch("scripts.mod_update_orchestrate.process.preserve_layout",
                    return_value=(b"return {}\n", None)),
              patch("scripts.mod_update_orchestrate.process.lint_changes") as lint,
              patch("scripts.mod_update_orchestrate.process.restore")):
            candidate(
                self.root, self.git, self.github, Mock(), "processed", ISSUE, 7, RECEIPT,
                self.mod, PATHS, archive, {localization_path: b"return {}\n"},
                self.scratch, self.scratch / "cache", self.scratch / "skill", "a" * 40,
                max_items=None, dry_run=True, emit=self.emit, review={"units": []},
            )

        lint.assert_called_once_with(self.git, "a" * 40, localized_source_keys_by_path={
            f"{MOD}/{localization_path}": frozenset({lint_key}),
        })

    def test_UnitT12_formal_dry_run_passes_localized_source_keys_to_lint(self):
        from scripts.mod_update_orchestrate.reviewed import TERMINOLOGY_CORRECTION

        localization_path = "Example_localization.lua"
        lint_key = 'return["loading_overlay_hotkey"]'
        source = b"return {}\n"
        document = {"units": [], "translationBinding": {"rulesSha256": "rules", "glossarySha256": "terms"}}
        self.loc.generate.return_value = document
        self.loc.relative = localization_path
        self.loc.source_id = "source-id"
        self.loc.localized_source_lint_keys = frozenset({lint_key})
        self.loc.apply.return_value = (source, [], SimpleNamespace())
        self.baseline.return_value = {localization_path: source}
        archive = self.scratch / "formal-archive.zip"
        archive.write_bytes(b"archive")
        terminology_request = SimpleNamespace(raw=b"request", review={})
        pending = SimpleNamespace(request={TERMINOLOGY_CORRECTION: {"sourceId": "source-id"}})

        with (patch("scripts.mod_update_orchestrate.process.find_base", return_value=None),
              patch("scripts.mod_update_orchestrate.process.folder_id", return_value=None),
              patch("scripts.mod_update_orchestrate.process.require_current_terminology_target"),
              patch("scripts.mod_update_orchestrate.process.pending_skill_evidence", return_value=pending),
              patch("scripts.mod_update_orchestrate.process.replace", side_effect=lambda evidence, **_: evidence),
              patch("scripts.mod_update_orchestrate.process.validate_paths"),
              patch("scripts.mod_update_orchestrate.process.validate_git"),
              patch("scripts.mod_update_orchestrate.process.stage_raw"),
              patch("scripts.mod_update_orchestrate.process.update_readme", return_value=b""),
              patch("scripts.mod_update_orchestrate.process.update_hash"),
              patch("scripts.mod_update_orchestrate.process.updates", return_value={
                  "filename": "new.zip", "nexus_last_updated": "2026-11-25T00:00:00Z",
                  "version": "2", "downloaded": "2026-11-25", "acquisition_method": "drive-intake",
              }),
              patch("scripts.mod_update_orchestrate.process.change_summary", return_value=[]),
              patch("scripts.mod_update_orchestrate.process.pr_body", return_value="body"),
              patch("scripts.mod_update_orchestrate.process.preserve_layout", return_value=(source, None)),
              patch("scripts.mod_update_orchestrate.process.matches_except_uniform_eol", return_value=True),
              patch("scripts.mod_update_orchestrate.process.lint_changes") as lint,
              patch("scripts.mod_update_orchestrate.process.restore")):
            candidate(
                self.root, self.git, self.github, Mock(), "processed", ISSUE, 7, RECEIPT,
                self.mod, PATHS, archive, {localization_path: source},
                self.scratch, self.scratch / "cache", self.scratch / "skill", "a" * 40,
                max_items=None, dry_run=True, emit=self.emit, terminology_request=terminology_request,
            )

        lint.assert_called_once_with(self.git, "a" * 40, localized_source_keys_by_path={
            f"{MOD}/{localization_path}": frozenset({lint_key}),
        })

    # Scenario: 轉接層判定項目數超過上限。
    # Purpose: 建立並關聯超額記錄，避免執行 Apply 或發布。
    def test_UnitT20_budget_requires_manual_override(self):
        self.loc.translate.return_value = (2, {"apiItemCount": 2, "maxItems": 1,
                                               "estimate": {"estimatedUsd": 0.010}}, PENDING)
        self.assertIsNone(self.build_candidate())
        self.loc.apply.assert_not_called()
        self.github.budget_issue.assert_called_once()
        self.github.resolve.assert_called_once_with(7, set(), {"technical-localization", "update-pr"})
        self.assertIn("workflow_dispatch nexus_id=123 max_items=2", self.github.budget_issue.call_args.args[4])

    # Scenario: The translation API fails after a prior successful-publication marker.
    # Purpose: Preserve the RuntimeError while resolving stale non-human result markers.
    def test_UnitT25_api_failure_resolves_prior_update_result(self):
        self.loc.translate.return_value = (3, {}, PENDING)
        with self.assertRaisesRegex(RuntimeError, "翻譯 API 失敗"):
            self.build_candidate()
        self.github.note.assert_called_once_with(7, "api", "翻譯 API 失敗，稍後重跑可沿用已核准項目。")
        self.github.resolve.assert_called_once_with(7, set(), {"technical-localization", "update-pr"})
        self.assertLess(
            self.github.mock_calls.index(call.note(7, "api", "翻譯 API 失敗，稍後重跑可沿用已核准項目。")),
            self.github.mock_calls.index(call.resolve(7, set(), {"technical-localization", "update-pr"})),
        )

    # Scenario: 回傳碼 0 的工作集仍有未核准內容。
    # Purpose: 阻止 Apply，並提供可編輯回原留言的鍵值、英文與原因。
    def test_UnitT30_legacy_unknown_term_without_translation_stays_blocked(self):
        self.loc.translate.return_value = (0, {"blocked": [
            {"unitId": "a", "reason": "unknown_term", "details": ["Shot Recovery"]}]}, PENDING)
        with self.assertRaisesRegex(NeedsHuman, "start.*Start.*unknown_term.*Shot Recovery"):
            self.build_candidate()
        self.loc.apply.assert_not_called()
        self.assertFalse(self.github.mock_calls)

    # Scenario: A BLOCKED workset is recorded and then rediscovered by a schedule.
    # Purpose: The recorded fingerprint prevents the same inputs from being processed again.
    def test_InterT15_blocked_comment_is_skipped_by_schedule(self):
        from scripts.mod_update_orchestrate.discover import discover
        from scripts.mod_update_orchestrate.github import BOT
        from scripts.mod_update_watch.handoff import build_received_marker

        fingerprint = "<!-- block-fingerprint:receipt=9001;skill=" + "a" * 40 + ";base=" + "b" * 40 + " -->"
        self.loc.generate.return_value = {"units": [{"key": "start", "unitId": "a", "action": "BLOCKED",
                                                      "reviewStatus": "pending",
                                                      "new": {"sourceExpression": {"raw": "Start"}}}]}
        with patch("scripts.mod_update_orchestrate.process.block_fingerprint", return_value=fingerprint, create=True):
            self.assertEqual(self.run_update(), 0)
        body = self.github.needs_human.call_args.args[2]
        self.assertTrue(body.endswith(fingerprint))
        self.github.reset_mock()
        self.github.list_open_issues.return_value = [{**ISSUE, "labels": ["needs-human"]}]
        self.github.comments.return_value = [
            {"user": {"login": BOT}, "body": build_received_marker(123, 9001, "drive", "a" * 32, "MAIN", "2")},
            {"user": {"login": BOT}, "body": "<!-- mod-update-orchestrate:human-localization -->\n\n" + body},
        ]
        with patch.dict(os.environ, {"GITHUB_EVENT_NAME": "schedule"}, clear=True), patch(
                "scripts.mod_update_orchestrate.discover.block_fingerprint", return_value=fingerprint, create=True):
            matrix, notes = discover(self.root, self.github, {123: self.mod}, mode="auto")
        self.assertEqual(matrix, [])
        self.assertIn("指紋未變", notes[0])

    # Scenario: A Skill path is either its own checkout, inside another checkout, or missing.
    # Purpose: Only the exact Skill checkout root can supply the fingerprint SHA.
    def test_InterT16_skill_checkout_must_be_its_own_git_root(self):
        git_root = self.scratch / "skill-repo"
        git_root.mkdir()
        subprocess.run(["git", "init", "-q", str(git_root)], check=True)
        (git_root / "fixture.txt").write_text("skill", encoding="utf-8")
        subprocess.run(["git", "-C", str(git_root), "add", "fixture.txt"], check=True)
        subprocess.run(["git", "-C", str(git_root), "-c", "user.name=Fixture",
                        "-c", "user.email=fixture@example.invalid", "commit", "-qm", "fixture"], check=True)
        expected = subprocess.check_output(["git", "-C", str(git_root), "rev-parse", "HEAD"], text=True).strip()
        nested = git_root / "nested"
        nested.mkdir()
        for skill, sha in ((git_root, expected), (nested, ""), (git_root / "missing", "")):
            with self.subTest(skill=skill):
                self.github.reset_mock()
                with (patch("scripts.mod_update_orchestrate.process.latest_receipt", return_value=RECEIPT),
                      patch("scripts.mod_update_orchestrate.process.matches_issue", return_value=True),
                      patch("scripts.mod_update_orchestrate.process.registry_mod", return_value=self.mod),
                      patch("scripts.mod_update_orchestrate.process.latest", return_value="a" * 40),
                      patch("scripts.mod_update_orchestrate.process.download"),
                      patch("scripts.mod_update_orchestrate.process.locate_mod"),
                      patch("scripts.mod_update_orchestrate.process.read_tree", return_value={}),
                      patch("scripts.mod_update_orchestrate.process.candidate",
                            side_effect=NeedsHuman("localization", "blocked", fingerprint=True)),
                      patch("scripts.mod_update_orchestrate.process.block_fingerprint", return_value=None) as fingerprint):
                    process(self.root, self.git, self.github, Mock(), "processed", 7, 123, 9001,
                            skill, self.scratch, self.scratch, emit=self.emit)
                self.assertEqual(fingerprint.call_args.kwargs["skill_sha"], sha)

    # Scenario: Pre-translation and post-translation BLOCKED results pass through fake GitHub transport.
    # Purpose: The written fingerprint uses the real local checkout and prevents the next scheduled run.
    def test_InterT17_blocked_transport_round_trip_before_and_after_translation(self):
        from scripts.mod_update_orchestrate.discover import discover, block_fingerprint
        from scripts.mod_update_orchestrate.github import BOT
        from scripts.mod_update_watch.handoff import build_received_marker

        skill = self.scratch / "skill"
        skill.mkdir()
        def make_commit(path):
            subprocess.run(["git", "init", "-q", str(path)], check=True)
            subprocess.run(["git", "-C", str(path), "add", "--all"], check=True)
            subprocess.run(["git", "-C", str(path), "-c", "user.name=Fixture",
                            "-c", "user.email=fixture@example.invalid", "commit", "-qm", "fixture"], check=True)
            return subprocess.check_output(["git", "-C", str(path), "rev-parse", "HEAD"], text=True).strip()
        (skill / "fixture.txt").write_text("skill", encoding="utf-8")
        skill_sha = make_commit(skill)
        (self.root / MOD / "fixture.lua").write_text("return {}", encoding="utf-8")
        (self.root / "config").mkdir()
        (self.root / "config" / "skill-pin.json").write_text(json.dumps({
            "repository": "SyuanTsai/Skill-Darktide-Translate", "sha": skill_sha}), encoding="utf-8")
        base = make_commit(self.root)
        tree = subprocess.check_output(["git", "-C", str(self.root), "rev-parse", f"{base}:{MOD}"], text=True).strip()
        marker = f"<!-- block-fingerprint:receipt=9001;skill={skill_sha};base={tree} -->"
        git = Mock(side_effect=lambda command, *args: base if command == "rev-parse" else "")
        for phase in ("before", "after"):
            with self.subTest(phase=phase):
                state = {"issue": {**ISSUE, "labels": []}, "comments": [{
                    "id": 1, "user": {"login": BOT},
                    "body": build_received_marker(123, 9001, "drive", "a" * 32, "MAIN", "2") }],
                    "writes": []}
                def transport(method, url, headers, data):
                    path = url.split("/repos/owner/mods/")[-1]
                    payload = json.loads(data) if data else {}
                    if method == "GET" and path.startswith("issues/7/comments"):
                        result = state["comments"]
                    elif method == "GET" and path == "issues/7":
                        result = state["issue"]
                    elif method == "GET" and path.startswith("issues?"):
                        result = [state["issue"]]
                    elif method == "GET" and path.startswith("pulls?"):
                        result = []
                    elif method == "POST" and path == "issues/7/comments":
                        state["writes"].append((method, path, payload))
                        state["comments"].append({"id": 2, "user": {"login": BOT}, "body": payload["body"]})
                        result = {}
                    elif method == "POST" and path == "issues/7/labels":
                        state["writes"].append((method, path, payload))
                        state["issue"]["labels"] = [{"name": "needs-human"}]
                        result = state["issue"]["labels"]
                    else:
                        self.fail(f"Unexpected fake GitHub request: {method} {path}")
                    return 200, {}, json.dumps(result).encode()
                blocked = {"units": [{"key": "start", "unitId": "a", "action": "BLOCKED",
                                      "reviewStatus": "pending", "new": {"sourceExpression": {"raw": "Start"}}}]}
                self.loc.generate.return_value = blocked if phase == "before" else PENDING
                self.loc.translate.reset_mock()
                self.loc.translate.return_value = (0, {}, PENDING)
                safe_env = {key: value for key, value in os.environ.items() if key.upper() in
                            {"PATH", "SYSTEMROOT", "WINDIR", "COMSPEC", "PATHEXT", "TEMP", "TMP", "USERNAME"}}
                safe_env.update(GITHUB_TOKEN="fake", GITHUB_REPOSITORY="owner/mods", GITHUB_EVENT_NAME="schedule")
                with (patch.dict(os.environ, safe_env, clear=True),
                      patch("scripts.mod_update_orchestrate.process.registry_mod", return_value=self.mod),
                      patch("scripts.mod_update_orchestrate.process.download"),
                      patch("scripts.mod_update_orchestrate.process.locate_mod"),
                      patch("scripts.mod_update_orchestrate.process.read_tree", return_value={}),
                      patch("scripts.mod_update_orchestrate.process.find_base", return_value=None),
                      patch("scripts.mod_update_orchestrate.process.block_fingerprint", wraps=block_fingerprint) as fingerprint_call):
                    github = GitHub(transport)
                    process(self.root, git, github, Mock(), "processed", 7, 123, 9001, skill,
                            self.scratch, self.scratch, emit=self.emit)
                    self.assertTrue(skill.is_dir(), (skill, phase))
                    self.assertTrue(state["comments"][-1]["body"].endswith("\n" + marker), (state["comments"][-1]["body"], fingerprint_call.call_args))
                    writes = list(state["writes"])
                    matrix, notes = discover(self.root, github, {123: self.mod}, mode="auto")
                self.assertEqual(self.loc.translate.called, phase == "after")
                self.assertEqual(matrix, [])
                self.assertIn("指紋未變", notes[0])
                self.assertEqual(state["writes"], writes)
                self.assertEqual([item[:2] for item in writes],
                                 [("POST", "issues/7/comments"), ("POST", "issues/7/labels")])

    # Scenario: Discover queues work before another process records a matching BLOCKED result.
    # Purpose: Reread receipt/comments and compare actual checkout/base inputs before any download or translation.
    def test_InterT18_queued_schedule_rechecks_blocked_fingerprint(self):
        from scripts.mod_update_orchestrate.discover import block_fingerprint, discover
        from scripts.mod_update_orchestrate.github import BOT
        from scripts.mod_update_watch.handoff import build_received_marker

        def commit(path):
            subprocess.run(["git", "init", "-q", str(path)], check=True)
            subprocess.run(["git", "-C", str(path), "add", "--all"], check=True)
            subprocess.run(["git", "-C", str(path), "-c", "user.name=Fixture",
                            "-c", "user.email=fixture@example.invalid", "commit", "-qm", "fixture"], check=True)
            return subprocess.check_output(["git", "-C", str(path), "rev-parse", "HEAD"], text=True).strip()

        skill = self.scratch / "queued-skill"
        skill.mkdir()
        (skill / "fixture").write_text("skill", encoding="utf-8")
        sha = commit(skill)
        (self.root / MOD / "fixture.lua").write_text("return {}", encoding="utf-8")
        (self.root / "config").mkdir()
        (self.root / "config" / "skill-pin.json").write_text(json.dumps({
            "repository": "SyuanTsai/Skill-Darktide-Translate", "sha": sha}), encoding="utf-8")
        base = commit(self.root)
        fingerprint = block_fingerprint(self.root, RECEIPT, self.mod, base=base, skill_sha=sha)
        # A different main commit with an identical MOD tree remains the same fingerprint.
        (self.root / "unrelated").write_text("main moved", encoding="utf-8")
        same_tree_base = commit(self.root)
        (self.root / MOD / "fixture.lua").write_text("return {changed=true}", encoding="utf-8")
        changed_base = commit(self.root)
        (skill / "fixture").write_text("changed skill", encoding="utf-8")
        changed_sha = commit(skill)
        for variant in ("matching", "manual", "same-tree", "receipt", "skill", "tree", "new",
                        "dispatch", "local", "regenerate", "review", "hotfix", "stale-receipt"):
            with self.subTest(variant=variant):
                subprocess.run(["git", "-C", str(skill), "switch", "--quiet", "--detach",
                                changed_sha if variant == "skill" else sha], check=True)
                state = {"issue": {**ISSUE, "labels": []}, "comments": [{"user": {"login": BOT},
                         "body": build_received_marker(123, 9001, "drive", "a" * 32, "MAIN", "2")}],
                         "calls": []}
                def transport(method, url, headers, data):
                    path = url.split("/repos/owner/mods/")[-1]
                    state["calls"].append((method, path))
                    self.assertEqual(method, "GET", "GitHub writes must remain zero")
                    if path.startswith("issues?"):
                        result = [state["issue"]]
                    elif path.startswith("issues/7/comments"):
                        result = state["comments"]
                    elif path == "issues/7":
                        result = state["issue"]
                    elif path.startswith("pulls?"):
                        result = []
                    else:
                        self.fail(f"Unexpected fake GitHub request: {path}")
                    return 200, {}, json.dumps(result).encode()

                with patch.dict(os.environ, {"GITHUB_TOKEN": "fake", "GITHUB_REPOSITORY": "owner/mods",
                                             "GITHUB_EVENT_NAME": "schedule"}):
                    github = GitHub(transport)
                    matrix, _ = discover(self.root, github, {123: self.mod})
                    self.assertEqual(len(matrix), 1)
                    # This state appears only after discovery; process must reread it.
                    state["issue"]["labels"] = ["needs-human"]
                    state["comments"].append({"user": {"login": BOT}, "body":
                        "<!-- mod-update-orchestrate:human-localization -->\n\nBLOCKED\n" + fingerprint})
                    identity = matrix[0]["file_id"]
                    route = "new" if variant == "new" else "update"
                    if variant in {"receipt", "stale-receipt"}:
                        state["issue"]["body"] = ISSUE["body"].replace("9001", "9002")
                        state["comments"].append({"user": {"login": BOT}, "body":
                            build_received_marker(123, 9002, "drive-new", "b" * 32, "MAIN", "2")})
                        if variant == "receipt":
                            identity = 9002
                    if variant == "hotfix":
                        hotfix = replace(RECEIPT, file_id=None, source="hotfix", sha256="b" * 64,
                                         source_url="https://example.invalid/fix", filename="fix.zip")
                        state["comments"].append({"user": {"login": BOT}, "body": build_received_marker(
                            123, None, "drive", "a" * 32, "MAIN", "2", source="hotfix", sha256="b" * 64,
                            source_url=hotfix.source_url, filename=hotfix.filename)})
                        route, identity = "hotfix", "sha256-" + "b" * 64
                        state["comments"][-2]["body"] = state["comments"][-2]["body"].replace(
                            fingerprint, block_fingerprint(self.root, hotfix, self.mod, base=base, skill_sha=sha))
                    state["calls"].clear()
                    self.loc.reset_mock()
                    drive, emit = Mock(), Mock()
                    actual_base = changed_base if variant == "tree" else same_tree_base if variant == "same-tree" else base
                    git = Mock(side_effect=lambda command, *args: actual_base if command == "rev-parse" else "")
                    options = {"regenerate": variant in {"regenerate", "review"}}
                    if variant == "review":
                        options["review"] = {}
                    event = "workflow_dispatch" if variant == "dispatch" else "" if variant == "local" else "schedule"
                    with (patch.dict(os.environ, {"GITHUB_EVENT_NAME": event}),
                          patch("scripts.mod_update_orchestrate.process.registry_mod",
                                return_value=None if route == "new" else self.mod),
                          patch("scripts.mod_update_orchestrate.process.latest", return_value=actual_base),
                          patch("scripts.mod_update_orchestrate.process.download",
                                side_effect=RuntimeError("download sentinel")) as download_call):
                        args = (self.root, git, github, drive, "processed", 7, 123, identity,
                                skill, self.scratch, self.scratch)
                        skip = variant in {"matching", "manual", "same-tree", "hotfix", "stale-receipt"}
                        if skip:
                            try:
                                process(*args, mode="auto" if variant == "matching" else "manual",
                                        route=route, emit=emit, **options)
                            except RuntimeError as error:
                                self.fail(f"Expected zero downloads: {error}")
                            download_call.assert_not_called()
                            self.assertIn("目標已變更" if variant == "stale-receipt" else "指紋未變",
                                          emit.call_args.args[0])
                        else:
                            with self.assertRaisesRegex(RuntimeError, "download sentinel"):
                                process(*args, route=route, emit=emit, **options)
                            download_call.assert_called_once()
                    self.assertIn(("GET", "issues/7"), state["calls"])
                    self.assertTrue(any(path.startswith("issues/7/comments") for _, path in state["calls"]))
                    drive.download.assert_not_called()
                    self.loc.translate.assert_not_called()

    def run_update(self, *, dry_run=False, mode="manual", git_metadata=(), reviewed_args=(), lint_error=None,
                   prior_reviewed=False):
        self.loc.relative = "Example_localization.lua"
        self.loc.apply.return_value = (b"return {}\n", [])
        branch = update_branch(self.mod.name, RECEIPT.version)
        self.github.write_pr.return_value = {
            "number": 22, "head": {"sha": "a" * 40, "ref": branch},
            "base": {"ref": "main"}, "state": "open", "draft": False,
            "html_url": "https://github.com/owner/mods/pull/22",
        }
        self.github.write_pr.side_effect = lambda previous, branch, title, body, draft: {
            **self.github.write_pr.return_value, "body": body}
        def git_update(command, *args, raw=False):
            if command == "cat-file":
                return self.readme_bytes()
            return {"rev-parse": "a" * 40, "diff": "README.md\0"}.get(command, "")

        self.git.side_effect = git_update
        if reviewed_args:
            previous_head, publication_head = "b" * 40, "a" * 40
            ref = "refs/heads/" + branch
            previous = {"number": 22, "state": "open", "draft": False, "base": {"ref": "main"},
                        "head": {"sha": previous_head, "ref": branch},
                        "body": f"<!-- mod-update-orchestrate:pr nexus_id=123 file_id=9001 verified_head={previous_head} route=update -->"}
            if prior_reviewed:
                previous["body"] += "\n<!-- reviewed-translation-v1 sha256=fixture -->"
            self.pr_before = previous
            self.github.pulls.side_effect = lambda queried: [previous] if queried in (None, branch) else []
            live = {**previous, "head": {"sha": publication_head, "ref": branch}}
            self.github.pull.return_value = live
            self.github.pull_review_state.return_value = (previous["body"], frozenset())
            self.github.write_pr.side_effect = lambda prev, branch, title, body, draft: {**live, "body": body}
            git_default = self.git.side_effect
            remote = previous_head

            def reviewed_git(command, *args, **kwargs):
                nonlocal remote
                if command == "push":
                    remote = publication_head
                if command == "ls-remote":
                    return remote + "\t" + ref
                return git_default(command, *args, **kwargs)
            self.git.side_effect = reviewed_git
        values = {"filename": "new.zip", "nexus_last_updated": "2026-11-25T00:00:00Z",
                  "version": "2", "downloaded": "2026-11-25", "acquisition_method": "drive-intake"}
        archive_path = self.scratch / "test.zip"
        with zipfile.ZipFile(archive_path, "w") as archive:
            archive.writestr("Example/Example.mod", "ok")
            if reviewed_args:
                archive.writestr("Example/Example_localization.lua", REVIEW_NEW)
            for path in git_metadata:
                archive.writestr(path, "metadata")
        data = archive_path.read_bytes()
        receipt = replace(RECEIPT, md5=hashlib.md5(data).hexdigest())
        drive = Mock()
        drive.download.side_effect = lambda file_id, dest, limit: dest.write_bytes(data)
        skill = self.scratch / "skill"
        skill.mkdir(exist_ok=True)
        env = {"SKILL_ROOT": str(skill), "RUNNER_TEMP": str(self.scratch), "MOD_UPDATE_CACHE_DIR": "",
               "GDRIVE_PROCESSED_FOLDER_ID": "processed", "GOOGLE_ACCESS_TOKEN": "fake"}
        with (patch.dict(os.environ, env),
              patch("scripts.mod_update_orchestrate.main.run_git",
                    side_effect=lambda _, *args, **kwargs: self.git(*args, **kwargs)),
              patch("scripts.mod_update_orchestrate.main.GitHub", return_value=self.github),
              patch("scripts.mod_update_orchestrate.main.DriveClient", return_value=drive),
              patch("scripts.mod_update_orchestrate.main.emit", self.emit),
              patch("scripts.mod_update_orchestrate.process.latest_receipt", return_value=receipt),
              patch("scripts.mod_update_orchestrate.process.registry_mod", return_value=self.mod),
              patch("scripts.mod_update_orchestrate.process.folder_id", return_value=None),
              patch("scripts.mod_update_orchestrate.process.matches_issue", return_value=True),
              patch("scripts.mod_update_orchestrate.process.updates", return_value=values),
              patch("scripts.mod_update_orchestrate.process.update_readme", return_value=b""),
              patch("scripts.mod_update_orchestrate.process.stage_raw"),
              patch("scripts.mod_update_orchestrate.process.lint_changes", side_effect=lint_error)):
            args = ["process", "--nexus-id", "123", "--issue", "7", "--file-id", "9001", "--review-mode", mode]
            args.extend(reviewed_args)
            return main([*args, "--dry-run"] if dry_run else args, root=self.root)

    def reviewed_fixture(self, source_expression='"Start"'):
        loc_path = "Example_localization.lua"
        self.baseline.return_value = {loc_path: REVIEW_OLD}
        self.loc.workset = self.scratch / "generated.json"
        document = {**PENDING, "old": {"sha256": hashlib.sha256(REVIEW_OLD).hexdigest()},
                    "new": {"sha256": hashlib.sha256(REVIEW_NEW).hexdigest()},
                    "immutableContractSha256": "e" * 64,
                    "translationBinding": {"rulesSha256": "f" * 64, "glossarySha256": "d" * 64},
                    "units": [{**PENDING["units"][0], "new": {"sourceExpression": {"raw": source_expression}}}]}
        self.loc.generate.return_value = document
        evidence = review_template(document, 123, 9001, REVIEW_OLD, REVIEW_NEW)
        evidence.update(reviewer="maintainer", reviewReference="https://github.com/example/mods/pull/42#issuecomment-123")
        evidence["units"][0]["translation"] = "開始"
        return evidence

    def replay(self, evidence, **kwargs):
        path = self.scratch / "review.json"
        path.write_text(json.dumps(evidence), encoding="utf-8")
        return self.run_update(reviewed_args=("--regenerate", "--reviewed-input", str(path)), **kwargs)

    # Scenario: Preview and replay a reviewed value over a versioned PR for the same file.
    # Purpose: Bind retrievable evidence to the new commit, retain lease, and skip API and merge.
    def test_UnitT22_reviewed_cli_replays_over_previous_head(self):
        evidence = self.reviewed_fixture(r'"{#color(255,0,0)}Ammo %d \u{E000}{#reset()}\nDetails"')
        translation = '{#color(255,0,0)}"彈藥" %d \ue000{#reset()}\n詳細資料'
        evidence["units"][0]["translation"] = translation
        self.assertEqual(self.run_update(dry_run=True, reviewed_args=("--regenerate", "--review-template"),
                                         prior_reviewed=True), 0)
        template = json.loads(self.emit.call_args.args[0])
        self.assertEqual(template["immutableContractSha256"], evidence["immutableContractSha256"])
        self.assertEqual(self.replay(evidence, prior_reviewed=True), 0)
        self.loc.translate.assert_not_called()
        self.github.merge_pr.assert_not_called()
        applied = self.loc.apply.call_args.args[0]["units"][0]["suggestedZhTwExpression"]
        self.assertEqual(decode_lua_string(applied), translation)
        body = self.github.write_pr.call_args.args[3]
        sha, data = re.search(r"reviewed-translation-v1 sha256=(\w+) data=(\S+) -->", body).groups()
        raw = base64.b64decode(data, validate=True)
        self.assertEqual(json.loads(raw), evidence)
        self.assertEqual(hashlib.sha256(raw).hexdigest(), sha)
        self.assertIn("verified_head=" + "a" * 40, body)
        self.assertIn("Reviewed-Translation-SHA256: " + sha, str(self.git.call_args_list))
        ref = "refs/heads/" + update_branch(self.mod.name, RECEIPT.version)
        self.git.assert_any_call("push", f"--force-with-lease={ref}:{'b' * 40}", "origin", f"{'a' * 40}:{ref}")

    # Scenario: An operator supplies plain text for a dynamic source or drops a literal's runtime tokens.
    # Purpose: Reject through the candidate entry before seeding approvals, applying the workset or publishing.
    def test_UnitT23_reviewed_cli_rejects_removed_source_structure(self):
        for raw in ('"Ammo %d " .. mk_icon("special")', r'"{#font(ui)}Ammo %d \u{E000}{#reset()}"'):
            evidence = self.reviewed_fixture()
            evidence["units"][0]["translation"] = "彈藥"
            unit = self.loc.generate.return_value["units"][0]
            unit["new"]["sourceExpression"]["raw"] = raw
            with self.subTest(raw=raw):
                self.assertEqual(self.replay(evidence), 1)
                self.assertEqual(unit["reviewStatus"], "pending")
                self.assertFalse(self.loc.workset.exists())
                self.loc.translate.assert_not_called()
                self.loc.apply.assert_not_called()
                self.github.write_pr.assert_not_called()
                self.assertFalse(any(c.args[0] == "push" for c in self.git.call_args_list))

    # Scenario: The review names stale bytes or a key belonging to another unit.
    # Purpose: Reject before the workset is written or a PR is updated.
    def test_UnitT24_reviewed_cli_rejects_before_write(self):
        for field in ("newSha256", "key"):
            evidence = self.reviewed_fixture()
            (evidence if field == "newSha256" else evidence["units"][0])[field] = "stale"
            self.assertEqual(self.replay(evidence), 1)
            self.assertFalse(self.loc.workset.exists())
            self.loc.apply.assert_not_called()
            self.github.write_pr.assert_not_called()

    # Scenario: One reviewed unit is approved while another still needs the adapter.
    # Purpose: Resume with the seeded review intact and reject an adapter that overwrites it.
    def test_UnitT25_partial_review_resumes_remaining_unit(self):
        evidence = self.reviewed_fixture()
        second = {**PENDING["units"][0], "unitId": "b", "key": "stop",
                  "new": {"sourceExpression": {"raw": '"Stop " .. mk_icon("special")'}}}
        self.loc.generate.return_value["units"] = [*PENDING["units"], second]

        def resume(document, **options):
            self.assertEqual(json.loads(self.loc.workset.read_text(encoding="utf-8")), document)
            approved, pending = document["units"]
            self.assertEqual((approved["reviewStatus"], pending["reviewStatus"]), ("approved", "pending"))
            result = {**document, "units": [approved, {**pending, "reviewStatus": "approved",
                                                       "suggestedZhTwExpression": '"停止 " .. mk_icon("special")'}]}
            self.loc.workset.write_text(json.dumps(result), encoding="utf-8")
            return 0, {}, result

        self.loc.translate.side_effect = resume
        self.assertEqual(self.replay(evidence), 0)
        self.github.write_pr.reset_mock()

        def changed(document, **options):
            status, summary, result = resume(document, **options)
            result["units"][0] = {**result["units"][0], "suggestedZhTwExpression": '"覆寫"'}
            return status, summary, result

        self.loc.translate.side_effect = changed
        self.assertEqual(self.replay(evidence), 1)
        self.github.write_pr.assert_not_called()

    # Scenario: An exact review passes binding but the Receipt or syntax gate rejects it.
    # Purpose: A human decision cannot bypass the publication gates.
    def test_UnitT26_reviewed_cli_requires_receipt_and_lint(self):
        evidence = self.reviewed_fixture()
        self.loc.apply.side_effect = LocalizationError("Receipt 未通過")
        self.assertEqual(self.replay(evidence), 1)
        self.loc.apply.side_effect = None
        self.assertEqual(self.replay(evidence, lint_error=LocalizationSyntaxError("invalid Lua")), 1)
        self.github.write_pr.assert_not_called()
        self.assertFalse(any(c.args[0] == "push" for c in self.git.call_args_list))

    # Scenario: Ordinary regeneration targets the versioned branch of an open reviewed PR.
    # Purpose: Keep publication under manual review and stop before generating a candidate.
    def test_UnitT27_ordinary_regeneration_preserves_reviewed_pr(self):
        self.loc.translate.return_value = (0, {}, READY)
        self.assertEqual(self.run_update(mode="auto", reviewed_args=("--regenerate",), prior_reviewed=True), 1)
        self.assertIn("reviewed-translation-v1", self.pr_before["body"])
        self.assertTrue(all(call.args[0] in {"status", "fetch", "rev-parse"} for call in self.git.call_args_list))
        self.loc.generate.assert_not_called()
        self.github.write_pr.assert_not_called()
        self.github.merge_pr.assert_not_called()

    # Scenario: Ordinary regeneration targets the versioned branch of an open PR without reviewed evidence.
    # Purpose: Keep the existing candidate, leased push and automatic merge behavior.
    def test_UnitT28_ordinary_regeneration_updates_unreviewed_pr(self):
        self.loc.translate.return_value = (0, {}, READY)
        self.assertEqual(self.run_update(mode="auto", reviewed_args=("--regenerate",)), 0)
        self.loc.apply.assert_called_once()
        ref = "refs/heads/" + update_branch(self.mod.name, RECEIPT.version)
        self.git.assert_any_call("push", f"--force-with-lease={ref}:{'b' * 40}", "origin", f"HEAD:{ref}")
        self.assertNotIn("reviewed-translation-v1", self.github.write_pr.call_args.args[3])
        self.github.merge_pr.assert_called_once_with(22, "a" * 40)
        result = "結果：已建 PR #22（https://github.com/owner/mods/pull/22）"
        self.assertIn(result, self.messages())
        self.github.note.assert_called_once_with(7, "update-pr", result)
        self.assertIn("localization-decision", self.github.resolve.call_args.args[1])
        self.assertEqual(self.github.resolve.call_args.args[2], {"technical-localization"})

    def test_pr_title_uses_unknown_for_missing_baseline_version(self):
        self.mod.baseline_version = None
        self.loc.translate.return_value = (0, {}, READY)
        self.assertEqual(self.run_update(), 0)
        self.assertIn("未知 → 2", self.github.write_pr.call_args.args[2])
        self.assertNotIn("封存中的 .git 目錄已略過", self.github.write_pr.call_args.args[3])

    def test_git_metadata_is_skipped_and_reported_in_pr(self):
        self.loc.translate.return_value = (0, {}, READY)
        paths = ("Example/.git/config", "Example/.GiT/HEAD", "Example/a/b/.git/config",
                 "Example/.git/[path]", "Example/.git/refs/heads/main", "Example/.git/omitted")
        self.assertEqual(self.run_update(git_metadata=paths), 0)
        self.github.needs_human.assert_not_called()
        body = self.github.write_pr.call_args.args[3]
        preview = "、".join((*paths[:3], "Example/.git/&#91;path&#93;", paths[4]))
        self.assertIn(f"封存中的 .git 目錄已略過：{preview}（共 6 筆）", body)
        self.assertNotIn(paths[5], body)
        self.assertEqual((self.root / MOD / "Example.mod").read_bytes(), b"ok")
        self.assertFalse(any(path.name.casefold() == ".git" for path in (self.root / MOD).rglob("*")))

    def test_UnitT31_unknown_terms_apply_publish_and_open_review(self):
        self.loc.translate.return_value = (0, {"unknownTerms": [FLAGGED]}, READY)
        self.assertEqual(self.run_update(), 0)
        self.loc.apply.assert_called_once()
        call_pr = self.github.write_pr.call_args
        self.assertIs(call_pr.args[4], False)
        pr_body = call_pr.args[3]
        self.assertIn("## BLOCKED\n\n無", pr_body)
        row = "| start | Start Shot Recovery | Shot Recovery | 開始射擊恢復 |"
        self.assertIn(row, pr_body)
        call_issue = self.github.term_review_issue.call_args
        self.assertEqual(call_issue.args[:3], (123, "9001", "[term-review] 範例 (Nexus 123)"))
        for evidence in (row, "MOD：範例", "Nexus ID：123", "https://github.com/owner/mods/pull/22"):
            self.assertIn(evidence, call_issue.args[3])
        self.assertLess(self.github.mock_calls.index(call.write_pr(*call_pr.args)),
                        self.github.mock_calls.index(call.term_review_issue(*call_issue.args, **call_issue.kwargs)))
        self.assertIn("start ｜ Start Shot Recovery ｜ Shot Recovery ｜ 開始射擊恢復",
                      self.messages())
        self.github.needs_human.assert_not_called()

    def test_UnitT32_dry_run_previews_term_review_without_writes(self):
        self.loc.translate.return_value = (0, {"unknownTerms": [FLAGGED]}, READY)
        self.assertEqual(self.run_update(dry_run=True), 0)
        messages = self.messages()
        for evidence in ("預計建立或更新 Issue", "[term-review] 範例 (Nexus 123)", "Shot Recovery", "開始射擊恢復"):
            self.assertIn(evidence, messages)
        self.loc.apply.assert_not_called()
        self.github.write_pr.assert_not_called()
        self.github.term_review_issue.assert_not_called()
        self.github.needs_human.assert_not_called()
        self.github.note.assert_not_called()

    def test_UnitT33_other_block_reason_still_prevents_pr(self):
        self.loc.translate.return_value = (0, {"blocked": [
            {"unitId": "a", "reason": "needs_lookup_definition"},
            {"unitId": "a", "reason": "unknown_term", "details": ["Shot Recovery"]},
        ]}, READY)
        self.run_update()
        self.loc.apply.assert_not_called()
        self.github.write_pr.assert_not_called()
        self.github.term_review_issue.assert_not_called()
        self.github.needs_human.assert_called_once()
        detail = self.github.needs_human.call_args.args[2]
        self.assertIn("needs_lookup_definition", detail)
        self.assertIn("Shot Recovery", detail)

    def test_UnitT34_legacy_unknown_term_with_translation_publishes(self):
        pending = {**READY, "units": [{**READY["units"][0], "reviewStatus": "pending"}]}
        self.loc.translate.return_value = (0, {"blocked": [
            {"unitId": "a", "reason": "unknown_term", "details": ["Shot Recovery"]}]}, pending)
        self.run_update()
        applied, summary = self.loc.apply.call_args.args
        self.assertEqual(applied["units"][0]["reviewStatus"], "approved")
        self.assertEqual(summary["blocked"], [])
        self.assertTrue(self.loc.apply.call_args.kwargs["rewrite_workset"])
        self.assertIn("Shot Recovery", self.github.write_pr.call_args.args[3])
        self.github.term_review_issue.assert_called_once()

    def messages(self):
        return "\n".join(event.args[0] for event in self.emit.call_args_list)

    # Scenario: 發布 PR 後術語 Issue 寫入連續失敗，GitHub 恢復後重跑同一版本。
    # Purpose: 從既有 PR 補同步，並保留原 PR 與翻譯候選。
    def test_UnitT35_exhausted_review_issue_is_recovered_from_published_pr(self):
        second = {**FLAGGED, "unitId": "b", "key": "stop", "terms": ["*Other Term*", "End Shot"]}
        self.loc.translate.return_value = (0, {"unknownTerms": [FLAGGED, second]}, READY)
        sleeper = Mock()
        no_issues = (200, {}, b"[]")
        label = (200, {}, b"{}")
        transport = Mock(side_effect=[label, no_issues, no_issues, (503, {}, b"")] * 3)
        with patch.dict(os.environ, {"GITHUB_TOKEN": "fake", "GITHUB_REPOSITORY": "owner/mods"}):
            review = GitHub(transport)
        self.github.term_review_issue.side_effect = lambda *args: review.term_review_issue(*args, sleeper=sleeper)
        self.github.discussions_resolved.return_value = True

        self.assertEqual(self.run_update(mode="auto"), 1)

        self.assertEqual(sleeper.call_args_list, [call(1), call(2)])
        self.assertEqual([event.args[0] for event in transport.call_args_list], ["GET", "GET", "GET", "POST"] * 3)
        self.github.write_pr.assert_called_once()
        body = self.github.write_pr.call_args.args[3]
        for evidence in ("Shot Recovery", "&#42;Other Term&#42;", "End Shot"):
            self.assertIn(evidence, body)
        self.github.discussions_resolved.assert_not_called()
        self.github.merge_pr.assert_not_called()
        self.github.needs_human.assert_not_called()
        self.assertFalse(any(event.args[0] in {"restore", "reset", "clean"} for event in self.git.call_args_list))
        messages = self.messages()
        for evidence in ("PR #22 已發布", "術語審查 Issue 寫入失敗", "HTTP 503",
                         "Shot Recovery", "*Other Term*、End Shot"):
            self.assertIn(evidence, messages)
        self.assertNotIn("&#", messages)

        pull = {**self.github.write_pr.return_value, "body": body}
        self.github.pulls.side_effect = lambda branch: [pull] if branch == pull["head"]["ref"] else []
        transport.reset_mock()
        transport.side_effect = [label, no_issues, no_issues, (403, {}, b""),
                                 label, no_issues, no_issues, (201, {}, b'{"number": 31}')]
        self.git.reset_mock()
        self.assertEqual(self.run_update(mode="auto"), 1)
        self.assertEqual(self.run_update(mode="auto"), 0)

        self.assertEqual([event.args[0] for event in transport.call_args_list], ["GET", "GET", "GET", "POST"] * 2)
        self.assertEqual(self.github.term_review_issue.call_args_list,
                         [self.github.term_review_issue.call_args] * 3)
        self.loc.apply.assert_called_once()
        self.github.write_pr.assert_called_once()
        self.github.merge_pr.assert_not_called()
        self.assertFalse(any(event.args[0] == "push" for event in self.git.call_args_list))
        self.assertIn("術語審查 Issue #31 已同步（PR #22）", self.messages())

    def test_UnitT36_term_review_displays_lua_literals_and_complex_expressions(self):
        flagged = {**FLAGGED, "key": "start_key#", "source": r'"\u{53}elect \z    \"A|B\"\n*strongly*"',
                   "terms": ["Shot_Recovery", "a~b"], "translation": r"'選擇 \034A|B\x22\r\n[`#] <&>'"}
        compound = {**FLAGGED, "unitId": "b", "key": "compound",
                    "source": 'Localize("Term|Choice") .. " two  spaces"',
                    "translation": r'Localize("Term|Choice") .. " \"引號\""'}
        self.loc.translate.return_value = (0, {"unknownTerms": [flagged, compound]}, READY)
        self.assertEqual(self.run_update(), 0)
        rows = [
            '| start&#95;key&#35; | Select "A&#124;B"<br>&#42;strongly&#42; | '
            'Shot&#95;Recovery、a&#126;b | 選擇 "A&#124;B"<br>&#91;&#96;&#35;&#93; &#60;&amp;&#62; |',
            '| compound | Localize("Term&#124;Choice") .. " two  spaces" | Shot Recovery | '
            'Localize("Term&#124;Choice") .. " &#92;"引號&#92;"" |',
        ]
        for display in (self.github.write_pr.call_args.args[3], self.github.term_review_issue.call_args.args[3]):
            for row in rows:
                self.assertIn(row, display)
        messages = self.messages()
        self.assertIn(r'start_key# ｜ Select "A|B"\n*strongly* ｜ Shot_Recovery、a~b ｜ 選擇 "A|B"\n[`#] <&>',
                      messages)
        self.assertIn(r'Localize("Term|Choice") .. " \"引號\""', messages)
        self.assertNotIn("&#", messages)
        self.assertNotIn("<br>", messages)

    # Scenario: Skill 回傳查詞回退與保留運算式，工作集已完成處置。
    # Purpose: 走正常套用及 PR 流程，並將原因、版本與實際採用值送至術語 Issue。
    def test_UnitT37_text_reviews_publish_with_reasons_and_version(self):
        source = 'Localize("loc_zone_expeditions") .. helper("Expedition: %s")'
        lookup = {**FLAGGED, "reason": "needs_lookup_definition", "adoption": "english_fallback",
                  "source": '"Shot Recovery"', "translation": '"Shot Recovery"'}
        preserved = {"unitId": "b", "key": "expedition", "source": source, "translation": source,
                     "terms": ["Expedition: %s"], "reason": "complex_expression",
                     "adoption": "preserved_expression"}
        document = {**READY, "units": [*READY["units"], {
            "unitId": "b", "key": "expedition", "action": "AI_REQUIRED", "reviewStatus": "preserved",
            "suggestedZhTwExpression": None,
        }]}
        exhausted = {**FLAGGED, "reason": "max_corrections_reached", "adoption": "existing_zh_tw",
                     "lastFailure": [{"category": "meaning", "detail": "語意有誤"}]}
        self.loc.translate.return_value = (0, {"termReviews": [lookup, preserved, exhausted]}, document)

        self.assertEqual(self.run_update(), 0)
        self.loc.apply.assert_called_once()
        issue_body = self.github.term_review_issue.call_args.args[3]
        for evidence in ("範例", "版本：2", "PR：", "待確認詞", "needs&#95;lookup&#95;definition",
                         "complex&#95;expression", "回退英文", "原樣保留運算式", "Expedition: %s",
                         "Localize", "Shot Recovery", "max&#95;corrections&#95;reached",
                         "最後一次失敗：meaning：語意有誤"):
            self.assertIn(evidence, issue_body)

    # Scenario: 第一次候選完成後 main 改變，第二次從新基準重建。
    # Purpose: 重建一次後才標記人工待辦，舊候選無法發布。
    def test_UnitT40_second_main_race_stops_publication(self):
        with (patch("scripts.mod_update_orchestrate.process.latest_receipt", return_value=RECEIPT),
              patch("scripts.mod_update_orchestrate.process.registry_mod", return_value=self.mod),
              patch("scripts.mod_update_orchestrate.process.download"),
              patch("scripts.mod_update_orchestrate.process.locate_mod"),
              patch("scripts.mod_update_orchestrate.process.read_tree"),
              patch("scripts.mod_update_orchestrate.process.restore") as restore,
              patch("scripts.mod_update_orchestrate.process.candidate", return_value=False) as rebuild,
              patch("scripts.mod_update_orchestrate.process.publish") as publication):
            process(self.root, self.git, self.github, Mock(), "processed", 7, 123, 9001,
                    self.scratch / "skill", self.scratch, self.scratch / "cache", emit=self.emit)
        self.assertEqual(rebuild.call_count, 2)
        self.assertEqual(restore.call_count, 2)
        self.assertEqual(self.github.needs_human.call_args.args[:2], (7, "main"))
        publication.assert_not_called()

    # Scenario: 排入 matrix 後，repo 已手動更新到收件版本。
    # Purpose: 在下載及 PR 處理前結束，並向 step summary 提供版本。
    def test_UnitT50_recorded_version_stops_before_download(self):
        # Given
        self.mod.baseline_version = "v2"
        drive = Mock()
        with (patch("scripts.mod_update_orchestrate.process.latest_receipt", return_value=RECEIPT),
              patch("scripts.mod_update_orchestrate.process.registry_mod", return_value=self.mod),
              patch("scripts.mod_update_orchestrate.process.download") as download):
            # When
            process(self.root, self.git, self.github, drive, "processed", 7, 123, 9001,
                    self.scratch / "skill", self.scratch, self.scratch / "cache", emit=self.emit)
        # Then
        self.assertIn("repo 紀錄已是版本 v2", self.emit.call_args.args[0])
        download.assert_not_called()
        self.github.pulls.assert_not_called()

    def run_process_error(self, error, *, dry_run=False):
        with (patch("scripts.mod_update_orchestrate.process.latest_receipt", return_value=RECEIPT),
              patch("scripts.mod_update_orchestrate.process.registry_mod", return_value=self.mod),
              patch("scripts.mod_update_orchestrate.process.download"),
              patch("scripts.mod_update_orchestrate.process.locate_mod"),
              patch("scripts.mod_update_orchestrate.process.read_tree"),
              patch("scripts.mod_update_orchestrate.process.candidate", side_effect=error)):
            process(self.root, self.git, self.github, Mock(), "processed", 7, 123, 9001,
                    self.scratch / "skill", self.scratch, self.scratch / "cache",
                    dry_run=dry_run, emit=self.emit)

    # Scenario: A blocked Skill result contains only technical verification reasons.
    # Purpose: Write a technical marker note and warning without adding needs-human.
    def test_UnitT51_technical_block_writes_note_and_warning(self):
        block = classify_workset_result({
            "status": "blocked", "reason": "color_name: unsupported_generated_localization_key",
            "counts": {"blocked": 1}, "unitCount": 10,
        })
        with patch("builtins.print") as output:
            self.run_process_error(LocalizationBlocked(block))
        self.github.note.assert_called_once()
        self.assertEqual(self.github.note.call_args.args[:2], (7, "technical-localization"))
        self.github.resolve.assert_called_once_with(7, {"localization", "localization-decision"}, {"update-pr"})
        self.github.needs_human.assert_not_called()
        self.assertIn("結果：技術驗證阻擋", [call.args[0] for call in self.emit.call_args_list])
        self.assertTrue(any(call.args[0].startswith("::warning title=P3 技術驗證阻擋::Nexus 123 ")
                            for call in output.call_args_list))

    # Scenario: A structured blocker explicitly asks for a human decision.
    # Purpose: Keep human routing concrete and use the localization-decision marker.
    def test_UnitT52_structured_human_block_uses_decision_route(self):
        block = classify_workset_result({
            "status": "ready", "blockingContract": "localization-blockers-v1",
            "outcome": "needs-human-decision", "blockers": [{
                "code": "ambiguous_owner", "detailCode": None, "scope": "unit", "side": "new",
                "key": "loc_key", "expression": None, "stage": "unit-classification",
                "missingEvidence": "擁有者", "humanDecision": None,
            }], "humanDecisions": [{"required": True, "decision": "選擇擁有者"}],
        })
        self.run_process_error(LocalizationBlocked(block))
        self.github.needs_human.assert_called_once()
        self.assertEqual(self.github.needs_human.call_args.args[:2], (7, "localization-decision"))
        self.github.resolve.assert_called_once_with(7, {"localization"}, {"technical-localization", "update-pr"})
        self.assertIn("選擇擁有者", self.github.needs_human.call_args.args[2])
        self.assertIn("結果：待人判斷：選擇擁有者", [call.args[0] for call in self.emit.call_args_list])

    # Scenario: Dry-run encounters a technical blocked result.
    # Purpose: Report the classification without any GitHub write.
    def test_UnitT53_dry_run_technical_block_has_no_github_writes(self):
        block = classify_workset_result({"status": "blocked", "reason": "missing_ast"})
        with patch("builtins.print"):
            self.run_process_error(LocalizationBlocked(block), dry_run=True)
        self.github.note.assert_not_called()
        self.github.needs_human.assert_not_called()
        self.github.resolve.assert_not_called()

    # Scenario: Technical blocker text contains workflow-command and HTML injection payloads.
    # Purpose: Emit only the intended warning command and keep all other summary lines inert.
    def test_UnitT54_technical_block_sanitizes_annotation_and_summary(self):
        block = classify_workset_result({
            "blockingContract": "localization-blockers-v1", "outcome": "future%\n::error::outcome",
            "reason": "raw", "blockers": [{
                "code": "unsafe", "detailCode": None, "scope": "unit", "side": "new",
                "key": None, "expression": '"##[error]forged" .. key\n::error::x<script>%', "stage": "scan",
                "missingEvidence": "missing", "humanDecision": None,
            }], "humanDecisions": [],
        })
        with patch("builtins.print") as output:
            self.run_process_error(LocalizationBlocked(block))
        printed = [call.args[0] for call in output.call_args_list]
        emitted = [call.args[0] for call in self.emit.call_args_list]
        self.assertEqual(sum(line.startswith("::warning ") for line in printed), 1)
        self.assertIn("%25", printed[0])
        self.assertNotIn("::error::", printed[0])
        self.assertFalse(any(line.startswith("::") for line in emitted))
        self.assertNotIn("##[", "\n".join((*printed, *emitted)))
        self.assertNotIn("<script>", "\n".join((*printed, *emitted)))

    # Scenario: Existing manual, tree, and generic processing errors leave through their legacy handlers.
    # Purpose: Prefix each step-summary outcome while preserving its original diagnostic and label route.
    def test_UnitT55_existing_human_handlers_emit_result_prefix(self):
        cases = (
            (NeedsHuman("publication", "選擇發布方式"), "結果：待人判斷：選擇發布方式"),
            (TreeError("版面無法確認"), "結果：待人判斷：版面無法確認"),
            (LocalizationError("本地化失敗"), "結果：待人判斷：本地化失敗"),
        )
        for error, expected in cases:
            with self.subTest(error=type(error).__name__):
                self.github.reset_mock()
                self.emit.reset_mock()
                self.run_process_error(error)
                self.assertEqual(self.emit.call_args_list[0].args[0], expected)
                self.github.resolve.assert_called_once_with(7, set(), {"technical-localization", "update-pr"})

    # Scenario: A later generic localization failure follows an earlier technical blocker note.
    # Purpose: Resolve only the technical note after creating the outstanding human note.
    def test_UnitT57_localization_error_resolves_prior_technical_note(self):
        error = LocalizationError("localization failed")
        self.run_process_error(error)
        self.github.needs_human.assert_called_once_with(7, "localization", str(error))
        self.github.resolve.assert_called_once_with(7, set(), {"technical-localization", "update-pr"})
        self.assertLess(
            self.github.mock_calls.index(call.needs_human(7, "localization", str(error))),
            self.github.mock_calls.index(call.resolve(7, set(), {"technical-localization", "update-pr"})),
        )

    # Scenario: 自動更新的 localization 候選檔有語法錯誤。
    # Purpose: 保留解析診斷，並在寫入 PR 前中止。
    def test_UnitT56_invalid_lua_stops_publication(self):
        # Given
        error = LocalizationSyntaxError("example_localization.lua:2: unexpected symbol")
        with (patch("scripts.mod_update_orchestrate.process.latest_receipt", return_value=RECEIPT),
              patch("scripts.mod_update_orchestrate.process.registry_mod", return_value=self.mod),
              patch("scripts.mod_update_orchestrate.process.download"),
              patch("scripts.mod_update_orchestrate.process.locate_mod"),
              patch("scripts.mod_update_orchestrate.process.read_tree"),
              patch("scripts.mod_update_orchestrate.process.candidate", return_value=("title", "body", [])),
              patch("scripts.mod_update_orchestrate.process.lint_changes", side_effect=error) as lint,
              patch("scripts.mod_update_orchestrate.process.restore") as restore,
              patch("scripts.mod_update_orchestrate.process.publish") as publication):
            # When
            with self.assertRaisesRegex(LocalizationSyntaxError, "example_localization.lua:2:"):
                process(self.root, self.git, self.github, Mock(), "processed", 7, 123, 9001,
                        self.scratch / "skill", self.scratch, self.scratch / "cache", emit=self.emit)
        # Then
        lint.assert_called_once_with(self.git, "a" * 40, localized_source_keys_by_path={})
        restore.assert_called_once_with(self.git, "a" * 40, (MOD, "README.md", ".hash/Example.hash"))
        publication.assert_not_called()

    # Scenario: Nexus 正式版取代 hotfix，且封存基準與現有程式不同。
    # Purpose: C5 列出原有私人修改、保留修改與 private_fix_commit，清除 hotfix 來源。
    def test_UnitT60_c5_keeps_private_fix_when_official_replaces_hotfix(self):
        # Given
        # 此流程測試使用純文字佔位內容；Lua 載入與阻擋另有專屬測試。
        self.enterContext(patch("scripts.mod_update_orchestrate.loc_layout.validate_survival", return_value=[]))
        readme = self.root / "README.md"
        readme.write_text("# 遊戲體驗改善\n\n### [Example](https://www.nexusmods.com/warhammer40kdarktide/mods/123)\n"
                          "- MOD 版本：1\n- MOD 網站最後更新日期：待補\n- MOD 檔案名稱：patch.zip\n"
                          "- 手動維護最後下載日期：2026-11-24\n", encoding="utf-8")
        hash_file = self.root / PATHS[2]
        hash_file.parent.mkdir()
        hash_file.write_text("acquisition_method=author-hotfix\nsource_url=https://example.invalid/patch\n"
                             "private_fix_commit=old\nprivate_fix_paths=Example.mod\n", encoding="utf-8")
        (self.root / MOD / "Example.mod").write_bytes(b"private")
        ready = {"units": [], "translationBinding": {"rulesSha256": "rules", "glossarySha256": "terms"}}
        self.loc.translate.return_value = (0, {}, ready)
        self.loc.generate.return_value = ready
        self.loc.relative = "Example_localization.lua"
        self.loc.apply.return_value = (b"translation\r\n", ["combat_duration", "stim_trigger_mode"])
        self.loc.localized_source_lint_keys = frozenset({'return["game_localized"]'})
        receipt = self.enterContext(patch("scripts.mod_update_orchestrate.process.latest_receipt"))
        receipt.return_value = RECEIPT
        self.enterContext(patch("scripts.mod_update_orchestrate.process.matches_issue", return_value=True))
        self.enterContext(patch("scripts.mod_update_orchestrate.process.find_base", return_value=self.scratch / "base"))
        self.enterContext(patch("scripts.mod_update_orchestrate.process.extract"))
        self.enterContext(patch("scripts.mod_update_orchestrate.process.locate_mod"))
        read_tree = self.enterContext(patch("scripts.mod_update_orchestrate.process.read_tree"))
        self.baseline.return_value = {"Example.mod": b"private", self.loc.relative: b"original\n"}
        read_tree.side_effect = [{"Example.mod": b"upstream"}, self.baseline.return_value]
        self.enterContext(patch("scripts.mod_update_orchestrate.process.stage_raw"))
        self.enterContext(patch("scripts.mod_update_orchestrate.process.validate_git"))
        self.enterContext(patch("scripts.mod_update_orchestrate.process.folder_id", return_value=None))
        archive = self.scratch / "new"
        archive.write_bytes(b"zip")
        values = dict(filename="new.zip", nexus_last_updated="2026-11-25T00:00:00Z",
                      version="2", downloaded="2026-11-25", acquisition_method="drive-intake")
        self.enterContext(patch("scripts.mod_update_orchestrate.process.updates", return_value=values))
        # When
        localized_source_keys_by_path = {}
        _, body, conflicts, _ = candidate(
            self.root, self.git, self.github, Mock(), "processed", ISSUE, 7, RECEIPT,
            self.mod, PATHS, archive, {"Example.mod": b"upstream", self.loc.relative: b"new"},
            self.scratch, self.scratch / "cache", self.scratch / "skill", "a" * 40,
            max_items=None, dry_run=False, emit=self.emit,
            localized_source_keys_by_path=localized_source_keys_by_path,
        )
        # Then
        self.assertEqual(localized_source_keys_by_path, {
            f"{PATHS[0]}/{self.loc.relative}": frozenset({'return["game_localized"]'}),
        })
        self.assertIn("偵測到私人修正", body)
        self.assertIn("Example.mod", body)
        self.assertIn(f"- {self.loc.relative} ｜ {FALLBACK_NOTE}", body)
        self.assertIn(f"- {self.loc.relative} ｜ 已自動去除多餘外層引號：combat_duration、stim_trigger_mode", body)
        saved = _read_hash(hash_file)
        self.assertEqual((saved["private_fix"], saved["private_fix_commit"]), ("true", "old"))
        self.assertEqual(saved["private_fix_paths"], "Example.mod")
        self.assertNotIn("source_url", saved)
        self.assertIn("私人修正（非官方）", readme.read_text(encoding="utf-8"))
        self.assertEqual((self.root / MOD / "Example.mod").read_bytes(), b"private")
        self.assertEqual((self.root / MOD / self.loc.relative).read_bytes(), b"translation\n")
        self.assertFalse(conflicts)

    # Scenario: Skill Apply 成功，但共同出口的 OLD 存續驗證拒絕候選。
    # Purpose: 轉成 NeedsHuman 並在安裝、metadata、PR 寫入之前停止。
    def test_UnitT62_survival_failure_stops_candidate(self):
        self.loc.relative = "Example_localization.lua"
        self.loc.generate.return_value = READY
        self.loc.translate.return_value = (0, {}, READY)
        self.loc.apply.return_value = (b"return {}", [])
        self.baseline.return_value = {self.loc.relative: b"return {}"}
        error = LocalizationValidationError('def_abb["shout"] 欄位 [3] 遺失')
        with patch("scripts.mod_update_orchestrate.process.find_base", return_value=None), \
                patch("scripts.mod_update_orchestrate.loc_layout.validate_survival", side_effect=error), \
                patch("scripts.mod_update_orchestrate.process.install_tree") as install:
            with self.assertRaisesRegex(NeedsHuman, "Example_localization.lua.*shout.*3") as caught:
                self.build_candidate()
        self.assertEqual(caught.exception.reason, "localization")
        install.assert_not_called()
        self.github.write_pr.assert_not_called()
        self.assertFalse((self.root / "README.md").exists())

    # Scenario: 私人修正刪除了上游檔案並登記在 private_fix_paths，之後的更新候選維持刪除或把檔案帶回。
    # Purpose: 維持刪除時不再要求人工確認；候選重新帶回已刪除的檔案時仍然擋下。
    def test_UnitT66_registered_private_deletion_passes_only_while_preserved(self):
        loc_path = "Example_localization.lua"
        hash_file = self.root / PATHS[2]
        hash_file.parent.mkdir()
        hash_file.write_text("private_fix_paths=Removed.lua\n", encoding="utf-8")
        self.baseline.return_value = {loc_path: b"return {}\n"}
        ready = {"units": []}
        self.loc.relative = loc_path
        self.loc.generate.return_value = ready
        self.loc.translate.return_value = (0, {}, ready)
        self.loc.apply.return_value = (b"return {}\n", [])

        class PassedGuard(Exception):
            pass

        for upstream, blocked in (({loc_path: b"return {}"}, False),
                                  ({loc_path: b"return {}", "Removed.lua": b"upstream"}, True)):
            with self.subTest(blocked=blocked):
                with (patch("scripts.mod_update_orchestrate.process.find_base", return_value=None),
                      patch("scripts.mod_update_orchestrate.loc_layout.validate_survival", return_value=[]),
                      patch("scripts.mod_update_orchestrate.process.folder_id",
                            side_effect=PassedGuard) as after_guard):
                    expected = NeedsHuman if blocked else PassedGuard
                    with self.assertRaises(expected) as caught:
                        candidate(
                            self.root, self.git, self.github, Mock(), "processed", ISSUE, 7, RECEIPT,
                            self.mod, PATHS, self.scratch / "new-archive", upstream,
                            self.scratch, self.scratch / "cache", self.scratch / "skill", "a" * 40,
                            max_items=1, dry_run=False, emit=self.emit,
                        )
                if blocked:
                    self.assertEqual(caught.exception.reason, "private-fix")
                    self.assertIn("Removed.lua", str(caught.exception))
                    after_guard.assert_not_called()
                else:
                    after_guard.assert_called_once()

    # Scenario: 沒有封存基準，候選缺少已登記的程式檔，或改動本地化載入檔。
    # Purpose: 更新在安裝候選前列出受影響的檔案，讓既有 Issue 流程要求人工確認。
    def test_UnitT65_registered_private_fix_stops_changed_candidate(self):
        loc_path = "Example_localization.lua"
        hash_file = self.root / PATHS[2]
        hash_file.parent.mkdir()
        hash_file.write_text(f"private_fix_paths=Example.mod,{loc_path}\n", encoding="utf-8")
        self.baseline.return_value = {"Example.mod": b"private fix", loc_path: b"return {legacy = true}\n"}
        ready = {"units": []}
        self.loc.relative = loc_path
        self.loc.generate.return_value = ready
        self.loc.translate.return_value = (0, {}, ready)
        self.loc.apply.return_value = (b"return {}\n", [])
        with (patch("scripts.mod_update_orchestrate.process.find_base", return_value=None),
              patch("scripts.mod_update_orchestrate.loc_layout.validate_survival", return_value=[]),
              patch("scripts.mod_update_orchestrate.process.install_tree") as install):
            with self.assertRaises(NeedsHuman) as blocked:
                self.build_candidate()
        self.assertEqual(blocked.exception.reason, "private-fix")
        self.assertIn("Example.mod", str(blocked.exception))
        self.assertIn(loc_path, str(blocked.exception))
        install.assert_not_called()
