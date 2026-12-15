import json
import hashlib
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

from scripts.test_env import resolve_luajit

from scripts.mod_update_orchestrate.loc_layout import (
    decode_lua_string, preserve_layout, unwrap_literal_outer_double_quotes,
)
from scripts.mod_update_orchestrate import localization
from scripts.mod_update_orchestrate.localization import (
    Localization, LocalizationError, read_json, verified_localized_source_lint_keys,
)
from scripts.mod_update_orchestrate.report import prepare_term_reviews


UPSTREAM = '''return {
    combat_duration = {
        en = "Stim Delay (seconds)",
        ["zh-cn"] = "兴奋剂延迟（秒）",
        ["zh-tw"] = "興奮劑延遲（秒）",
    },
}
'''
BEFORE = UPSTREAM.replace("Stim Delay", "Combat Duration").replace("興奮劑延遲", "戰鬥持續時間")
TRANSLATION = '"興奮劑延遲（秒）"'
WRAPPED = r'"\"興奮劑延遲（秒）\""'


# SYP-738: every passing Skill result reports document-proof-v2 coverage.
PASSED_V2 = {"result": "passed", "coverageAssurance": "document-proof-v2"}


class LocalizedSourceWorksetTests(unittest.TestCase):
    @staticmethod
    def unit(container_path, key, *, change_type="localized_source", action="NONE"):
        return {
            "unitId": f"{container_path}:{key}", "containerPath": container_path, "key": key,
            "changeType": change_type, "action": action,
        }

    @staticmethod
    def receipt(loc, **overrides):
        return {
            "result": "passed", "coverageAssurance": "document-proof-v2",
            "worksetPath": str(loc.workset.resolve()), **overrides,
        }

    def test_UnitT15_only_receipt_verified_localized_source_none_units_are_mapped(self):
        workset = {"units": [
            self.unit("$", "loading_overlay_hotkey"),
            self.unit("global", "loc_loading_mission"),
            self.unit("$.section", "loc_loading_difficulty"),
            self.unit("global.section", "loc_loading_circumstances"),
            self.unit("$", "not_localized", change_type="missing_zh_tw"),
            self.unit("$", "wrong_action", action="AI_REQUIRED"),
        ]}
        expected = {
            'return["loading_overlay_hotkey"]',
            'return[global]["loc_loading_mission"]',
            'return["section"]["loc_loading_difficulty"]',
            'return[global]["section"]["loc_loading_circumstances"]',
        }
        receipt = {**PASSED_V2}
        self.assertEqual(verified_localized_source_lint_keys(workset, receipt), expected)

    def test_UnitT22_conflicting_duplicate_unit_disables_lint_exemption(self):
        workset = {"units": [
            self.unit("$", "duplicate"),
            self.unit("$", "duplicate", action="AI_REQUIRED"),
        ]}
        receipt = {**PASSED_V2}
        self.assertEqual(verified_localized_source_lint_keys(workset, receipt), frozenset())

    def test_UnitT16_missing_or_unverified_workset_has_no_lint_exceptions(self):
        workset = {"units": [self.unit("$", "eligible")]}
        receipt = {**PASSED_V2}
        self.assertEqual(verified_localized_source_lint_keys(None, receipt), frozenset())
        self.assertEqual(verified_localized_source_lint_keys(workset, None), frozenset())
        self.assertEqual(verified_localized_source_lint_keys(workset, {"result": "failed"}), frozenset())
        for assurance in ("legacy-no-document-proof", None):
            invalid_receipt = {"result": "passed"}
            if assurance is not None:
                invalid_receipt["coverageAssurance"] = assurance
            with self.subTest(assurance=assurance):
                self.assertEqual(verified_localized_source_lint_keys(workset, invalid_receipt), frozenset())

    def test_UnitT17_unmappable_key_path_fails_closed(self):
        workset = {"units": [
            self.unit("$[dynamic]", "key"),
            self.unit("$", "key.with.dot"),
        ]}
        self.assertEqual(verified_localized_source_lint_keys(
            workset, {**PASSED_V2},
        ), frozenset())

    def test_UnitT18_apply_sets_lint_keys_only_after_receipt_passes(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        loc = Localization(root, root / "run", root, root / "skill", "mods/Example",
                           "base", "nexus-123", root / "cache")
        loc.relative = "Example_localization.lua"
        loc.stage.mkdir(parents=True)
        loc.artifacts.mkdir(parents=True)
        (loc.stage / loc.relative).write_bytes(b"return {}\n")
        units = [self.unit("$", "eligible")]
        loc.workset.write_text(json.dumps({"units": units}), encoding="utf-8")

        receipt = self.receipt(loc)
        with patch.object(loc, "powershell", side_effect=lambda script, *args: (
                {**PASSED_V2} if script == "Apply-LocalizationWorkset" else receipt)) as powershell:
            loc.apply({"units": units}, {})
        self.assertEqual(loc.localized_source_lint_keys, {'return["eligible"]'})
        self.assertEqual([call.args[0] for call in powershell.call_args_list],
                         ["Apply-LocalizationWorkset", "Test-LocalizationWorksetReceipt"])

        loc.localized_source_lint_keys = frozenset()
        with patch.object(loc, "powershell", side_effect=[{**PASSED_V2}, {"result": "failed"}]):
            with self.assertRaisesRegex(LocalizationError, "Receipt 未通過"):
                loc.apply({"units": units}, {})
        self.assertEqual(loc.localized_source_lint_keys, frozenset())

    def test_UnitT19_apply_denies_legacy_or_missing_coverage_assurance(self):
        for assurance in ("legacy-no-document-proof", None):
            with self.subTest(assurance=assurance):
                root = Path(self.enterContext(tempfile.TemporaryDirectory()))
                loc = Localization(root, root / "run", root, root / "skill", "mods/Example",
                                   "base", "nexus-123", root / "cache")
                loc.relative = "Example_localization.lua"
                loc.stage.mkdir(parents=True)
                loc.artifacts.mkdir(parents=True)
                (loc.stage / loc.relative).write_bytes(b"return {}\n")
                units = [self.unit("$", "eligible")]
                loc.workset.write_text(json.dumps({"units": units}), encoding="utf-8")
                receipt = self.receipt(loc)
                if assurance is None:
                    receipt.pop("coverageAssurance")
                else:
                    receipt["coverageAssurance"] = assurance

                def skill_step(script, *args):
                    return {**PASSED_V2} if script == "Apply-LocalizationWorkset" else receipt

                with patch.object(loc, "powershell", side_effect=skill_step), patch.object(localization, "_log") as log:
                    # SYP-738: a non-v2 Receipt now stops the run instead of only losing the exemption.
                    with self.assertRaisesRegex(LocalizationError, "coverage_assurance_not_v2: .*regenerate the workset"):
                        loc.apply({"units": units}, {})
                    self.assertEqual(loc.localized_source_lint_keys, frozenset())
                    # The lint-exemption guard still refuses the same Receipt on its own.
                    snapshot, digest, path = loc._snapshot_workset_for_receipt()
                    self.assertEqual(
                        loc._localized_source_lint_keys_from_receipt(snapshot, digest, path, receipt), frozenset())
                self.assertIn("coverageAssurance", log.call_args.args[0])

    def test_UnitT20_apply_denies_workset_hash_or_path_mismatch(self):
        for mismatch in ("changed", "path"):
            with self.subTest(mismatch=mismatch):
                root = Path(self.enterContext(tempfile.TemporaryDirectory()))
                loc = Localization(root, root / "run", root, root / "skill", "mods/Example",
                                   "base", "nexus-123", root / "cache")
                loc.relative = "Example_localization.lua"
                loc.stage.mkdir(parents=True)
                loc.artifacts.mkdir(parents=True)
                (loc.stage / loc.relative).write_bytes(b"return {}\n")
                units = [self.unit("$", "eligible")]
                loc.workset.write_text(json.dumps({"units": units}), encoding="utf-8")
                receipt = self.receipt(loc)

                def skill_step(script, *args):
                    if script == "Apply-LocalizationWorkset":
                        return {**PASSED_V2}
                    if mismatch == "changed":
                        loc.workset.write_bytes(loc.workset.read_bytes() + b" ")
                    else:
                        receipt["worksetPath"] = str(root / "other-workset.json")
                    return receipt

                with patch.object(loc, "powershell", side_effect=skill_step), patch.object(localization, "_log") as log:
                    loc.apply({"units": units}, {})
                self.assertEqual(loc.localized_source_lint_keys, frozenset())
                expected_reason = "changed after Receipt" if mismatch == "changed" else "worksetPath"
                self.assertIn(expected_reason, log.call_args.args[0])

    def test_UnitT21_terminology_receipt_uses_the_captured_workset(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        loc = Localization(root, root / "run", root, root / "skill", "mods/Example",
                           "base", "nexus-123", root / "cache")
        loc.relative = "Example_localization.lua"
        loc.stage.mkdir(parents=True)
        loc.artifacts.mkdir(parents=True)
        (loc.stage / loc.relative).write_bytes(b"return {}\n")
        unit = self.unit("$", "eligible")
        frozen_workset = {"units": [unit]}
        loc.workset.write_text(json.dumps(frozen_workset), encoding="utf-8")
        proof = {"fixture": "terminology-proof"}
        request = SimpleNamespace(raw=b"request")

        def skill_step(script, *args):
            if script == "Apply-LocalizationWorkset":
                saved = json.loads(loc.workset.read_text(encoding="utf-8"))
                saved["apply"] = {"terminologyCorrection": proof}
                loc.workset.write_text(json.dumps(saved), encoding="utf-8")
                return {**PASSED_V2, "terminologyCorrection": proof}
            saved = json.loads(loc.workset.read_text(encoding="utf-8"))
            saved["receiptMutation"] = True
            loc.workset.write_text(json.dumps(saved), encoding="utf-8")
            return {
                "result": "passed", "coverageAssurance": "document-proof-v2",
                "worksetPath": str(loc.workset.resolve()), "terminologyCorrection": proof,
                "outputSha256": hashlib.sha256(b"return {}\n").hexdigest(),
            }

        with patch.object(loc, "powershell", side_effect=skill_step), \
                patch.object(localization, "verify_resume"), \
                patch.object(localization, "verify_terminology_proof"), \
                patch.object(localization, "_log") as log:
            output, _ = loc._apply_terminology(
                frozen_workset, request, 123, 456, b"return {}\n",
            )
        self.assertEqual(output, b"return {}\n")
        self.assertEqual(loc.localized_source_lint_keys, frozenset())
        self.assertIn("changed after Receipt", log.call_args.args[0])

    def test_UnitT23_terminology_receipt_maps_only_a_matching_workset_sha256(self):
        for mismatching_hash in (False, True):
            with self.subTest(mismatching_hash=mismatching_hash):
                root = Path(self.enterContext(tempfile.TemporaryDirectory()))
                loc = Localization(root, root / "run", root, root / "skill", "mods/Example",
                                   "base", "nexus-123", root / "cache")
                loc.relative = "Example_localization.lua"
                loc.stage.mkdir(parents=True)
                loc.artifacts.mkdir(parents=True)
                (loc.stage / loc.relative).write_bytes(b"return {}\n")
                unit = self.unit("$", "eligible")
                frozen_workset = {"units": [unit]}
                loc.workset.write_text(json.dumps(frozen_workset), encoding="utf-8")
                proof = {"fixture": "terminology-proof"}
                request = SimpleNamespace(raw=b"request")

                def skill_step(script, *args):
                    if script == "Apply-LocalizationWorkset":
                        saved = json.loads(loc.workset.read_text(encoding="utf-8"))
                        saved["apply"] = {"terminologyCorrection": proof}
                        loc.workset.write_text(json.dumps(saved), encoding="utf-8")
                        return {**PASSED_V2, "terminologyCorrection": proof}
                    snapshot_hash = hashlib.sha256(loc.workset.read_bytes()).hexdigest()
                    return {
                        "result": "passed", "coverageAssurance": "document-proof-v2",
                        "worksetPath": str(loc.workset.resolve()),
                        "worksetSha256": "0" * 64 if mismatching_hash else snapshot_hash,
                        "terminologyCorrection": proof,
                        "outputSha256": hashlib.sha256(b"return {}\n").hexdigest(),
                    }

                with patch.object(loc, "powershell", side_effect=skill_step), \
                        patch.object(localization, "verify_resume"), \
                        patch.object(localization, "verify_terminology_proof"), \
                        patch.object(localization, "_log") as log:
                    output, _ = loc._apply_terminology(
                        frozen_workset, request, 123, 456, b"return {}\n",
                    )
                self.assertEqual(output, b"return {}\n")
                expected = frozenset() if mismatching_hash else {'return["eligible"]'}
                self.assertEqual(loc.localized_source_lint_keys, expected)
                if mismatching_hash:
                    self.assertIn("worksetSha256", log.call_args.args[0])
                else:
                    log.assert_not_called()


class SkillOutputTests(unittest.TestCase):
    # Scenario: 任一 Skill 本地化入口執行前，MOD resolver 找不到 LuaJIT。
    # Purpose: 提供修復指令，並在 PowerShell 啟動前阻擋。
    def test_UnitT05_requires_resolved_luajit_before_starting_skill(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        loc = Localization(root, root / "run", root, root / "skill", "mods/Example",
                           "base", "nexus-123", root / "cache")
        with (patch("scripts.test_env.resolve_luajit_with_receipt", return_value=(None, None)),
              patch.object(localization, "_run_skill") as run):
            for script in ("New-LocalizationWorkset", "Apply-LocalizationWorkset",
                           "Test-LocalizationWorksetReceipt"):
                with self.subTest(script=script):
                    with self.assertRaisesRegex(
                            LocalizationError, "找不到 LuaJIT，請執行 python -m scripts.test_env"):
                        loc.powershell(script)
        run.assert_not_called()

    # Scenario: Skill 同時輸出進度、含機密的診斷與最後一行 JSON。
    # Purpose: 轉發可診斷的訊息，遮蔽機密，保留 stdout 回傳及退出碼契約。
    def test_UnitT10_streams_redacted_skill_output_and_keeps_stdout_result(self):
        code = """import sys
import time
from pathlib import Path

print('workset started')
print('failure fake-test-secret', file=sys.stderr)
ack = Path(sys.argv[1])
deadline = time.monotonic() + 5
while not ack.is_file() and time.monotonic() < deadline:
    time.sleep(0.01)
if not ack.is_file():
    sys.exit(1)
print('{"result":"passed","luajitIntegrity":"none (no receipt supplied)"}')
print('late diagnostic', file=sys.stderr)
sys.exit(3)
"""
        ack = Path(self.enterContext(tempfile.TemporaryDirectory())) / "logged"

        def acknowledge_progress(message, *, flush):
            if "workset started" in message:
                ack.touch()

        with patch.dict("os.environ", {"ANTHROPIC_API_KEY": "fake-test-secret"}), patch(
                "builtins.print", side_effect=acknowledge_progress) as logged:
            status, result = localization._run_skill([sys.executable, "-u", "-c", code, str(ack)],
                                                     Path.cwd(), "Skill test")
        lines = "\n".join(call.args[0] for call in logged.call_args_list)
        self.assertEqual((status, json.loads(result)), (3, {
            "result": "passed", "luajitIntegrity": "none (no receipt supplied)",
        }))
        self.assertIn('"luajitIntegrity":"none (no receipt supplied)"', lines)
        self.assertRegex(lines, r"\d{4}-\d{2}-\d{2}T[^ ]+ Skill test.*workset started")
        self.assertIn("late diagnostic", lines)
        self.assertIn("failure [已遮蔽]", lines)
        self.assertNotIn("fake-test-secret", lines)
        self.assertTrue(all(call.kwargs.get("flush") for call in logged.call_args_list))


class SkillLuaJitReceiptTests(unittest.TestCase):
    def setUp(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.loc = Localization(root, root / "run", root, root / "Skill [參數] '$", "mods/Example",
                                "base", "nexus-123", root / "cache")
        settings = json.loads(localization.test_env.CONFIG_PATH.read_text(encoding="utf-8"))
        tool_root = root / "工具 目錄"
        self.luajit = (tool_root / "luajit" / settings["luajit"]["commit"]
                       / ("luajit.exe" if os.name == "nt" else "luajit"))
        self.luajit.parent.mkdir(parents=True)
        self.luajit.touch()
        self.receipt = tool_root / "install-receipt.json"
        self.receipt.touch()
        self.skill_dir = self.loc.skill / "skills/auto-update-darktide-mod/scripts"
        self.skill_dir.mkdir(parents=True)
        self.env = self.enterContext(patch.dict(os.environ, {"AI_TEST_ENV_ROOT": str(tool_root), "LUAJIT": ""}))
        self.enterContext(patch("scripts.test_env.validate_skill_luajit_pin"))
        self.run = self.enterContext(patch.object(localization, "_run_skill", return_value=(0, b'{"result":"passed"}')))
        self.log = self.enterContext(patch.object(localization, "_log"))
        self.script = "Apply-LocalizationWorkset"
        self.skill_script = self.skill_dir / f"{self.script}.ps1"
        self.skill_script.write_text(
            "#requires -Version 7.0\n[CmdletBinding()]\nparam(\n"
            "    [Parameter(Mandatory)][string] $LuaJitPath,\n"
            "    [ValidateNotNullOrEmpty()][string] $LuaJitReceiptPath\n)\n",
            encoding="utf-8-sig",
        )

    # Scenario: 本機有可用收據，固定版 Skill 的入口宣告支援參數。
    # Purpose: 附上收據的完整路徑，並原樣回傳 Skill 的完整性標記。
    def test_UnitT10_passes_managed_receipt_to_supporting_skill(self):
        expected = {"result": "passed", "luajitIntegrity": "fixture-skill-value"}
        self.run.return_value = (0, json.dumps(expected).encode("utf-8"))

        result = self.loc.powershell(self.script, "-WorksetPath", self.loc.workset)

        self.assertEqual(result, expected)
        self.assertEqual(self.run.call_args.args[0], [
            "pwsh", "-NoProfile", "-NonInteractive", "-File", str(self.skill_script),
            "-LuaJitPath", str(self.luajit.resolve()), "-LuaJitReceiptPath", str(self.receipt.resolve()),
            "-WorksetPath", str(self.loc.workset),
        ])
        self.log.assert_not_called()

    # Scenario: Skill 支援收據，但 ToolRoot 沒有安裝收據。
    # Purpose: 保留原有呼叫參數、日誌及結果，且不額外啟動 PowerShell 查詢。
    def test_UnitT20_no_receipt_preserves_existing_skill_invocation(self):
        self.receipt.unlink()

        with patch.object(localization.subprocess, "run") as query:
            result = self.loc.powershell(self.script)

        query.assert_not_called()
        self.assertEqual(result, {"result": "passed"})
        self.assertNotIn("-LuaJitReceiptPath", self.run.call_args.args[0])
        self.log.assert_not_called()

    # Scenario: 只有其他入口支援收據，目標 Skill 腳本沒有宣告該參數。
    # Purpose: 對舊版入口維持相容，並留下可辨識的略過訊息。
    def test_UnitT30_unsupported_skill_omits_receipt_with_notice(self):
        (self.skill_dir / "New-LocalizationWorkset.ps1").write_bytes(self.skill_script.read_bytes())
        self.skill_script.write_text(
            "# param($LuaJitReceiptPath)\nusing namespace System\n"
            "[CmdletBinding()]\nparam([string] $LuaJitPath)\n", encoding="utf-8",
        )

        self.loc.powershell(self.script)

        self.assertNotIn("-LuaJitReceiptPath", self.run.call_args.args[0])
        self.log.assert_called_once_with("Skill 版本不支援 -LuaJitReceiptPath，略過完整性檢查（入口未宣告參數）")

    # Scenario: LUAJIT 覆寫已選定可執行檔，但 ToolRoot 有收據且 Skill 支援參數。
    # Purpose: 只有由 ToolRoot 選中的執行檔可以附帶收據。
    def test_UnitT40_override_does_not_pass_managed_receipt(self):
        explicit = self.loc.root / "override.exe"
        explicit.touch()

        for executable in (explicit, self.luajit):
            with self.subTest(executable=executable):
                self.env["LUAJIT"] = str(executable)

                self.loc.powershell(self.script)

                command = self.run.call_args.args[0]
                self.assertEqual(command[command.index("-LuaJitPath") + 1], str(executable.resolve()))
                self.assertNotIn("-LuaJitReceiptPath", command)
        self.log.assert_not_called()

    # Scenario: 舊腳本在註解、預設值、字串或函式中提到收據參數。
    # Purpose: 只採認腳本層級 param 區塊中的完整參數宣告。
    def test_UnitT50_requires_exact_script_parameter_declaration(self):
        for label, source in (
            ("區塊註解", b"<#\nparam([string] $LuaJitReceiptPath)\n#>\nparam($LuaJitPath)"),
            ("行內註解", b"param( # $LuaJitReceiptPath\n [string] $LuaJitPath)"),
            ("名稱前綴", b"param($LuaJitReceiptPathBackup)"),
            ("預設值", b"param($LuaJitPath = $LuaJitReceiptPath)"),
            ("字串", b"param($LuaJitPath = '$LuaJitReceiptPath')"),
            ("函式參數", b"param($LuaJitPath)\nfunction Test-Item { param($LuaJitReceiptPath) }"),
            ("沒有腳本參數", b"function Test-Item {\nparam($LuaJitReceiptPath)\n}"),
        ):
            with self.subTest(label=label):
                self.skill_script.write_bytes(source)

                self.loc.powershell(self.script)

                self.assertNotIn("-LuaJitReceiptPath", self.run.call_args.args[0])

    # Scenario: 入口以不同大小寫、using、UTF-16 BOM 或大量區塊註解宣告收據參數。
    # Purpose: 採用 PowerShell 的語法及編碼判定，且只查詢中繼資料，不執行入口。
    def test_UnitT60_powershell_accepts_supported_script_variants(self):
        for label, source, encoding in (
            ("小寫", "param($luajitreceiptpath)", "utf-8"),
            ("using", "using namespace System\n[CmdletBinding()]\nparam($LuaJitReceiptPath)", "utf-8"),
            ("UTF-16 BOM", "param($LuaJitReceiptPath)", "utf-16"),
            ("大型腳本", "<# 註解 #>\n" * 60_000 + "param($LuaJitReceiptPath)", "utf-8"),
        ):
            with self.subTest(label=label):
                self.skill_script.write_text(source + "\nthrow '不應執行入口'\n", encoding=encoding)

                self.loc.powershell(self.script)

                self.assertIn("-LuaJitReceiptPath", self.run.call_args.args[0])
        self.log.assert_not_called()

    # Scenario: 同一入口重複呼叫，後續只有檔案大小或修改時間改變。
    # Purpose: 重用相同檔案狀態的查詢結果，並重新查詢每次更新。
    def test_UnitT70_caches_by_script_size_and_mtime(self):
        initial = self.skill_script.stat()
        with patch.object(localization.subprocess, "run", wraps=subprocess.run) as query:
            self.loc.powershell(self.script)
            self.loc.powershell(self.script)
            self.assertEqual(query.call_count, 1)

            self.skill_script.write_text("param($LuaJitPath)\n", encoding="utf-8")
            os.utime(self.skill_script, ns=(initial.st_atime_ns, initial.st_mtime_ns))
            self.loc.powershell(self.script)
            self.assertNotIn("-LuaJitReceiptPath", self.run.call_args.args[0])
            self.assertEqual(query.call_count, 2)

            os.utime(self.skill_script, ns=(initial.st_atime_ns, initial.st_mtime_ns + 1_000_000_000))
            self.loc.powershell(self.script)
            self.assertEqual(query.call_count, 3)

    # Scenario: PowerShell 無法啟動或查詢逾時，或入口語法錯誤使查詢失敗。
    # Purpose: 查詢失敗時仍可呼叫 Skill，並在一行日誌指出略過收據的原因。
    def test_UnitT80_query_failure_omits_receipt_with_reason(self):
        for error, reason in (
            (FileNotFoundError(), "無法啟動 pwsh"),
            (subprocess.TimeoutExpired("pwsh", 20), "pwsh 查詢逾時"),
        ):
            with self.subTest(reason=reason):
                self.skill_script.write_text(f"# {reason}\nparam($LuaJitReceiptPath)\n", encoding="utf-8")
                self.log.reset_mock()
                with patch.object(localization.subprocess, "run", side_effect=error):
                    self.loc.powershell(self.script)

                self.assertNotIn("-LuaJitReceiptPath", self.run.call_args.args[0])
                self.log.assert_called_once_with(f"Skill 版本不支援 -LuaJitReceiptPath，略過完整性檢查（{reason}）")

        self.skill_script.write_text("param($LuaJitReceiptPath\n", encoding="utf-8")
        self.log.reset_mock()

        self.loc.powershell(self.script)

        self.assertNotIn("-LuaJitReceiptPath", self.run.call_args.args[0])
        self.log.assert_called_once_with("Skill 版本不支援 -LuaJitReceiptPath，略過完整性檢查（pwsh 查詢結束碼 1）")


class LocalizationQuoteTests(unittest.TestCase):
    def setUp(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.loc = Localization(root, root / "run", root, root / "skill",
                                "mods/BrokerAutoStim", "base", "nexus-655", root / "cache")
        self.loc.relative = "BrokerAutoStim_localization.lua"
        self.loc.stage.mkdir(parents=True)
        self.loc.artifacts.mkdir()
        self.staged = self.loc.stage / self.loc.relative
        self.staged.write_bytes(UPSTREAM.encode("utf-8"))
        self.unit = {
            "unitId": "combat_duration",
            "key": "combat_duration",
            "action": "AI_REQUIRED",
            "reviewStatus": "approved",
            "old": {"zhTwExpression": {"raw": '"戰鬥持續時間（秒）"'}},
            "new": {"sourceExpression": {"raw": '"Stim Delay (seconds)"'},
                    "zhTwExpression": {"raw": TRANSLATION}},
            "suggestedZhTwExpression": WRAPPED,
        }

    # Scenario: 新英文和上游繁中皆無顯示用外層引號，核准譯文卻多出一對。
    # Purpose: 去除顯示用外層引號，再交給 Apply、Receipt 和排版重建。
    def test_InterT10_broker_translation_is_unwrapped_before_apply(self):
        luajit = resolve_luajit()
        if luajit is None and os.environ.get("DARKTIDE_ALLOW_NO_LUAJIT") == "1":
            raise unittest.SkipTest(
                "已明確允許缺少 LuaJIT（DARKTIDE_ALLOW_NO_LUAJIT=1）"
            )
        if luajit is None:
            raise AssertionError("找不到 LuaJIT，請執行 python -m scripts.test_env 檢查")
        document = {"units": [self.unit]}
        self.loc.workset.write_text(json.dumps(document), encoding="utf-8")

        def skill_step(script, *args):
            saved = read_json(self.loc.workset)["units"][0]["suggestedZhTwExpression"]
            self.assertEqual(saved, TRANSLATION)
            if script == "Apply-LocalizationWorkset":
                self.staged.write_bytes(UPSTREAM.replace(TRANSLATION, saved).encode("utf-8"))
            return {**PASSED_V2}

        with patch.object(self.loc, "powershell", side_effect=skill_step) as powershell:
            applied, keys = self.loc.apply(document, {})
        self.assertEqual(keys, ["combat_duration"])
        self.assertEqual([call.args[0] for call in powershell.call_args_list],
                         ["Apply-LocalizationWorkset", "Test-LocalizationWorksetReceipt"])
        self.assertEqual(preserve_layout(BEFORE.encode("utf-8"), applied), (UPSTREAM.encode("utf-8"), ""))
        self.assertEqual(self.unit["suggestedZhTwExpression"], WRAPPED)
        recorded = {**read_json(self.loc.workset), "apply": {"status": "applied"}}
        original = json.dumps(recorded).encode("utf-8")
        self.loc.workset.write_bytes(original)
        with patch.object(self.loc, "powershell", side_effect=skill_step):
            self.assertEqual(self.loc.apply(document, {}), (applied, keys))
        self.assertEqual(self.loc.workset.read_bytes(), original)

    # Scenario: BrokerAutoStim 的核准譯文是正常文字。
    # Purpose: Apply、Receipt 和排版重建後，值仍然沒有顯示用的外層引號。
    def test_InterT20_clean_translation_survives_apply_and_layout(self):
        luajit = resolve_luajit()
        if luajit is None and os.environ.get("DARKTIDE_ALLOW_NO_LUAJIT") == "1":
            raise unittest.SkipTest(
                "已明確允許缺少 LuaJIT（DARKTIDE_ALLOW_NO_LUAJIT=1）"
            )
        if luajit is None:
            raise AssertionError("找不到 LuaJIT，請執行 python -m scripts.test_env 檢查")
        self.unit["suggestedZhTwExpression"] = TRANSLATION
        self.staged.write_bytes(BEFORE.encode("utf-8"))
        self.loc.workset.write_text(json.dumps({"units": [self.unit]}), encoding="utf-8")

        def skill_step(script, *args):
            if script == "Apply-LocalizationWorkset":
                self.staged.write_bytes(UPSTREAM.encode("utf-8"))
            return {**PASSED_V2}

        with patch.object(self.loc, "powershell", side_effect=skill_step) as powershell:
            applied, keys = self.loc.apply({"units": [self.unit]}, {})
        self.assertEqual(keys, [])
        self.assertEqual([call.args[0] for call in powershell.call_args_list],
                         ["Apply-LocalizationWorkset", "Test-LocalizationWorksetReceipt"])
        rebuilt, note = preserve_layout(BEFORE.encode("utf-8"), applied)
        self.assertEqual(note, "")
        self.assertIn(f'["zh-tw"] = {TRANSLATION},'.encode("utf-8"), rebuilt)
        self.assertNotIn(WRAPPED.encode("utf-8"), rebuilt)

    # Scenario: 來源已有外層引號、上游譯文有意使用引號，或翻譯未交給 AI。
    # Purpose: 保留有依據的引號，以及文字內部的引號。
    def test_UnitT30_allows_intentional_quotes(self):
        for side, field, expression in (
            ("new", "sourceExpression", r'"\"Stim Delay (seconds)\""'),
            ("new", "sourceExpression", """'"Stim Delay (seconds)"'"""),
            ("new", "sourceExpression", '[["Stim Delay (seconds)"]]'),
            ("new", "sourceExpression", r'"\034Stim Delay (seconds)\x22"'),
            ("new", "sourceExpression", r'"\u{201c}Stim Delay (seconds)\u{201d}"'),
            ("new", "sourceExpression", '"Stim Delay (seconds)”"'),
            ("new", "sourceExpression", '"＂Stim Delay (seconds)"'),
            ("new", "sourceExpression", r'"Stim Delay (seconds)\u{ff02}"'),
            ("new", "sourceExpression", '''"'Stim Delay (seconds)'"'''),
            ("new", "zhTwExpression", WRAPPED),
            ("old", "zhTwExpression", WRAPPED),
            ("approval", "", r'"興奮劑\"延遲\"（秒）"'),
            ("approval", "", r'"\"興奮劑延遲（秒）"'),
            ("approval", "", r'"興奮劑延遲（秒）\""'),
            ("approval", "", r'"\"選項 A\" 和 \"選項 B\""'),
            ("approval", "", r'"\"已啟用。\" 或 \"已停用。\""'),
            ("approval", "", r'"\"\034內部\"\\\n\""'),
            ("approval", "", r'"\"內部有“彎引號”\""'),
            ("approval", "", r'"\"內部有\u{ff02}全形引號\""'),
            ("approval", "", '"＂興奮劑延遲（秒）＂"'),
            ("approval", "", """'"選項 A"和"選項 B"'"""),
            ("approval", "", '"選項 A" .. "選項 B"'),
            ("new", "sourceExpression", '"Stim Delay" .. suffix'),
            ("old", "zhTwExpression", 'Localize("delay")'),
            ("non_ai", "", WRAPPED),
        ):
            with self.subTest(side=side, field=field, expression=expression):
                unit = self.unit.copy()
                if side == "approval":
                    unit["suggestedZhTwExpression"] = expression
                elif side == "non_ai":
                    unit.update(action="NONE", reviewStatus="not-required")
                else:
                    unit[side] = {**unit[side], field: {"raw": expression}}
                document = {"units": [unit]}
                original = json.dumps(document).encode("utf-8")
                self.loc.workset.write_bytes(original)
                with patch.object(self.loc, "powershell", return_value={**PASSED_V2}):
                    self.assertEqual(self.loc.apply(document, {}), (UPSTREAM.encode("utf-8"), []))
                self.assertEqual(self.loc.workset.read_bytes(), original)

    def test_UnitT40_removes_one_pair_and_preserves_lua_content(self):
        for quoted, expected in (
            (r'"\"內部\\\n\""', r'"內部\\\n"'),
            (r'"\0345 秒\x22"', '"5 秒"'),
            ("'\"興奮劑\"'", "'興奮劑'"),
            ('[=["興奮劑"]=]', '[=[興奮劑]=]'),
            ('[["]"]]', '[=[]]=]'),
            ('[["\n興奮劑"]]', '[[\n\n興奮劑]]'),
            (r'"\"興奮劑\z  \"  "', r'"興奮劑\z  \032 "'),
        ):
            with self.subTest(quoted=quoted):
                self.assertEqual(unwrap_literal_outer_double_quotes(quoted), expected)

    def test_UnitT50_legacy_report_translation_is_written_before_apply(self):
        pending = {**self.unit, "reviewStatus": "pending", "suggestedZhTwExpression": None}
        document = {"units": [pending], "immutableContractSha256": "digest"}
        self.loc.workset.write_text(json.dumps(document), encoding="utf-8")
        report = {"blocked": [{"unitId": "combat_duration", "reason": "unknown_term",
                               "details": ["Stim Delay"], "translation": '延遲 \\ "5" 秒\n'}]}
        updated, summary, reviews = prepare_term_reviews(document, report)
        self.assertEqual(reviews[0]["terms"], ["Stim Delay"])

        def skill_step(script, *args):
            saved = read_json(self.loc.workset)
            self.assertEqual(saved["immutableContractSha256"], "digest")
            self.assertEqual(saved["units"][0]["reviewStatus"], "approved")
            self.assertEqual(saved["units"][0]["suggestedZhTwExpression"], r'"延遲 \\ \"5\" 秒\010"')
            return {**PASSED_V2}

        with patch.object(self.loc, "powershell", side_effect=skill_step) as powershell:
            self.loc.apply(updated, summary, rewrite_workset=True)
        self.assertEqual(powershell.call_count, 2)

    def test_UnitT60_term_report_accepts_missing_fields(self):
        document = {"units": [self.unit]}
        for report in ({}, {"unknownTerms": None}, {"unknownTerms": {"terms": ["Stim Delay"]}}):
            with self.subTest(report=report):
                self.assertEqual(prepare_term_reviews(document, report), (document, report, []))
        report = {"unknownTerms": [None, {}, {"unitId": "combat_duration", "terms": ["Stim Delay"]}]}
        unchanged, summary, reviews = prepare_term_reviews(document, report)
        self.assertIs(unchanged, document)
        self.assertIs(summary, report)
        self.assertEqual(reviews, [{"unitId": "combat_duration", "key": "combat_duration",
                                    "source": "Stim Delay (seconds)", "terms": ["Stim Delay"],
                                    "translation": '"興奮劑延遲（秒）"'}])

    def test_UnitT70_lua_string_decoding_keeps_bytes_and_newline_rules(self):
        self.assertEqual(decode_lua_string(r'"\228\xBD\160\u{597d}"'), "你好")
        self.assertEqual(decode_lua_string("[=[\r\nA\\n|B\rC]=]"), "A\\n|B\nC")
        self.assertEqual(decode_lua_string("'line\\\r\nbreak'"), "line\nbreak")
        self.assertIsNone(decode_lua_string('"left" .. "right"'))
        self.assertIsNone(decode_lua_string(r'"\999"'))
