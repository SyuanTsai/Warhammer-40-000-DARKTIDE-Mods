import base64
import hashlib
import io
import json
import os
import tempfile
import unittest
import zipfile
from contextlib import redirect_stderr
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock, call, patch

from scripts.mod_update_orchestrate.base import find_base
from scripts.mod_update_orchestrate.blocking import classify_workset_result, issue_markdown
from scripts.mod_update_orchestrate.discover import discover
from scripts.mod_update_orchestrate.github import BOT, GitHub
from scripts.mod_update_orchestrate.main import emit_stop, main
from scripts.mod_update_orchestrate.pr import PullHeadError, current_pr, publish
from scripts.mod_update_orchestrate.process import NeedsHuman, download, process, registry_mod
from scripts.mod_update_orchestrate.records import update_hash, update_readme
from scripts.mod_update_orchestrate.report import blocked_units, pr_body, term_review_section
from scripts.mod_update_watch.drive import FOLDER_MIME
from scripts.mod_update_watch.handoff import Received, build_received_marker
from scripts.mod_update_watch.issues import GitHubError
from scripts.mod_update_watch.registry import load_registry


def issue(body="", **fields):
    return {"number": 7, "state": "open", "body": (
        "<!-- mod-update-watch:nexus_id=123 -->\n"
        "<!-- mod-update-watch:latest_file_id=9001 -->\n" + body), **fields}


def comment(receipt, **fields):
    return {"body": receipt, "user": {"login": BOT}, **fields}


def marker(file=9001, category="MAIN", *, version="2", **metadata):
    return build_received_marker(123, file, "drive", "a" * 32, category, version, **metadata)


class CliDiagnosticsTests(unittest.TestCase):
    def test_unwritable_summary_keeps_redacted_stderr_diagnostics(self):
        stderr = io.StringIO()
        with (patch("scripts.mod_update_orchestrate.main.append", side_effect=OSError("summary path")),
              redirect_stderr(stderr)):
            emit_stop(ValueError("輸入格式不符"))
        self.assertIn("ValueError: 輸入格式不符", stderr.getvalue())
        self.assertIn("無法寫入 step summary", stderr.getvalue())
        self.assertNotIn("summary path", stderr.getvalue())

    def test_process_stop_prints_redacted_exception_and_traceback(self):
        def fail(*args, **kwargs):
            raise ValueError("路徑不符 <input> test-token test-key")

        with tempfile.TemporaryDirectory() as temporary:
            scratch = Path(temporary)
            skill = scratch / "skill"
            skill.mkdir()
            summary = scratch / "summary.md"
            stderr = io.StringIO()
            with (patch.dict(os.environ, {"GOOGLE_ACCESS_TOKEN": "test-token",
                                         "ANTHROPIC_API_KEY": "test-key",
                                         "GDRIVE_PROCESSED_FOLDER_ID": "folder",
                                         "SKILL_ROOT": str(skill), "RUNNER_TEMP": str(scratch),
                                         "GITHUB_STEP_SUMMARY": str(summary)}, clear=True),
                  patch("scripts.mod_update_orchestrate.main.GitHub"),
                  patch("scripts.mod_update_orchestrate.main.process", side_effect=fail),
                  redirect_stderr(stderr)):
                result = main(["process", "--nexus-id", "395", "--file-id", "5764", "--issue", "7"],
                              root=scratch / "repo")
            self.assertEqual(result, 1)
            for output, detail in ((stderr.getvalue(), "<input>"),
                                   (summary.read_text(encoding="utf-8"), "&lt;input&gt;")):
                self.assertIn("更新編排停止（ValueError）", output)
                self.assertIn("Traceback (most recent call last):", output)
                self.assertIn("in fail", output)
                self.assertIn(f"ValueError: 路徑不符 {detail} [已遮蔽] [已遮蔽]", output)
                self.assertNotIn("test-token", output)
                self.assertNotIn("test-key", output)


class DiscoverTests(unittest.TestCase):
    # Scenario: 同主檔已有 PR，分別用指定 Nexus ID、未指定 ID 與一般排程探索。
    # Purpose: 只為指定 MOD 傳遞重建旗標，未指定 ID 時在 step summary 警告。
    def test_UnitT05_regenerate_requires_a_nexus_filter(self):
        # Given
        github = Mock()
        github.list_open_issues.return_value = [issue()]
        github.comments.return_value = [comment(marker())]
        previous = {"state": "open", "head": {"ref": "auto/mod-update/123", "sha": "a" * 40},
                    "base": {"ref": "main"}, "body": "<!-- mod-update-orchestrate:pr nexus_id=123 file_id=9001 -->"}
        github.pulls.side_effect = lambda branch: [previous] if branch == previous["head"]["ref"] else []
        mods = [SimpleNamespace(nexus_id=123, name="Example", hash_file=None, baseline_version="1")]
        with tempfile.TemporaryDirectory() as tmp, patch(
                "scripts.mod_update_orchestrate.main.GitHub", return_value=github), patch(
                "scripts.mod_update_orchestrate.main.load_registry", return_value=(mods, [])):
            for flags, action, warning in [
                (["--regenerate", "--nexus-id", "123"], "update", False),
                (["--regenerate"], "merge-check", True),
                ([], "merge-check", False),
            ]:
                with self.subTest(flags=flags):
                    output, summary = Path(tmp) / "output", Path(tmp) / "summary"
                    output.write_text("")
                    summary.write_text("")
                    # When
                    with patch.dict(os.environ, {"GITHUB_OUTPUT": str(output), "GITHUB_STEP_SUMMARY": str(summary)}):
                        status = main(["discover", "--review-mode", "auto", *flags])
                    # Then
                    self.assertEqual(status, 0)
                    matrix = json.loads(output.read_text().splitlines()[0].removeprefix("matrix="))["include"]
                    self.assertEqual([item["action"] for item in matrix], [action])
                    self.assertEqual(matrix[0].get("regenerate"), True if action == "update" else None)
                    self.assertEqual("已忽略 regenerate" in summary.read_text(encoding="utf-8"), warning)

    # Scenario: Issue 有最新 MAIN 收件，或它已寫入 SHA-256／有開啟 PR。
    # Purpose: 探索只排入尚無交付的主檔。
    def test_UnitT10_queue_only_when_unpublished(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            github = Mock()
            github.list_open_issues.return_value = [issue(), issue()]
            github.comments.return_value = [comment(marker(sha256="b" * 64))]
            matrix, _ = discover(root, github, {})
            self.assertEqual(len(matrix), 1)
            self.assertEqual(matrix[0]["action"], "update")
            self.assertEqual((matrix[0]["nexus_id"], matrix[0]["file_id"], matrix[0]["issue"],
                              matrix[0]["drive_file_id"]), (123, 9001, 7, "drive"))
            self.assertFalse(discover(root, github, {}, current=lambda *args: True)[0])
            self.assertFalse(discover(root, github, {}, mode="auto", skip_updates=True)[0])
            hash_file = root / ".hash" / "example.hash"
            hash_file.parent.mkdir()
            hash_file.write_text("main_file_id=9001\nsha256=" + "b" * 64, encoding="utf-8")
            self.assertFalse(discover(root, github, {123: SimpleNamespace(hash_file=hash_file.name)})[0])

    # Scenario: 同版本 PR 已開啟，分別以 manual 與 auto 探索。
    # Purpose: 確認 dispatch 優先於變數，且缺少 Drive 設定時仍可排入合併檢查。
    def test_UnitT15_review_mode_controls_existing_pr_matrix(self):
        # Given
        github = Mock()
        github.list_open_issues.return_value = [issue()]
        github.comments.return_value = [comment(marker())]
        previous = {"state": "open", "head": {"ref": "Update/Example-2", "sha": "a" * 40},
                    "base": {"ref": "main"}, "body": (
            "<!-- mod-update-orchestrate:pr nexus_id=123 file_id=9001 verified_head="
            + "a" * 40 + " route=update -->")}
        github.pulls.side_effect = lambda branch: [previous] if branch == previous["head"]["ref"] else []
        for variable, flags, actions in [("", [], []), ("auto", ["--review-mode", "manual"], []),
                                         ("auto", ["--skip-updates"], ["merge-check"]),
                                         ("manual", ["--review-mode", "auto"], ["merge-check"])]:
            with self.subTest(variable=variable, flags=flags), patch.dict(os.environ, {
                    "MOD_UPDATE_REVIEW_MODE": variable, "GITHUB_OUTPUT": ""}), patch(
                    "scripts.mod_update_orchestrate.main.GitHub", return_value=github), patch(
                    "scripts.mod_update_orchestrate.main.load_registry", return_value=(
                        [SimpleNamespace(nexus_id=123, name="Example", hash_file=None)], None)), patch(
                    "builtins.print") as printed:
                # When
                result = main(["discover", *flags])
                # Then
                self.assertEqual(result, 0)
                matrix = json.loads(printed.call_args.args[0])["include"]
                self.assertEqual([item["action"] for item in matrix], actions)

    # Scenario: 已登錄 MOD 的收件版本過期、非主檔、hotfix 資料不足或 Issue 有歧義。
    # Purpose: 跳過並提示正確原因，dry run 留言零寫入。
    def test_UnitT20_filter_and_dry_run(self):
        # Given
        github = Mock()
        github.list_open_issues.return_value = [issue()]
        mods = {123: SimpleNamespace(hash_file=None, baseline_version="1")}
        # When / Then
        for received, expected in [(marker(9000), "等待主檔"),
                                   (marker(9000, "OPTIONAL"), "請上傳主檔"),
                                   (marker(None, "UNKNOWN", source="hotfix"), "hotfix 收件資料不完整")]:
            github.comments.return_value = [comment(received)]
            matrix, notes = discover(Path.cwd(), github, mods, dry_run=True)
            self.assertFalse(matrix)
            self.assertIn(expected, notes[0])
        github.note.assert_not_called()
        github.comments.return_value = [comment(marker(9000, "OPTIONAL"))]
        discover(Path.cwd(), github, {})
        github.note.assert_called_once_with(7, "non-main", "請上傳 Nexus 主檔 MAIN。")
        github.list_open_issues.return_value = [issue(labels=["needs-human"])]
        github.comments.return_value = [comment(marker())]
        self.assertFalse(discover(Path.cwd(), github, {})[0])
        github.comments.return_value.append(comment("<!-- mod-update-orchestrate:human-localization -->\n\n待辦"))
        self.assertTrue(discover(Path.cwd(), github, {})[0])


class BlockFingerprintDiscoverTests(unittest.TestCase):
    fingerprint = "<!-- block-fingerprint:receipt=9001;skill=" + "a" * 40 + ";base=" + "b" * 40 + " -->"

    def setUp(self):
        self.github = Mock()
        self.github.list_open_issues.return_value = [issue(labels=["needs-human"])]
        self.human = comment("<!-- mod-update-orchestrate:human-localization -->\n\n待辦\n" + self.fingerprint)
        self.github.comments.return_value = [comment(marker()), self.human]
        self.mods = {123: SimpleNamespace(directory="Example", hash_file=None, baseline_version="1")}

    def run_discover(self, mode="auto", event="schedule", regenerate=False):
        with patch.dict(os.environ, {"GITHUB_EVENT_NAME": event}, clear=True), patch(
                "scripts.mod_update_orchestrate.discover.block_fingerprint", return_value=self.fingerprint, create=True):
            return discover(Path.cwd(), self.github, self.mods, mode=mode, regenerate=regenerate,
                            nexus_filter=123 if regenerate else None)

    # Scenario: A scheduled run sees the same unresolved localization fingerprint.
    # Purpose: Skip only the matching bot comment and label.
    def test_UnitT10_schedule_skips_matching_fingerprint(self):
        matrix, notes = self.run_discover()
        self.assertFalse(matrix)
        self.assertIn("BLOCKED 待人工，指紋未變，略過", notes[0])
        for variant in ("label", "author", "resolved", "type"):
            with self.subTest(variant=variant):
                self.setUp()
                if variant == "label":
                    self.github.list_open_issues.return_value = [issue()]
                elif variant == "author":
                    self.human["user"] = {"login": "person"}
                    self.github.comments.return_value.append(comment("<!-- mod-update-orchestrate:human-other -->\n\n待辦"))
                elif variant == "resolved":
                    self.human["body"] += "\n\n已解決"
                    self.github.comments.return_value.append(comment("<!-- mod-update-orchestrate:human-other -->\n\n待辦"))
                else:
                    self.human["body"] = self.human["body"].replace("human-localization -->", "human-localization-decision -->")
                self.assertTrue(self.run_discover()[0])

    # Scenario: Real schedules use default/manual or auto mode; local and other events also run.
    # Purpose: Event identity alone controls skipping while manual invocations retain updates.
    def test_UnitT12_schedule_manual_skips_same_fingerprint(self):
        for mode, event, expected in ((None, "schedule", 0), ("manual", "schedule", 0),
                                      ("auto", "schedule", 0), (None, "", 1),
                                      ("auto", "push", 1)):
            with self.subTest(mode=mode, event=event):
                with patch.dict(os.environ, {"GITHUB_EVENT_NAME": event}, clear=True), patch(
                        "scripts.mod_update_orchestrate.discover.block_fingerprint", return_value=self.fingerprint):
                    matrix, notes = discover(Path.cwd(), self.github, self.mods,
                                             **({"mode": mode} if mode else {}))
                self.assertEqual(len(matrix), expected)
                self.assertEqual(bool(notes), expected == 0)
        from scripts.mod_update_orchestrate.discover import blocked_unchanged
        for event in ("", "push", "workflow_dispatch"):
            with self.subTest(non_schedule=event), patch.dict(os.environ, {"GITHUB_EVENT_NAME": event}, clear=True):
                self.assertFalse(blocked_unchanged(Path.cwd(), Mock(), [], None, None))

    # Scenario: A blocked schedule still finds an existing ordinary update PR.
    # Purpose: Preserve the full merge-check entry and original flags/version branches.
    def test_UnitT15_schedule_preserves_existing_pr_merge_check(self):
        from dataclasses import asdict
        from scripts.mod_update_orchestrate.discover import latest_receipt
        self.mods[123].name = "Example"
        expected = {**asdict(latest_receipt(self.github.comments.return_value, 123)),
                    "issue": 7, "action": "merge-check", "route": "update"}
        for existing, mode, skip, recorded in ((True, "auto", False, False),
                                               (True, "auto", True, True),
                                               (True, "manual", False, False),
                                               (False, "auto", False, False),
                                               (False, "auto", True, False),
                                               (False, "auto", False, True)):
            with self.subTest(existing=existing, mode=mode, skip=skip, recorded=recorded):
                lookup = Mock(return_value=("branch", existing))
                self.mods[123].baseline_version = "2" if recorded else "1"
                with patch.dict(os.environ, {"GITHUB_EVENT_NAME": "schedule"}, clear=True), patch(
                        "scripts.mod_update_orchestrate.discover.block_fingerprint", return_value=self.fingerprint):
                    matrix, notes = discover(Path.cwd(), self.github, self.mods, mode=mode,
                                             skip_updates=skip, lookup_update=lookup)
                lookup.assert_called_once_with(123, 9001, "Example", "2")
                self.assertEqual(matrix, [expected] if existing and mode == "auto" else [])
                if not existing and not skip and recorded:
                    self.assertIn("repo 紀錄已是版本", notes[0])

    # Scenario: Each fingerprint field changes independently.
    # Purpose: Changed inputs must be retried.
    def test_UnitT20_changed_fingerprint_retries(self):
        for old, new in (("receipt=9001", "receipt=9002"), ("a" * 40, "c" * 40), ("b" * 40, "d" * 40)):
            with self.subTest(field=old):
                self.human["body"] = "<!-- mod-update-orchestrate:human-localization -->\n\n待辦\n" + self.fingerprint.replace(old, new)
                self.assertTrue(self.run_discover()[0])

    # Scenario: Manual dispatch uses each supported review and regeneration mode.
    # Purpose: A dispatch never triggers the scheduled skip.
    def test_UnitT30_dispatch_does_not_skip(self):
        for mode, event, regenerate in (("", "workflow_dispatch", False),
                                        ("manual", "workflow_dispatch", False),
                                        ("auto", "workflow_dispatch", False),
                                        ("manual", "workflow_dispatch", True),
                                        ("manual", "schedule", True)):
            with self.subTest(mode=mode, event=event, regenerate=regenerate):
                self.assertTrue(self.run_discover(mode, event, regenerate)[0])

    # Scenario: A legacy or incomplete localization comment is present.
    # Purpose: Missing evidence retains the prior behavior.
    def test_UnitT40_legacy_or_incomplete_fingerprint_retries(self):
        for suffix in ("", "<!-- block-fingerprint:receipt=9001;skill=" + "a" * 40 + " -->"):
            with self.subTest(suffix=suffix):
                self.human["body"] = "<!-- mod-update-orchestrate:human-localization -->\n\n待辦\n" + suffix
                self.assertTrue(self.run_discover()[0])


class BlockFingerprintGitTests(unittest.TestCase):
    # Scenario: An existing registered MOD tree and the configured Skill pin are available locally.
    # Purpose: Only a real Git tree can supply a comparable base fingerprint.
    def test_UnitT10_real_tree_and_missing_tree(self):
        from scripts.mod_update_orchestrate.discover import block_fingerprint, latest_receipt
        root = Path(__file__).resolve().parents[3]
        mods, _ = load_registry(root)
        mod = next(item for item in mods if item.directory and (root / "Warhammer 40,000 DARKTIDE" / "mods" / item.directory).is_dir())
        receipt = latest_receipt([comment(marker())], 123)
        value = block_fingerprint(root, receipt, mod)
        self.assertRegex(value, r"^<!-- block-fingerprint:receipt=9001;skill=[a-f0-9]{40};base=[a-f0-9]{40} -->$")
        self.assertIsNone(block_fingerprint(root, receipt, SimpleNamespace(directory="missing-directory-for-test")))


    # Scenario: A registered MOD receives a hotfix identified by SHA-256.
    # Purpose: The fingerprint preserves the hotfix receipt identity and rejects missing trees.
    def test_UnitT20_hotfix_identity_uses_archive_sha256(self):
        from scripts.mod_update_orchestrate.discover import block_fingerprint
        root = Path(__file__).resolve().parents[3]
        mods, _ = load_registry(root)
        mod = next(item for item in mods if item.directory and (root / "Warhammer 40,000 DARKTIDE" / "mods" / item.directory).is_dir())
        receipt = Received(123, None, "drive", "a" * 32, "UNKNOWN", "2", source="hotfix", sha256="b" * 64)
        fingerprint = block_fingerprint(root, receipt, mod)
        self.assertIn("receipt=sha256-" + "b" * 64 + ";skill=", fingerprint)



class RecordedVersionTests(unittest.TestCase):
    def setUp(self):
        tmp = self.enterContext(tempfile.TemporaryDirectory())
        self.root = Path(tmp)
        (self.root / "Warhammer 40,000 DARKTIDE" / "mods" / "Example").mkdir(parents=True)
        self.github = Mock()
        self.github.list_open_issues.return_value = [issue()]
        self.github.issue.return_value = issue()
        self.github.pulls.return_value = []

    def registry(self, readme_version, hash_version=None, *, hotfix_sha256=None):
        (self.root / "README.md").write_text(
            "### [Example](https://www.nexusmods.com/warhammer40kdarktide/mods/123)\n"
            f"- MOD 版本：{readme_version}\n", encoding="utf-8")
        if hash_version is not None:
            path = self.root / ".hash" / "Example.hash"
            path.parent.mkdir(exist_ok=True)
            identity = (f"main_file_id=not-applicable\nacquisition_method=author-hotfix\nsha256={hotfix_sha256}\n"
                        if hotfix_sha256 else "main_file_id=9000\n")
            path.write_text(f"nexus_id=123\nrepo_directory=Example\nversion={hash_version}\n{identity}",
                            encoding="utf-8")
        mods, _ = load_registry(self.root)
        return {mod.nexus_id: mod for mod in mods}

    # Scenario: .hash 與收件版本相同，但 README 版本及檔案 ID 不同，收件無 SHA-256。
    # Purpose: 依 registry 的 .hash 優先順序跳過手動更新過的版本。
    def test_UnitT10_hash_version_skips_update(self):
        # Given
        mods = self.registry("1", hash_version="2")
        self.github.comments.return_value = [comment(marker())]
        # When
        matrix, notes = discover(self.root, self.github, mods)
        # Then
        self.assertEqual(matrix, [])
        self.assertIn("repo 紀錄已是版本 2", notes[0])

    # Scenario: 只有 README 提供基準，且收件版本相同。
    # Purpose: README 基準也能阻止重複更新。
    def test_UnitT20_readme_version_skips_update(self):
        # Given
        mods = self.registry("Version 2")
        self.github.comments.return_value = [comment(marker())]
        # When
        matrix, _ = discover(self.root, self.github, mods)
        # Then
        self.assertEqual(matrix, [])

    # Scenario: README 與收件相同，但 .hash 基準版本不同。
    # Purpose: 使用 .hash 版本並繼續排入更新。
    def test_UnitT30_different_version_queues_update(self):
        # Given
        mods = self.registry("2", hash_version="1")
        self.github.comments.return_value = [comment(marker())]
        # When
        matrix, _ = discover(self.root, self.github, mods)
        # Then
        self.assertEqual([item["action"] for item in matrix], ["update"])

    # Scenario: 收件版本為空白或未知，且 repo 也缺少有效版本。
    # Purpose: 即使雙方使用相同的未知值，也照常排入更新。
    def test_UnitT40_missing_or_unknown_version_queues_update(self):
        for version in ("  ", "未知", "UnKnOwN"):
            with self.subTest(version=version):
                # Given
                mods = self.registry(version)
                self.github.comments.return_value = [comment(marker(version=version))]
                # When
                matrix, _ = discover(self.root, self.github, mods)
                # Then
                self.assertEqual([item["action"] for item in matrix], ["update"])

    # Scenario: 收件與基準有 Version、v 前綴或大小寫差異。
    # Purpose: 使用與 P1 相同的版本正規化。
    def test_UnitT50_normalized_version_skips_update(self):
        for before, after in (("v26.06.24", "26.06.24"), ("vErSiOn V2.0-BETA", "2.0-beta")):
            with self.subTest(before=before, after=after):
                # Given
                mods = self.registry("1", hash_version=before)
                self.github.comments.return_value = [comment(marker(version=after))]
                # When
                matrix, _ = discover(self.root, self.github, mods)
                # Then
                self.assertEqual(matrix, [])

    # Scenario: 版本已收錄，且已有同檔案 PR。
    # Purpose: 自動模式仍保留既有 PR 的合併檢查。
    def test_UnitT60_recorded_version_preserves_merge_check(self):
        # Given
        mods = self.registry("2")
        self.github.comments.return_value = [comment(marker())]
        # When
        matrix, _ = discover(self.root, self.github, mods, mode="auto", current=lambda *_: True)
        # Then
        self.assertEqual([item["action"] for item in matrix], ["merge-check"])

    # Scenario: 已安裝作者 hotfix，收到沿用版本字串的新 hotfix、相同壓縮檔或已有 PR 的收件。
    # Purpose: 驗證 discover 與 process 都依 .hash 或 PR 標記的 SHA-256 去重。
    def test_UnitT70_same_version_hotfix_is_deduplicated_by_sha256(self):
        # Given
        installed_sha256, new_sha256 = "a" * 64, "b" * 64
        mods = self.registry("2", hash_version="2", hotfix_sha256=installed_sha256)
        for sha256, pr_sha256, should_update in ((new_sha256, installed_sha256, True),
                                                 (installed_sha256, None, False),
                                                 (new_sha256, new_sha256, False)):
            self.github.comments.return_value = [comment(marker(
                None, "UNKNOWN", source="hotfix", filename="Example.zip", sha256=sha256,
                source_url="https://example.org/release"))]
            pulls = []
            if pr_sha256:
                pulls.append({"body": f"<!-- mod-update-orchestrate:pr nexus_id=123 file_id=sha256-{pr_sha256} -->"})
            self.github.pulls.return_value = pulls
            with self.subTest(entrypoint="discover", sha256=sha256, pr_sha256=pr_sha256):
                # When
                matrix, _ = discover(self.root, self.github, mods, current=lambda *args: current_pr(pulls, *args))
                # Then
                self.assertEqual([(item["route"], item["action"], item["sha256"]) for item in matrix],
                                 [("hotfix", "update", sha256)] if should_update else [])
            with self.subTest(entrypoint="process", sha256=sha256, pr_sha256=pr_sha256):
                # When
                reached_download = self.process_reaches_download(f"sha256-{sha256}", route="hotfix")
                # Then
                self.assertEqual(reached_download, should_update)

    # Scenario: Nexus 正式版收件與目前安裝版本相同，基準分別是 Nexus 正式版與作者 hotfix。
    # Purpose: 保留正式版版本去重，以及從 hotfix 回歸同版本正式版的路徑。
    def test_UnitT80_same_version_nexus_receipt_updates_only_from_hotfix(self):
        for hotfix_sha256 in (None, "a" * 64):
            with self.subTest(installed_hotfix=bool(hotfix_sha256)):
                # Given
                mods = self.registry("2", hash_version="2", hotfix_sha256=hotfix_sha256)
                self.github.comments.return_value = [comment(marker(sha256="b" * 64))]
                # When
                matrix, _ = discover(self.root, self.github, mods)
                reached_download = self.process_reaches_download(9001, route="update")
                # Then
                self.assertEqual([(item["route"], item["action"]) for item in matrix],
                                 [("update", "update")] if hotfix_sha256 else [])
                self.assertEqual(reached_download, bool(hotfix_sha256))

    def process_reaches_download(self, file_id, *, route):
        git = Mock(side_effect=["", "a" * 40])
        with patch("scripts.mod_update_orchestrate.process.download",
                   side_effect=NeedsHuman("archive", "測試在下載時停止")) as fetch_archive:
            process(self.root, git, self.github, Mock(), "processed", 7, 123, file_id,
                    self.root, self.root, self.root, route=route, dry_run=True, emit=Mock())
        return fetch_archive.called


class ArchiveTests(unittest.TestCase):
    # Scenario: 固定分支已開啟相同主檔的 PR，操作人員要求重建。
    # Purpose: 只在重建時執行候選流程，使用既有 head 的 lease 更新同一張 PR。
    def test_UnitT05_regenerate_updates_existing_pr_with_lease(self):
        # Given
        base, previous_head, head = ("a" * 40, "b" * 40, "c" * 40)
        branch_ref = "refs/heads/auto/mod-update/123"
        body = "<!-- mod-update-orchestrate:pr nexus_id=123 file_id=9001 -->"
        previous = {"number": 8, "head": {"sha": previous_head, "ref": "auto/mod-update/123"},
                    "state": "open", "base": {"ref": "main"},
                    "body": body.replace(" -->", f" verified_head={previous_head} -->")}
        github = Mock()
        github.issue.return_value = issue()
        github.comments.return_value = [comment(marker())]
        github.pulls.side_effect = lambda branch: [previous] if branch == previous["head"]["ref"] else []
        github.write_pr.return_value = {**previous, "head": {**previous["head"], "sha": head}, "draft": False,
                                        "body": body.replace(" -->", f" verified_head={head} route=update -->")}
        github.pull_review_state.return_value = (previous["body"], frozenset())

        expected_readme = b"Expected README\n"

        def git_response(*args, raw=False):
            if args[:2] == ("rev-parse", "FETCH_HEAD"):
                return base
            if args[:2] == ("rev-parse", "HEAD"):
                return head
            if args[0] == "ls-remote":
                return f"{previous_head}\t{branch_ref}"
            if args[:2] == ("diff", "--cached"):
                return "README.md\0"
            if args == ("cat-file", "blob", ":README.md"):
                return expected_readme
            return ""

        git = Mock(side_effect=git_response)
        mod = SimpleNamespace(directory="Example", name="Example", hash_file=None, baseline_version="1")
        with tempfile.TemporaryDirectory() as tmp, patch(
                "scripts.mod_update_orchestrate.process.registry_mod", return_value=mod), patch(
                "scripts.mod_update_orchestrate.process.download"), patch(
                "scripts.mod_update_orchestrate.process.locate_mod"), patch(
                "scripts.mod_update_orchestrate.process.read_tree"), patch(
                "scripts.mod_update_orchestrate.process.candidate",
                return_value=("Title", body, [], expected_readme)) as rebuild:
            root = Path(tmp)
            args = (root, git, github, Mock(), "processed", 7, 123, 9001, root, root, root)
            # When
            process(*args, emit=Mock())
            # Then
            rebuild.assert_not_called()
            github.write_pr.assert_not_called()
            # When
            process(*args, regenerate=True, emit=Mock())
        # Then
        rebuild.assert_called_once()
        git.assert_any_call("push", f"--force-with-lease={branch_ref}:{previous_head}", "origin", f"HEAD:{branch_ref}")
        self.assertIs(github.write_pr.call_args.args[0], previous)
        self.assertIn(f"verified_head={head}", github.write_pr.call_args.args[3])

    # Scenario: 檔案 MD5 不符，或 MD5 正確但 ZIP 包含路徑穿越。
    # Purpose: 流程停止並隔離不安全檔案。
    def test_UnitT10_checksum_and_zip_safety(self):
        stream = io.BytesIO()
        with zipfile.ZipFile(stream, "w") as archive:
            archive.writestr("../outside.lua", "bad")
        data = stream.getvalue()
        drive = Mock()
        drive.download.side_effect = lambda file_id, dest, limit: dest.write_bytes(data)
        for md5, expected in [("0" * 32, "MD5"), (hashlib.md5(data).hexdigest(), "UnsafeArchive")]:
            with self.subTest(expected=expected), tempfile.TemporaryDirectory() as tmp:
                with self.assertRaisesRegex(NeedsHuman, expected):
                    download(drive, Received(123, 9001, "drive", md5, "MAIN", "2"), Path(tmp))
                self.assertFalse((Path(tmp) / "outside.lua").exists())

    # Scenario: 已處理目錄有不同版本，正確 bytes 位於 hotfix／。
    # Purpose: SHA-256 確認基準，找不到即 fallback。
    def test_UnitT20_base_matches_bytes_including_hotfix(self):
        drive = Mock()
        drive.list_children.side_effect = {
            "processed": [{"id": "mod", "name": "123", "mimeType": FOLDER_MIME}],
            "mod": [{"id": "wrong", "name": "old.zip"},
                    {"id": "hotfix", "name": "hotfix", "mimeType": FOLDER_MIME}],
            "hotfix": [{"id": "right", "name": "same.rar"}],
        }.__getitem__
        drive.download.side_effect = lambda file_id, dest, limit: dest.write_bytes(file_id.encode())
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            sha = hashlib.sha256(b"right").hexdigest()
            path = find_base(drive, "processed", 123, sha, root)
            self.assertEqual(path.read_bytes(), b"right")
            path.unlink()
            self.assertIsNone(find_base(drive, "processed", 123, "0" * 64, root))

    # Scenario: Registry 同 ID 出現兩筆 .hash 資料。
    # Purpose: 不使用 registry 先讀到的目錄冒然更新。
    def test_UnitT30_duplicate_registry_requires_human(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "README.md").touch()
            (root / ".hash").mkdir()
            (root / "Warhammer 40,000 DARKTIDE" / "mods" / "Example").mkdir(parents=True)
            for name in ("one.hash", "two.hash"):
                (root / ".hash" / name).write_text("nexus_id=123\nrepo_directory=Example\n", encoding="utf-8")
            with self.assertRaisesRegex(NeedsHuman, "重複"):
                registry_mod(root, 123)


class HumanAndPrTests(unittest.TestCase):
    # Scenario: 轉接層回傳 0，但仍有 AI 待核准和工作集 BLOCKED。
    # Purpose: 列出逐項 key、英文及原因，不將回傳碼當成核准。
    def test_UnitT10_blocked_list_uses_source_and_reason(self):
        units = [{"key": "new_key", "unitId": "a", "action": "AI_REQUIRED",
                  "reviewStatus": "pending", "new": {"sourceExpression": {"raw": '"Activate"'}}},
                 {"key": "old_key", "unitId": "b", "action": "BLOCKED", "blockedReason": "duplicate"}]
        result = blocked_units({"units": units}, {"blocked": [{"unitId": "a", "reason": "unknown_term"}]})
        self.assertIn("new_key", result[0])
        self.assertIn("Activate", result[0])
        self.assertIn("unknown_term", result[0])
        self.assertIn("duplicate", result[1])

    # Scenario: 同一標記已存在，接著同一組待辦解決。
    # Purpose: 編輯既有留言，且另一則待辦仍保留 needs-human。
    def test_UnitT20_update_then_resolve_one_comment(self):
        writes = []
        stored = comment("<!-- mod-update-orchestrate:human-localization -->\n\n舊原因", id=44)
        other = comment("<!-- mod-update-orchestrate:human-merge -->\n\n其他原因", id=45)

        def transport(method, url, headers, data):
            if method == "GET":
                return 200, {}, json.dumps([stored, other] if "comments" in url else issue()).encode()
            writes.append((method, url.rsplit("/", 1)[-1], json.loads(data) if data else {}))
            return 200, {}, b"{}"

        with patch.dict(os.environ, {"GITHUB_TOKEN": "fake", "GITHUB_REPOSITORY": "owner/mods"}):
            github = GitHub(transport)
        github.note(7, "human-localization", "新的原因")
        github.resolve(7, {"localization"})
        self.assertEqual([write[:2] for write in writes], [("PATCH", "44"), ("PATCH", "44")])
        self.assertTrue(writes[-1][2]["body"].endswith("已解決"))

    # Scenario: A successful later publication finds a prior technical localization note.
    # Purpose: Mark the note resolved without making any needs-human label decision.
    def test_UnitT25_resolve_technical_note_does_not_change_labels(self):
        writes = []
        stored = comment("<!-- mod-update-orchestrate:technical-localization -->\n\n舊原因", id=46)

        def transport(method, url, headers, data):
            if method == "GET":
                return 200, {}, json.dumps([stored] if "comments" in url else issue()).encode()
            writes.append((method, url, json.loads(data) if data else {}))
            return 200, {}, b"{}"

        with patch.dict(os.environ, {"GITHUB_TOKEN": "fake", "GITHUB_REPOSITORY": "owner/mods"}):
            github = GitHub(transport)
        github.resolve(7, set(), {"technical-localization"})
        self.assertEqual(len(writes), 1)
        self.assertIn("issues/comments/46", writes[0][1])
        self.assertTrue(writes[0][2]["body"].endswith("已解決"))
        self.assertFalse(any("labels" in url for _, url, _ in writes))

    # Scenario: A successful publication result is followed by a technical block.
    # Purpose: Resolve the stale update result while leaving the newly written technical note current.
    def test_UnitT26_technical_result_replaces_update_pr_note(self):
        comments = [comment("<!-- mod-update-orchestrate:update-pr -->\n\n結果：已建 PR #7", id=47)]
        writes = []

        def transport(method, url, headers, data):
            payload = json.loads(data) if data else {}
            if method == "GET":
                return 200, {}, json.dumps(comments if "comments" in url else issue()).encode()
            writes.append((method, url, payload))
            if method == "POST" and url.endswith("/comments"):
                comments.append(comment(payload["body"], id=48))
            return 200, {}, b"{}"

        with patch.dict(os.environ, {"GITHUB_TOKEN": "fake", "GITHUB_REPOSITORY": "owner/mods"}):
            github = GitHub(transport)
        github.note(7, "technical-localization", "新技術原因")
        github.resolve(7, {"localization", "localization-decision"}, {"update-pr"})
        update = next(payload["body"] for method, url, payload in writes
                      if method == "PATCH" and url.endswith("comments/47"))
        technical = next(payload["body"] for method, url, payload in writes
                         if method == "POST" and url.endswith("comments"))
        self.assertTrue(update.endswith("已解決"))
        self.assertNotIn("已解決", technical)
        self.assertFalse(any("labels" in url for _, url, _ in writes))

    # Scenario: A technical run replaces an earlier human-localization result, with or without another human task.
    # Purpose: Resolve stale localization notes and remove needs-human only when no other task remains.
    def test_UnitT27_technical_run_resolves_stale_localization_label_safely(self):
        for note_key in ("localization", "localization-decision"):
            for has_merge in (False, True):
                with self.subTest(note_key=note_key, has_merge=has_merge):
                    self._assert_technical_resolution(note_key, has_merge)

    def _assert_technical_resolution(self, note_key, has_merge):
        writes = []
        comments = [comment(f"<!-- mod-update-orchestrate:human-{note_key} -->\n\n舊原因", id=47)]
        if has_merge:
            comments.append(comment("<!-- mod-update-orchestrate:human-merge -->\n\n仍待處理", id=48))

        def transport(method, url, headers, data):
            if method == "GET":
                payload = comments if "comments" in url else issue(labels=[{"name": "needs-human"}])
                return 200, {}, json.dumps(payload).encode()
            writes.append((method, url, json.loads(data) if data else {}))
            return 200, {}, b"{}"

        with patch.dict(os.environ, {"GITHUB_TOKEN": "fake", "GITHUB_REPOSITORY": "owner/mods"}):
            github = GitHub(transport)
        github.resolve(7, {"localization", "localization-decision"})
        self.assertTrue(any(method == "PATCH" and "comments/47" in url
                            and payload["body"].endswith("已解決")
                            for method, url, payload in writes))
        removed = any(method == "DELETE" and "labels/needs-human" in url
                      for method, url, _ in writes)
        self.assertEqual(removed, not has_merge)

    # Scenario: A prior technical result becomes a human decision on the next run.
    # Purpose: Resolve technical and legacy human notes while retaining needs-human for the new decision.
    def test_UnitT28_human_transition_leaves_only_decision_outstanding(self):
        comments = [
            comment("<!-- mod-update-orchestrate:technical-localization -->\n\n技術原因", id=49),
            comment("<!-- mod-update-orchestrate:human-localization -->\n\n舊人工原因", id=50),
            comment("<!-- mod-update-orchestrate:update-pr -->\n\n結果：已建 PR #7", id=52),
        ]
        writes = []

        def transport(method, url, headers, data):
            payload = json.loads(data) if data else {}
            if method == "GET":
                result = comments if "comments" in url else issue(labels=[{"name": "needs-human"}])
                return 200, {}, json.dumps(result).encode()
            writes.append((method, url, payload))
            if method == "POST" and url.endswith("/comments"):
                comments.append(comment(payload["body"], id=51))
            return 200, {}, b"[]" if url.endswith("/labels") else b"{}"

        with patch.dict(os.environ, {"GITHUB_TOKEN": "fake", "GITHUB_REPOSITORY": "owner/mods"}):
            github = GitHub(transport)
        github.needs_human(7, "localization-decision", "新決定")
        github.resolve(7, {"localization"}, {"technical-localization", "update-pr"})
        patched = [payload["body"] for method, url, payload in writes if method == "PATCH"]
        self.assertEqual(sum(body.endswith("已解決") for body in patched), 3)
        self.assertFalse(any(method == "DELETE" and "labels/needs-human" in url
                             for method, url, _ in writes))

    # Scenario: A maximal rendered blocker comment is wrapped in the longest note marker.
    # Purpose: Keep the final GitHub API body within the 60,000-character comment limit.
    def test_UnitT29_note_marker_and_content_fit_github_limit(self):
        sent = []

        def transport(method, url, headers, data):
            if method == "GET":
                return 200, {}, b"[]"
            sent.append(json.loads(data))
            return 200, {}, b"{}"

        huge = "x" * 70_000
        block = classify_workset_result({
            "blockingContract": "localization-blockers-v1", "outcome": "needs-human-decision",
            "reason": huge, "blockers": [],
            "humanDecisions": [{"required": True, "decision": huge}],
        })
        with patch.dict(os.environ, {"GITHUB_TOKEN": "fake", "GITHUB_REPOSITORY": "owner/mods"}):
            github = GitHub(transport)
        github.note(7, "human-localization-decision", issue_markdown(block))
        self.assertLessEqual(len(sent[0]["body"]), 60_000)

    # Scenario: 既有同 MOD PR 更新時遠端 head 可核對，自動合併具備條件。
    # Purpose: 固定分支使用精確 lease，PR upsert 與 merge 綁定驗證過的 SHA。
    def test_UnitT30_publish_uses_lease_and_expected_sha(self):
        # Given
        expected, head = "a" * 40, "b" * 40
        body = "本文\n<!-- mod-update-orchestrate:pr nexus_id=123 file_id=9001 -->"
        path = "Warhammer 40,000 DARKTIDE/mods/Example"
        ref = "refs/heads/auto/mod-update/123"
        github = Mock()
        branch = ref.removeprefix("refs/heads/")
        previous = {"number": 7, "state": "open", "base": {"ref": "main"},
                    "head": {"sha": expected, "ref": branch},
                    "body": body.replace(" -->", f" verified_head={expected} -->")}
        github.write_pr.return_value = {**previous, "head": {"ref": branch, "sha": head}, "draft": False,
                                        "body": body.replace(" -->", f" verified_head={head} route=update -->")}
        github.discussions_resolved.return_value = True
        github.pull_review_state.return_value = (body, frozenset())
        github.main_readme.return_value = "# Active\n"
        git = Mock(side_effect=lambda *args: {"ls-remote": f"{expected}\t{ref}",
                         "rev-parse": head, "diff": "README.md\0"}.get(args[0], ""))
        # When
        self.assertEqual(publish(git, github, previous, 123, "標題", body, "auto", [],
                                 "c" * 40, (path, "README.md", ".hash/example.hash")), 7)
        # Then
        git.assert_any_call("push", f"--force-with-lease={ref}:{expected}", "origin", f"HEAD:{ref}")
        github.write_pr.assert_called_once_with(previous, "auto/mod-update/123", "標題",
                                                body.replace(" -->", f" verified_head={head} route=update -->"),
                                                False)
        github.merge_pr.assert_called_once_with(7, head)

    # Scenario: GitHub 拒絕 GITHUB_TOKEN 建立 PR。
    # Purpose: 顯示 Actions 權限原因，保留已推分支。
    def test_UnitT40_create_403_is_actionable(self):
        with patch.dict(os.environ, {"GITHUB_TOKEN": "fake", "GITHUB_REPOSITORY": "owner/mods"}):
            github = GitHub(lambda *args: (403, {}, b""))
        with self.assertRaisesRegex(GitHubError, "需開啟 Actions 建立 PR 權限"):
            github.write_pr(None, "auto/mod-update/123", "標題", "本文", False)

    # Scenario: 沒有 AI 的候選進 PR，並附上 fallback、版本及差異證據。
    # Purpose: 使用者可由 PR 檢視實際程式碼與本地化狀態。
    def test_UnitT50_pr_body_contains_required_evidence(self):
        workset = {"units": [{"action": "NONE"}],
                   "translationBinding": {"rulesSha256": "rules", "glossarySha256": "terms"}}
        body = pr_body(7, False, workset, {}, [], [("main.lua", "+1 / -0")], 123, 9001)
        for part in ("Closes #7", "無三方合併基準", "| NONE | 1 |", "0（未呼叫 API）",
                     "規則 SHA：rules", "詞彙表 SHA：terms", "main.lua ｜ +1 / -0"):
            self.assertIn(part, body)


class TermReviewIssueTests(unittest.TestCase):
    file_id = "12345"
    title = "[term-review] PlasmaBFG (Nexus 834)"
    marker = "<!-- term-review:nexus=834 -->"
    version_marker = "<!-- term-review:nexus=834:file=12345 -->"
    body = "- MOD：PlasmaBFG\n- Nexus ID：834\n- PR：https://github.com/owner/mods/pull/22\n\nShot Recovery"

    def setUp(self):
        self.transport = Mock()
        with patch.dict(os.environ, {"GITHUB_TOKEN": "fake", "GITHUB_REPOSITORY": "owner/mods"}):
            self.github = GitHub(self.transport)

    def writes(self):
        return [(method, url.split("/repos/owner/mods/")[-1], json.loads(data))
                for method, url, _, data in (event.args for event in self.transport.call_args_list)
                if method != "GET"]

    def test_UnitT10_creates_missing_label_and_issue(self):
        self.transport.side_effect = [(404, {}, b""), (201, {}, b"{}"), (200, {}, b"[]"),
                                      (200, {}, b"[]"), (201, {}, b'{"number": 31}')]
        self.assertEqual(self.github.term_review_issue(834, self.file_id, self.title, self.body), 31)
        label, issue = self.writes()
        self.assertEqual(label[:2], ("POST", "labels"))
        self.assertEqual(label[2]["name"], "term-review")
        self.assertEqual(issue, ("POST", "issues", {"title": self.title,
                                                    "body": f"{self.marker}\n{self.version_marker}\n\n{self.body}",
                                                    "labels": ["term-review"]}))

    def test_UnitT20_comments_on_open_issue_by_marker_or_title_without_editing_body(self):
        for title, body, labels in (
            ("重新命名", "前言\n" + self.marker, [{"name": "term-review"}]),
            (self.title, "舊內文", []),
        ):
            with self.subTest(title=title):
                existing = [{"number": 31, "title": title, "body": body, "labels": labels},
                            {"number": 32, "title": self.title, "pull_request": {}}]
                self.transport.reset_mock()
                self.transport.side_effect = [(200, {}, b"{}"), (200, {}, json.dumps(existing).encode()),
                                              (200, {}, b"[]"), (200, {}, b"[]"), (201, {}, b"{}"),
                                              (200, {}, b"[]")]
                self.assertEqual(self.github.term_review_issue(834, self.file_id, self.title, self.body), 31)
                expected = [("POST", "issues/31/comments",
                             {"body": f"{self.version_marker}\n\n- 版本識別：12345\n{self.body}"})]
                if not labels:
                    expected.append(("POST", "issues/31/labels", {"labels": ["term-review"]}))
                self.assertEqual(self.writes(), expected)

    def test_UnitT30_retries_server_and_network_errors_then_reuses_created_issue(self):
        label = (200, {}, b"{}")
        no_issues = (200, {}, b"[]")
        existing = {"number": 31, "title": self.title, "labels": [{"name": "term-review"}],
                    "body": f"{self.marker}\n{self.version_marker}\n\n{self.body}"}
        self.transport.side_effect = [
            label, no_issues, no_issues, (503, {}, b""),
            label, no_issues, no_issues, TimeoutError(),
            label, (200, {}, json.dumps([existing]).encode()),
        ]
        sleeper = Mock()
        self.assertEqual(self.github.term_review_issue(834, self.file_id, self.title, self.body, sleeper=sleeper), 31)
        self.assertEqual(sleeper.call_args_list, [call(1), call(2)])
        self.assertEqual([write[:2] for write in self.writes()], [("POST", "issues")] * 2)

    def test_UnitT40_permanent_error_is_not_retried(self):
        self.transport.side_effect = [(200, {}, b"{}"), (200, {}, b"[]"), (200, {}, b"[]"), (403, {}, b"")]
        sleeper = Mock()
        with self.assertRaisesRegex(GitHubError, "HTTP 403"):
            self.github.term_review_issue(834, self.file_id, self.title, self.body, sleeper=sleeper)
        sleeper.assert_not_called()
        self.assertEqual([write[:2] for write in self.writes()], [("POST", "issues")])

    def test_UnitT50_comments_on_existing_issue_from_numeric_repository_page(self):
        next_url = "https://api.github.com/repositories/42/issues?state=open&per_page=100&page=2"
        existing = {"number": 31, "title": self.title, "labels": [{"name": "term-review"}],
                    "body": f"{self.marker}\n<!-- term-review:nexus=834:file=12344 -->\n\n{self.body}"}
        self.transport.side_effect = [
            (200, {}, b"{}"), (200, {"Link": f'<{next_url}>; rel="next"'}, b"[]"),
            (200, {}, b'{"id": 42}'), (200, {}, json.dumps([existing]).encode()),
            (200, {}, b"[]"), (200, {}, b"[]"), (201, {}, b"{}"),
        ]
        self.assertEqual(self.github.term_review_issue(834, self.file_id, self.title, self.body), 31)
        self.assertEqual(self.transport.call_args_list[3].args[:2], ("GET", next_url))
        self.assertEqual(self.writes(), [("POST", "issues/31/comments",
                                          {"body": f"{self.version_marker}\n\n- 版本識別：12345\n{self.body}"})])

    def test_UnitT60_pagination_rejects_other_hosts_repositories_and_endpoints(self):
        for url, verify_repo in (
            ("https://unknown.invalid/repositories/42/issues?page=2", False),
            ("https://api.github.com/repositories/43/issues?page=2", True),
            ("https://api.github.com/repositories/42/pulls?page=2", False),
        ):
            with self.subTest(url=url):
                self.transport.reset_mock()
                self.transport.side_effect = [(200, {"Link": f'<{url}>; rel="next"'}, b"[]"),
                                              (200, {}, b'{"id": 42}')]
                with self.assertRaises(GitHubError):
                    self.github.pages("issues?state=open", "列出開啟的術語審查 Issue")
                self.assertEqual(self.transport.call_count, 2 if verify_repo else 1)
                self.assertTrue(all(event.args[1] != url for event in self.transport.call_args_list))

    def test_UnitT70_skips_comment_when_version_marker_is_on_later_page(self):
        next_url = "https://api.github.com/repositories/42/issues/31/comments?per_page=100&page=2"
        existing = {"number": 31, "title": self.title, "labels": [{"name": "term-review"}], "body": self.marker}
        old_comment = {"body": "<!-- term-review:nexus=834:file=12344 -->"}
        same_version = {"body": self.version_marker + "\n\n已記錄的詞表"}
        self.transport.side_effect = [
            (200, {}, b"{}"), (200, {}, json.dumps([existing]).encode()),
            (200, {"Link": f'<{next_url}>; rel="next"'}, json.dumps([old_comment]).encode()),
            (200, {}, b'{"id": 42}'), (200, {}, json.dumps([same_version]).encode()),
        ]

        self.assertEqual(self.github.term_review_issue(834, self.file_id, self.title, self.body), 31)
        self.assertEqual(self.transport.call_args.args[:2], ("GET", next_url))
        self.assertEqual(self.writes(), [])

    def test_UnitT80_retry_rechecks_comments_after_post_timeout(self):
        label = (200, {}, b"{}")
        existing = {"number": 31, "title": self.title, "labels": [{"name": "term-review"}], "body": self.marker}
        issues = (200, {}, json.dumps([existing]).encode())
        posted = {"body": self.version_marker + "\n\n" + self.body}
        self.transport.side_effect = [
            label, issues, (200, {}, b"[]"), (200, {}, b"[]"), TimeoutError(),
            label, issues, (200, {}, json.dumps([posted]).encode()),
        ]
        sleeper = Mock()

        self.assertEqual(self.github.term_review_issue(834, self.file_id, self.title, self.body, sleeper=sleeper), 31)
        sleeper.assert_called_once_with(1)
        self.assertEqual([write[:2] for write in self.writes()], [("POST", "issues/31/comments")])


class PublishHeadTests(unittest.TestCase):
    old_head = "a" * 40
    new_head = "b" * 40
    other_head = "c" * 40
    branch = "auto/mod-update/123"
    ref = f"refs/heads/{branch}"
    body = "<!-- mod-update-orchestrate:pr nexus_id=123 file_id=9001 -->"
    paths = ("Warhammer 40,000 DARKTIDE/mods/Example", "README.md", ".hash/example.hash")

    def setUp(self):
        self.previous = self.pull(self.old_head)
        self.remote_heads = iter((self.old_head, self.new_head))

        def git(command, *args):
            if command == "ls-remote":
                return f"{next(self.remote_heads)}\t{self.ref}"
            return {"rev-parse": self.new_head, "diff": "README.md\0"}.get(command, "")

        self.git = Mock(side_effect=git)
        self.github = Mock()
        self.github.write_pr.return_value = self.previous
        self.github.discussions_resolved.return_value = True
        self.github.pull_review_state.return_value = (self.body, frozenset())
        self.github.main_readme.return_value = "# Active\n"
        self.sleep = self.enterContext(patch("time.sleep"))

    def pull(self, sha, **fields):
        return {"number": 7, "head": {"sha": sha, "ref": self.branch},
                "body": self.body.replace(" -->", f" verified_head={sha} route=update -->"),
                "state": "open", "base": {"ref": "main"}, "draft": False, **fields}

    def publish(self):
        return publish(self.git, self.github, self.previous, 123, "標題", self.body, "auto", [],
                       "d" * 40, self.paths)

    def assert_verification_calls(self, delays, *, remote_checks=2):
        push = call("push", f"--force-with-lease={self.ref}:{self.old_head}", "origin", f"HEAD:{self.ref}")
        self.assertEqual([record for record in self.git.call_args_list if record.args[0] == "push"], [push])
        remote = call("ls-remote", "--heads", "origin", self.ref)
        self.assertEqual([record for record in self.git.call_args_list if record.args[0] == "ls-remote"],
                         [remote] * remote_checks)
        self.github.write_pr.assert_called_once_with(
            self.previous, self.branch, "標題",
            self.body.replace(" -->", f" verified_head={self.new_head} route=update -->"), False)
        self.assertEqual(self.github.pull.call_args_list, [call(7)] * len(delays))
        self.assertEqual(self.sleep.call_args_list, [call(delay) for delay in delays])

    def assert_no_finalize(self):
        for operation in ("set_draft", "ensure_blocked", "label", "discussions_resolved", "merge_pr", "note"):
            getattr(self.github, operation).assert_not_called()

    # Scenario: PATCH 已回傳推送後的新 SHA。
    # Purpose: 保留直接發布的路徑，只執行一次收尾。
    def test_UnitT10_matching_patch_skips_reads_and_waits(self):
        # Given
        pull = self.pull(self.new_head)
        self.github.write_pr.return_value = pull
        # When
        number = self.publish()
        # Then
        self.assertEqual(number, 7)
        self.assert_verification_calls([], remote_checks=1)
        self.github.set_draft.assert_called_once_with(pull, False)
        self.github.merge_pr.assert_called_once_with(7, self.new_head)

    # Scenario: PATCH 和第一次 GET 回傳舊 SHA，第二次 GET 回傳新 SHA 和不同的草稿、標籤狀態。
    # Purpose: 只推送及 PATCH 一次，並依新回應完成草稿、標籤與合併。
    def test_UnitT20_stale_patch_finalizes_with_refreshed_pull(self):
        # Given
        pull = self.pull(self.new_head, draft=True, labels=[{"name": "blocked"}])
        self.github.write_pr.return_value = self.pull(self.old_head, draft=True)
        self.github.pull.side_effect = [self.previous, pull]
        # When
        number = self.publish()
        # Then
        self.assertEqual(number, 7)
        self.assert_verification_calls([1, 2])
        self.github.set_draft.assert_called_once_with(pull, False)
        self.github.label.assert_called_once_with(7, "blocked", False)
        self.github.discussions_resolved.assert_called_once_with(pull)
        self.github.merge_pr.assert_called_once_with(7, self.new_head)
        self.github.note.assert_not_called()

    # Scenario: 三次 GET 都回傳既有 PR 的舊 SHA。
    # Purpose: 顯示 PR 編號、SHA 和重讀次數，並停止收尾。
    def test_UnitT30_stale_head_exhausts_three_reads(self):
        # Given
        self.github.pull.return_value = self.previous
        # When
        with self.assertRaises(PullHeadError) as raised:
            self.publish()
        # Then
        self.assertRegex(str(raised.exception), rf"PR #7.*預期 {self.new_head}.*實際 {self.old_head}.*重讀 3 次")
        self.assertNotIn("連線或回應失敗", str(raised.exception))
        self.assert_verification_calls([1, 2, 4])
        self.assert_no_finalize()

    # Scenario: 第一次 GET 暫時失敗，第二次 GET 已可讀到新 SHA。
    # Purpose: 傳輸失敗與指定的閘道或服務錯誤皆可重試。
    def test_UnitT40_transient_get_error_retries(self):
        for status in (None, 502, 503, 504):
            with self.subTest(status=status):
                # Given
                self.git.reset_mock()
                self.github.reset_mock()
                self.sleep.reset_mock()
                self.remote_heads = iter((self.old_head, self.new_head))
                pull = self.pull(self.new_head)
                self.github.pull.side_effect = [GitHubError("重讀更新 PR", status), pull]
                # When
                number = self.publish()
                # Then
                self.assertEqual(number, 7)
                self.assert_verification_calls([1, 2])
                self.github.set_draft.assert_called_once_with(pull, False)

    # Scenario: 第一次 GET 因權限被拒絕，或最後一次 GET 仍有暫時性錯誤。
    # Purpose: 保留原始 GitHubError，在不可重試或耗盡次數時停止。
    def test_UnitT50_get_errors_preserve_original_error(self):
        for status, delays in ((403, [1]), (503, [1, 2, 4])):
            with self.subTest(status=status):
                # Given
                self.git.reset_mock()
                self.github.reset_mock()
                self.sleep.reset_mock()
                self.remote_heads = iter((self.old_head, self.new_head))
                error = GitHubError("重讀更新 PR", status)
                self.github.pull.side_effect = [self.previous] * (len(delays) - 1) + [error]
                # When
                with self.assertRaises(GitHubError) as raised:
                    self.publish()
                # Then
                self.assertIs(raised.exception, error)
                self.assertIn(f"HTTP {status}", str(error))
                self.assert_verification_calls(delays)
                self.assert_no_finalize()

    # Scenario: PATCH 回傳其他 SHA、缺少有效 SHA，或確認時遠端分支已不同。
    # Purpose: 只對已確認遠端的舊 head 啟動重讀，並區分各類驗證錯誤。
    def test_UnitT60_unexpected_patch_or_remote_head_stops_before_get(self):
        for response, remote, checks, message in (
            (self.pull(self.other_head), self.new_head, 1,
             rf"PR #7.*預期 {self.new_head}.*實際 {self.other_head}.*重讀 0 次"),
            ({"number": 7, "head": {}}, self.new_head, 1, r"PR #7.*缺少有效.*head\.sha"),
            (self.pull("invalid"), self.new_head, 1, r"PR #7.*缺少有效.*head\.sha"),
            (self.previous, self.other_head, 2, rf"遠端分支.*預期 {self.new_head}.*實際 {self.other_head}"),
        ):
            with self.subTest(response=response, remote=remote):
                # Given
                self.git.reset_mock()
                self.github.reset_mock()
                self.remote_heads = iter((self.old_head, remote))
                self.github.write_pr.return_value = response
                # When
                with self.assertRaisesRegex(PullHeadError, message) as raised:
                    self.publish()
                # Then
                self.assertNotIn("連線或回應失敗", str(raised.exception))
                self.assert_verification_calls([], remote_checks=checks)
                self.assert_no_finalize()

    # Scenario: PATCH 回傳舊 SHA，但第一次 GET 回傳第三個 SHA 或缺少有效 SHA。
    # Purpose: 遇到無法驗證的新回應時立即停止。
    def test_UnitT70_unexpected_get_head_stops_immediately(self):
        for response, message in (
            (self.pull(self.other_head), rf"PR #7.*預期 {self.new_head}.*實際 {self.other_head}.*重讀 1 次"),
            ({"number": 7, "head": "invalid"}, r"PR #7.*缺少有效.*head\.sha"),
        ):
            with self.subTest(response=response):
                # Given
                self.git.reset_mock()
                self.github.reset_mock()
                self.sleep.reset_mock()
                self.remote_heads = iter((self.old_head, self.new_head))
                self.github.pull.return_value = response
                # When
                with self.assertRaisesRegex(PullHeadError, message):
                    self.publish()
                # Then
                self.assert_verification_calls([1])
                self.assert_no_finalize()

    # Scenario: A versioned branch appears after lookup, before the first publication.
    # Purpose: An occupied ref without an identified PR must never be leased for replacement.
    def test_UnitT80_create_rejects_occupied_branch(self):
        self.ref = "refs/heads/Update/Example-2"
        with self.assertRaisesRegex(ValueError, "缺少相符"):
            publish(self.git, self.github, None, 123, "標題", self.body, "auto", [],
                    "d" * 40, self.paths, branch="Update/Example-2")
        self.assertEqual(self.git.call_args_list, [call("ls-remote", "--heads", "origin", self.ref)])
        self.github.write_pr.assert_not_called()
        self.assert_no_finalize()


class MergeCheckTests(unittest.TestCase):
    head = "a" * 40
    ref = "refs/heads/auto/mod-update/123"
    legacy = "<!-- mod-update-orchestrate:pr nexus_id=123 file_id=9001 -->"
    review_marker = "<!-- term-review:nexus=123 -->"
    review_version = "<!-- term-review:nexus=123:file=9001 -->"

    def setUp(self):
        self.pull = {"number": 8, "node_id": "pr8", "state": "open", "draft": False, "labels": [],
                     "head": {"sha": self.head, "ref": self.ref.removeprefix("refs/heads/")},
                     "base": {"ref": "main"},
                     "html_url": "https://github.com/owner/mods/pull/8",
                     "body": self.legacy.replace(" -->", f" verified_head={self.head} route=update -->")}
        self.resolved = True
        self.remote = self.head
        self.notes = []
        self.writes = []
        self.review_status = 201
        self.open_reviews = []
        self.closed_reviews = []
        self.review_comments = []
        self.requests = []

    def transport(self, method, url, headers, data):
        path = url.split("/repos/owner/mods/")[-1]
        self.requests.append((method, path))
        if path == "issues/7":
            response = issue()
        elif path.startswith("pulls?"):
            response = [{"number": 8}] if "head=" in path else [self.pull]
        elif path == "pulls/8":
            self.assertEqual(method, "GET")
            response = self.pull
        elif path == "contents/README.md?ref=main":
            self.assertEqual(method, "GET")
            response = {"type": "file", "encoding": "base64",
                        "content": base64.b64encode(b"# Active\n").decode("ascii")}
        elif url.endswith("/graphql"):
            self.assertIn("reviewThreads", json.loads(data)["query"])
            response = {"data": {"node": {"reviewThreads": {
                "nodes": [{"isResolved": self.resolved}], "pageInfo": {"hasNextPage": False}}}}}
        elif path == "issues/8/comments?per_page=100":
            response = self.notes
        elif path == "issues/8/comments" and method == "POST":
            payload = json.loads(data)
            self.writes.append((method, path, payload))
            self.notes.append(comment(payload["body"], id=44))
            response = {}
        elif path == "labels/term-review":
            response = {}
        elif path == "issues?state=open&per_page=100":
            response = self.open_reviews
        elif path == "issues?state=closed&labels=term-review&per_page=100":
            response = self.closed_reviews
        elif path == "issues/31/comments?per_page=100":
            response = self.review_comments
        elif path == "issues" and method == "POST":
            self.writes.append((method, path, json.loads(data)))
            return self.review_status, {}, b'{"number": 31}'
        elif path == "pulls/8/merge" and method == "PUT":
            self.assertEqual(self.requests[-3:], [
                ("GET", "pulls/8"), ("GET", "contents/README.md?ref=main"), ("PUT", "pulls/8/merge"),
            ])
            self.writes.append((method, path, json.loads(data)))
            response = {"merged": True}
        else:
            self.fail(f"非預期 API 呼叫 {method} {path}")
        return 200, {}, json.dumps(response).encode()

    def run_check(self, *flags, exit_code=0):
        expected = ("ls-remote", "--heads", "origin", self.ref)

        def git(root, *args):
            self.assertEqual(args, expected)
            return f"{self.remote}\t{self.ref}"

        with patch.dict(os.environ, {"GITHUB_TOKEN": "fake", "GITHUB_REPOSITORY": "owner/mods"},
                        clear=True), patch("scripts.mod_update_orchestrate.main.run_git", side_effect=git), patch(
                        "scripts.mod_update_orchestrate.main.emit") as emit:
            self.assertEqual(main(["process", "--merge-check", "--nexus-id", "123", "--file-id", "9001",
                                   "--issue", "7", "--review-mode", "auto", *flags],
                                  github_transport=self.transport), exit_code)
            return "\n".join(call.args[0] for call in emit.call_args_list)

    # Scenario: 同版本 PR 的標記、分支、狀態與討論均符合資格。
    # Purpose: 合併 API 綁定 verified_head，且沒有 Git 或 PR 內容寫入。
    def test_UnitT10_merge_only_with_verified_head(self):
        # Given 目前 PR 與遠端分支指向驗證過的提交。
        # When
        summary = self.run_check()
        # Then
        self.assertEqual(self.writes, [("PUT", "pulls/8/merge", {"sha": self.head, "merge_method": "merge"})])
        self.assertIn("已合併", summary)

    # Scenario: PR head 或遠端固定分支在驗證後移動。
    # Purpose: 阻止任何與 verified_head 不一致的提交進入 main。
    def test_UnitT20_skip_changed_pr_or_remote_head(self):
        # Given
        self.pull["head"]["sha"] = "b" * 40
        # When / Then
        self.assertIn("verified_head", self.run_check())
        self.pull["head"]["sha"] = self.head
        self.remote = "c" * 40
        self.assertIn("verified_head", self.run_check())
        self.assertEqual(self.writes, [])

    # Scenario: 未解決討論先重跑兩次，再於討論解決後重跑。
    # Purpose: 沿用留言去重，並在討論解決後恢復自動合併。
    def test_UnitT30_note_once_then_merge_after_resolution(self):
        # Given
        self.resolved = False
        # When / Then
        self.assertIn("未解決", self.run_check())
        self.assertIn("未解決", self.run_check())
        self.assertEqual([(method, path) for method, path, _ in self.writes], [("POST", "issues/8/comments")])
        self.resolved = True
        self.assertIn("已合併", self.run_check())
        self.assertEqual(self.writes[-1], ("PUT", "pulls/8/merge", {"sha": self.head, "merge_method": "merge"}))

    # Scenario: 舊標記、錯誤目標、新模組路由或 PR 狀態阻擋合併資格。
    # Purpose: 每個阻擋條件在 summary 可追查，且沒有遠端寫入。
    def test_UnitT40_skip_ineligible_pulls(self):
        original = self.pull["body"]
        for fields, reason in [({"body": self.legacy}, "verified_head"),
                               ({"body": original.replace("9001", "9002")}, "標記"),
                               ({"body": original.replace("route=update", "route=new")}, "route=new"),
                               ({"state": "closed"}, "關閉"), ({"draft": True}, "草稿"),
                               ({"labels": [{"name": "blocked"}]}, "blocked")]:
            # Given
            with self.subTest(fields=fields), patch.dict(self.pull, fields):
                # When / Then
                self.assertIn(reason, self.run_check())
        self.assertEqual(self.writes, [])

    # Scenario: 符合資格的 PR 以 dry-run 重跑。
    # Purpose: 試跑回報合併資格且保留零遠端寫入。
    def test_UnitT50_dry_run_does_not_write(self):
        # Given 目前 PR 符合所有合併條件。
        # When
        summary = self.run_check("--dry-run")
        # Then
        self.assertIn("符合自動合併資格", summary)
        self.assertEqual(self.writes, [])

    def add_term_review(self):
        section = term_review_section([{"key": "start", "source": "A | B", "terms": ["B"],
                                        "translation": "甲 | 乙"}])
        self.pull["body"] = "\n".join(["摘要", *section, "", self.pull["body"]])

    # Scenario: 舊版 PR 只有可見術語表，尚未建立 Issue。
    # Purpose: 排程須先用原始術語表建立 Issue，再執行合併。
    def test_UnitT60_backfills_legacy_term_review_before_merge(self):
        self.add_term_review()
        summary = self.run_check()
        self.assertEqual([(method, path) for method, path, _ in self.writes],
                         [("POST", "issues"), ("PUT", "pulls/8/merge")])
        review = self.writes[0][2]
        self.assertEqual(review["labels"], ["term-review"])
        self.assertTrue(review["body"].startswith(f"{self.review_marker}\n{self.review_version}\n"))
        self.assertIn("| start | A &#124; B | B | 甲 &#124; 乙 |", review["body"])
        self.assertIn(self.pull["html_url"], review["body"])
        self.assertIn("已合併", summary)

    # Scenario: 已符合合併條件的 PR 補同步時遇到 Issue 寫入錯誤。
    # Purpose: CLI 回傳非零，並保留原 PR。
    def test_UnitT70_failed_term_review_leaves_pr_untouched(self):
        self.add_term_review()
        self.review_status = 403
        summary = self.run_check(exit_code=1)
        self.assertEqual([(method, path) for method, path, _ in self.writes], [("POST", "issues")])
        self.assertIn("術語審查 Issue 寫入失敗", summary)
        self.assertIn("HTTP 403", summary)

    # Scenario: 同版本 marker 已出現在開啟或關閉 Issue 的內文或留言。
    # Purpose: 保留人工審查結果，避免重複建立 Issue 或留言。
    def test_UnitT80_existing_version_in_issue_or_comment_is_not_written_again(self):
        self.add_term_review()
        review = {"number": 31, "labels": [{"name": "term-review"}], "body": self.review_marker}
        for is_closed in (False, True):
            for version_in_issue in (False, True):
                with self.subTest(is_closed=is_closed, version_in_issue=version_in_issue):
                    self.writes.clear()
                    review["body"] = self.review_marker
                    self.review_comments = []
                    if version_in_issue:
                        review["body"] += "\n" + self.review_version
                    else:
                        self.review_comments = [comment(self.review_version + "\n\n已記錄的詞表")]
                    self.open_reviews = [] if is_closed else [review]
                    self.closed_reviews = [review] if is_closed else []
                    self.assertIn("已合併", self.run_check())
                    self.assertEqual([(method, path) for method, path, _ in self.writes],
                                     [("PUT", "pulls/8/merge")])


class RecordsTests(unittest.TestCase):
    # Scenario: 更新一個有特殊來源欄的 README 條目及既有 hash。
    # Purpose: 只改指定四欄與來源 tuple，保留其他內容。
    def test_UnitT10_preserves_unrelated_readme_and_hash(self):
        with tempfile.TemporaryDirectory() as tmp:
            readme = Path(tmp) / "README.md"
            original = ("### [Example](https://www.nexusmods.com/warhammer40kdarktide/mods/123)\n"
                        "    功能摘要\n- MOD 網站最後更新日期：舊\n- MOD 版本：Version 1\n"
                        "- MOD 檔案名稱：old\n- 手動維護最後下載日期：2020-01-01\n- 來源類型：原文\n"
                        "### [Other](https://www.nexusmods.com/warhammer40kdarktide/mods/13)\n"
                        "- MOD 版本：Version 55\n")
            readme.write_bytes(original.replace("\n", "\r\n").encode("utf-8"))
            digest_record = Path(tmp) / "file.hash"
            digest_record.write_text("version=1\ncustom=keep\n", encoding="utf-8")
            values = dict(nexus_last_updated="2026-01-01T00:00:00Z", version="2",
                          filename="example.zip", downloaded="2026-01-02", main_file_id="9001")
            update_hash(digest_record, values, "Example")
            update_readme(readme, 123, values)
            result = readme.read_bytes().decode("utf-8")
            self.assertIn("- MOD 版本：Version 2\r\n", result)
            self.assertIn("- MOD 版本：Version 55\r\n", result)
            self.assertIn("- 來源類型：原文\r\n", result)
            self.assertIn("    功能摘要\r\n", result)
            self.assertIn("custom=keep", digest_record.read_text(encoding="utf-8"))
            self.assertIn("main_file_id=9001", digest_record.read_text(encoding="utf-8"))
