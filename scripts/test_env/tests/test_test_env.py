import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

from scripts.localization_lint import LocalizationSyntaxError, lint_paths


COMMIT = "a" * 40
EXPECTED = "LuaJIT 2.1.1234567890"


def configuration(tool_root):
    return {
        "schemaVersion": 1,
        "toolRoot": {
            "windows": str(tool_root),
            "environmentOverride": "AI_TEST_ENV_ROOT",
        },
        "luajit": {
            "commit": COMMIT,
            "expectedVersion": EXPECTED,
            "environmentOverride": "LUAJIT",
        },
    }


class TestEnvironmentTests(unittest.TestCase):
    # Scenario: An explicit LuaJIT path is set while ToolRoot and PATH also contain LuaJIT.
    # Purpose: Guarantee the documented environment override has highest precedence.
    def test_UnitT10_environment_luajit_precedes_tool_root_and_path(self):
        # Given
        from scripts.test_env import resolve_luajit

        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            explicit = root / "explicit-luajit.exe"
            explicit.touch()
            tool_luajit = root / "luajit" / COMMIT / "luajit.exe"
            tool_luajit.parent.mkdir(parents=True)
            tool_luajit.touch()
            environ = {"LUAJIT": str(explicit), "PATH": str(root)}
            # When
            with patch("scripts.test_env.shutil.which", return_value=str(root / "path-luajit")):
                actual = resolve_luajit(configuration(root), environ)
            # Then
            self.assertEqual(actual, str(explicit.resolve()))

    # Scenario: No configured, managed, or PATH LuaJIT executable exists.
    # Purpose: Block validation and provide an actionable installation command.
    def test_UnitT20_missing_luajit_is_blocked_with_remediation(self):
        # Given
        from scripts.test_env import check

        with tempfile.TemporaryDirectory() as directory, \
                patch("scripts.test_env.shutil.which", return_value=None):
            # When
            report = check(configuration(directory), {"PATH": ""})
            # Then
            self.assertEqual(report["result"], "BLOCKED")
            self.assertEqual(report["checks"][0]["status"], "BLOCKED")
            self.assertIn("pwsh -NoProfile -File scripts/test_env/Install-LuaJIT.ps1",
                          report["checks"][0]["remediation"])

    # Scenario: LuaJIT runs but reports a version other than the pinned version.
    # Purpose: Prevent an unpinned interpreter from making validation look trustworthy.
    def test_UnitT30_version_mismatch_is_blocked_with_expected_and_actual(self):
        # Given
        from scripts.test_env import check

        with tempfile.TemporaryDirectory() as directory:
            executable = Path(directory, "luajit.exe")
            executable.touch()
            run = Mock(return_value=subprocess.CompletedProcess(
                [], 0, stdout="LuaJIT 2.1.0 -- Copyright\n", stderr=""))
            # When
            report = check(configuration(directory), {"LUAJIT": str(executable)}, run=run)
            # Then
            self.assertEqual(report["result"], "BLOCKED")
            self.assertEqual(report["checks"][0]["expected"], EXPECTED)
            self.assertEqual(report["checks"][0]["actual"], "LuaJIT 2.1.0 -- Copyright")

    # Scenario: The resolved LuaJIT reports the configured pinned version.
    # Purpose: Produce READY evidence containing the exact executable and version.
    def test_UnitT40_matching_version_is_ready_with_environment_evidence(self):
        # Given
        from scripts.test_env import check

        with tempfile.TemporaryDirectory() as directory:
            executable = Path(directory, "luajit.exe")
            executable.touch()
            run = Mock(return_value=subprocess.CompletedProcess(
                [], 0, stdout="", stderr=EXPECTED + " -- Copyright\n"))
            # When
            report = check(configuration(directory), {"LUAJIT": str(executable)}, run=run)
            # Then
            self.assertEqual(report["result"], "READY")
            self.assertEqual(report["environment"]["luajit"]["path"],
                             str(executable.resolve()))
            self.assertEqual(report["environment"]["luajit"]["version"],
                             EXPECTED + " -- Copyright")

    # Scenario: MOD 預檢的 LuaJIT 可執行，但 Skill pin 的 commit 或版本已漂移。
    # Purpose: 共用編譯器契約有差異時，預檢必須阻擋並指出欄位。
    def test_UnitT45_blocks_skill_pin_drift_even_with_a_ready_executable(self):
        from scripts.test_env import check

        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        executable = root / "luajit.exe"
        executable.touch()
        skill = root / "skill"
        pin = skill / "skills/auto-update-darktide-mod/assets/luajit-pin.json"
        pin.parent.mkdir(parents=True)
        run = Mock(return_value=subprocess.CompletedProcess([], 0, stdout=EXPECTED, stderr=""))
        environ = {"LUAJIT": str(executable), "SKILL_ROOT": str(skill)}
        for field, value in (("commit", "b" * 40), ("expectedVersion", EXPECTED + "1")):
            with self.subTest(field=field):
                recorded = {"commit": COMMIT, "expectedVersion": EXPECTED, field: value}
                pin.write_text(json.dumps({"schemaVersion": 1, "luajit": recorded}), encoding="utf-8")

                report = check(configuration(root), environ, run=run)

                self.assertEqual(report["result"], "BLOCKED")
                self.assertEqual(report["checks"][0]["status"], "READY")
                self.assertIn(field, report["checks"][1]["actual"])
        pin.unlink()
        report = check(configuration(root), environ, run=run)
        self.assertEqual(report["result"], "BLOCKED")
        self.assertIn("luajit-pin.json", report["checks"][1]["actual"])

    # Scenario: 受管理的 LuaJIT 已安裝，ToolRoot 下有安裝收據。
    # Purpose: 解析出絕對路徑，讓預檢回報有收據可供驗證。
    def test_UnitT46_managed_luajit_receipt_is_reported_without_verification(self):
        from scripts.test_env import check, resolve_luajit_receipt

        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        executable = root / "luajit" / COMMIT / ("luajit.exe" if os.name == "nt" else "luajit")
        executable.parent.mkdir(parents=True)
        executable.touch()
        receipt = root / "install-receipt.json"
        receipt.write_text("尚未驗證的收據", encoding="utf-8")
        config, environ = configuration(root / "unused"), {"AI_TEST_ENV_ROOT": str(root)}
        run = Mock(return_value=subprocess.CompletedProcess([], 0, stdout=EXPECTED, stderr=""))

        self.assertEqual(resolve_luajit_receipt(config, environ), str(receipt.resolve()))
        report = check(config, environ, run=run)

        self.assertEqual(report["result"], "READY")
        self.assertEqual(report["environment"]["luajit"], {
            "path": str(executable.resolve()), "version": EXPECTED, "receipt": str(receipt.resolve()),
            "integrity": "receipt available (not verified by this check)",
        })
        self.assertEqual(receipt.read_text(encoding="utf-8"), "尚未驗證的收據")

    # Scenario: 受管理的 LuaJIT 存在，但收據缺少或同名路徑是目錄。
    # Purpose: 預檢保持 READY，且不建立收據或聲稱有完整性證據。
    def test_UnitT47_missing_or_non_file_receipt_is_not_reported(self):
        from scripts.test_env import check, resolve_luajit_receipt

        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        executable = root / "luajit" / COMMIT / ("luajit.exe" if os.name == "nt" else "luajit")
        executable.parent.mkdir(parents=True)
        executable.touch()
        receipt = root / "install-receipt.json"
        config, environ = configuration(root), {"AI_TEST_ENV_ROOT": str(root)}
        run = Mock(return_value=subprocess.CompletedProcess([], 0, stdout=EXPECTED, stderr=""))

        for non_file in (False, True):
            with self.subTest(non_file=non_file):
                if non_file:
                    receipt.mkdir()
                self.assertIsNone(resolve_luajit_receipt(config, environ))
                report = check(config, environ, run=run)

                self.assertEqual(report["result"], "READY")
                self.assertIsNone(report["environment"]["luajit"]["receipt"])
                self.assertEqual(report["environment"]["luajit"]["integrity"],
                                 "no receipt (no integrity evidence)")
                self.assertEqual(receipt.exists(), non_file)

    # Scenario: 透過 junction 或 symlink 選到 commit 目錄實際名稱為大寫的 LuaJIT。
    # Purpose: 即使預期路徑與解析後路徑指向同一執行檔，目錄名稱也須完全符合 commit。
    def test_UnitT51_rejects_receipt_when_real_commit_directory_is_uppercase(self):
        from scripts.test_env import resolve_luajit_with_receipt

        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        actual_root = root / "實際 工具目錄"
        executable = actual_root / "luajit" / COMMIT.upper() / ("luajit.exe" if os.name == "nt" else "luajit")
        executable.parent.mkdir(parents=True)
        executable.touch()
        (actual_root / "install-receipt.json").touch()
        tool_root = root / "ToolRoot"
        expected_commit_dir = actual_root / "luajit" / COMMIT

        def link_directory(link, target):
            try:
                if os.name == "nt":
                    result = subprocess.run(["cmd.exe", "/d", "/c", "mklink", "/J", str(link), str(target)],
                                            capture_output=True, text=True, errors="replace")
                    self.assertEqual(result.returncode, 0, f"無法建立測試 junction：{result.stderr or result.stdout}")
                else:
                    link.symlink_to(target, target_is_directory=True)
            except OSError as error:
                self.fail(f"無法建立測試 junction 或 symlink：{error}")

        link_directory(tool_root, actual_root)
        if not expected_commit_dir.exists():
            link_directory(expected_commit_dir, executable.parent)
        candidate = tool_root / "luajit" / COMMIT / executable.name
        self.assertTrue(candidate.samefile(executable))
        self.assertEqual(candidate.resolve().parent.name, COMMIT.upper())

        result = resolve_luajit_with_receipt(configuration(tool_root), {"AI_TEST_ENV_ROOT": str(tool_root)})

        self.assertEqual(result, (str(executable.resolve()), None))

    # Scenario: A Linux runner supplies AI_TEST_ENV_ROOT and has a managed LuaJIT install.
    # Purpose: Resolve the Linux executable and receipt paths while preserving missing-receipt behavior.
    def test_UnitT52_linux_tool_root_override_resolves_managed_luajit_and_receipt(self):
        from scripts.test_env import resolve_luajit_with_receipt
        from types import SimpleNamespace

        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        config = configuration(root / "unused")
        environ = {"AI_TEST_ENV_ROOT": str(root)}
        linux_os = SimpleNamespace(name="posix", PathLike=os.PathLike, path=os.path)

        with patch("scripts.test_env.os", linux_os), \
                patch("scripts.test_env.platform.system", return_value="Linux"):
            executable = root / "luajit" / COMMIT / "luajit"
            executable.parent.mkdir(parents=True)
            executable.touch()
            expected_executable = str(executable.resolve())
            receipt = root / "install-receipt.json"

            self.assertEqual(resolve_luajit_with_receipt(config, environ), (expected_executable, None))

            receipt.write_text("{}", encoding="utf-8")
            self.assertEqual(resolve_luajit_with_receipt(config, environ),
                             (expected_executable, str(receipt.resolve())))

    def test_UnitT53_receipt_writer_hashes_installed_executable(self):
        from scripts.test_env.write_receipt import write_receipt

        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        executable = root / "luajit" / COMMIT / "luajit"
        executable.parent.mkdir(parents=True)
        executable.write_bytes(b"installed LuaJIT executable")
        run = Mock(return_value=subprocess.CompletedProcess([], 0, stdout=EXPECTED + " -- Copyright\n"))

        receipt_path = write_receipt(root, COMMIT, EXPECTED, run=run)
        receipt = json.loads(receipt_path.read_text(encoding="utf-8"))["luajit"]

        self.assertEqual(receipt["commit"], COMMIT)
        self.assertEqual(receipt["version"], EXPECTED + " -- Copyright")
        self.assertEqual(receipt["sha256"], hashlib.sha256(executable.read_bytes()).hexdigest())
        self.assertTrue(receipt["installedAtUtc"].endswith("Z"))

    def test_UnitT54_receipt_writer_rejects_wrong_executable_version(self):
        from scripts.test_env.write_receipt import write_receipt

        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        executable = root / "luajit" / COMMIT / "luajit"
        executable.parent.mkdir(parents=True)
        executable.touch()
        run = Mock(return_value=subprocess.CompletedProcess([], 0, stdout="LuaJIT 2.1.0\n"))

        with self.assertRaises(ValueError):
            write_receipt(root, COMMIT, EXPECTED, run=run)
        self.assertFalse((root / "install-receipt.json").exists())

    # Scenario: 明確的 LUAJIT 設定優先於受管理安裝，甚至可能指定同一檔案。
    # Purpose: 只有由 ToolRoot 解析的執行檔可搭配安裝收據。
    def test_UnitT48_explicit_luajit_never_uses_managed_receipt(self):
        from scripts.test_env import resolve_luajit, resolve_luajit_receipt

        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        managed = root / "luajit" / COMMIT / ("luajit.exe" if os.name == "nt" else "luajit")
        managed.parent.mkdir(parents=True)
        managed.touch()
        explicit = root / "explicit-luajit.exe"
        explicit.touch()
        (root / "install-receipt.json").touch()
        config = configuration(root)

        for executable in (explicit, managed):
            with self.subTest(executable=executable):
                environ = {"AI_TEST_ENV_ROOT": str(root), "LUAJIT": str(executable)}

                self.assertEqual(resolve_luajit(config, environ), str(executable.resolve()))
                self.assertIsNone(resolve_luajit_receipt(config, environ))
        environ["LUAJIT"] = str(root / "missing-luajit.exe")
        self.assertEqual(resolve_luajit_receipt(config, environ), str((root / "install-receipt.json").resolve()))

    # Scenario: ToolRoot 有收據，但 LuaJIT 由 PATH 找到。
    # Purpose: 避免將 ToolRoot 收據附到 PATH 提供的執行檔。
    def test_UnitT49_path_luajit_never_uses_managed_receipt(self):
        from scripts.test_env import resolve_luajit, resolve_luajit_receipt

        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        executable = root / "path-luajit.exe"
        executable.touch()
        (root / "install-receipt.json").touch()
        config, environ = configuration(root), {"AI_TEST_ENV_ROOT": str(root), "PATH": str(root)}

        with patch("scripts.test_env.shutil.which", return_value=str(executable)):
            self.assertEqual(resolve_luajit(config, environ), str(executable.resolve()))
            self.assertIsNone(resolve_luajit_receipt(config, environ))

    # Scenario: A localization file is linted with no resolvable LuaJIT.
    # Purpose: Fail explicitly and direct the user to the environment preflight.
    def test_UnitT50_lint_paths_fails_when_luajit_is_missing(self):
        # Given
        with patch("scripts.localization_lint.resolve_luajit", return_value=None):
            # When
            with self.assertRaises(LocalizationSyntaxError) as caught:
                lint_paths(["example_localization.lua"], read=lambda _: b"return {}")
            # Then
            self.assertIn("python -m scripts.test_env", str(caught.exception))

    # Scenario: Lua parser, controlled loading and orchestration tests run without LuaJIT.
    # Purpose: Missing LuaJIT may skip only through the explicit opt-out variable.
    def test_UnitT60_lua_parser_tests_fail_unless_missing_luajit_is_allowed(self):
        # Given
        with tempfile.TemporaryDirectory() as directory:
            base_environment = os.environ.copy()
            base_environment.pop("DARKTIDE_ALLOW_NO_LUAJIT", None)
            base_environment.update({
                "AI_TEST_ENV_ROOT": directory,
                "LUAJIT": str(Path(directory, "missing-luajit.exe")),
                "PATH": "",
            })
            command = [sys.executable, "-m", "unittest",
                       "scripts.localization_lint.tests.test_lint.LuaParserTests",
                       "scripts.localization_lint.tests.test_runtime.ControlledLoadTests",
                       "scripts.localization_lint.tests.test_proxy.ProxyTests",
                       "scripts.mod_update_orchestrate.tests.test_loc_survival.SurvivalTests",
                       "scripts.mod_update_orchestrate.tests.test_localization.LocalizationQuoteTests."
                       "test_InterT10_broker_translation_is_unwrapped_before_apply",
                       "scripts.mod_update_orchestrate.tests.test_localization.LocalizationQuoteTests."
                       "test_InterT20_clean_translation_survives_apply_and_layout",
                       "scripts.mod_update_orchestrate.tests.test_private_fix.PrivateFixTests."
                       "test_InterT80_translation_shares_pr_or_stands_alone_without_drive"]
            # When
            denied = subprocess.run(command, cwd=Path(__file__).parents[3],
                                    env=base_environment, capture_output=True, text=True)
            allowed_environment = dict(base_environment, DARKTIDE_ALLOW_NO_LUAJIT="1")
            allowed = subprocess.run(command, cwd=Path(__file__).parents[3],
                                     env=allowed_environment, capture_output=True, text=True)
            # Then
            self.assertNotEqual(denied.returncode, 0, denied.stdout + denied.stderr)
            self.assertIn("python -m scripts.test_env", denied.stdout + denied.stderr)
            self.assertNotIn("skipped", (denied.stdout + denied.stderr).lower())
            self.assertEqual(allowed.returncode, 0, allowed.stdout + allowed.stderr)
            self.assertIn("skipped", (allowed.stdout + allowed.stderr).lower())


if __name__ == "__main__":
    unittest.main()
