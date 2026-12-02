import contextlib
import io
import os
import re
from codecs import BOM_UTF8
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import ANY, Mock, patch

from scripts.localization_lint import lint_changes, lint_paths
from scripts.test_env import resolve_luajit
from scripts.localization_lint.__main__ import main


class LocalizationLintTests(unittest.TestCase):
    # Scenario: Git diff 沒有傳入任何檔案。
    # Purpose: 清單為空時成功，無須啟動 Lua 解析器。
    def test_UnitT01_empty_input_succeeds(self):
        # Given
        paths = []
        stderr = io.StringIO()
        # When
        with contextlib.redirect_stderr(stderr):
            status = main(paths)
        # Then
        self.assertEqual(status, 0)
        self.assertEqual(stderr.getvalue(), "存續驗證摘要：已驗證 0 個欄位；NOT VERIFIED 0 項；失敗 0 項\n")

    # Scenario: 輸入清單有其他 Lua 檔、文字檔與副檔名相近的檔案。
    # Purpose: 確認只讀取指定後綴的檔案。
    def test_UnitT02_ignores_other_files(self):
        # Given
        read = Mock()
        # When
        lint_paths(["mod.lua", "mod-localization.lua", "mod_localization.lua.bak"], read=read)
        # Then
        read.assert_not_called()

    def test_UnitT021_compile_timeout_counts_previous_failures(self):
        paths = ["first_localization.lua", "second_localization.lua", "timeout_localization.lua"]
        syntax_error = subprocess.CompletedProcess([], 1, stderr=b"stdin:1: unexpected symbol")
        timeout = subprocess.TimeoutExpired("luajit", 10)
        stderr = io.StringIO()
        with patch("scripts.localization_lint.resolve_luajit", return_value="luajit"), \
                patch("scripts.localization_lint.subprocess.run", side_effect=[syntax_error, syntax_error, timeout]), \
                patch("scripts.localization_lint.Path.read_bytes", return_value=b"return {}"), \
                contextlib.redirect_stderr(stderr):
            self.assertEqual(main(paths), 1)
        for path in paths:
            self.assertIn(path, stderr.getvalue())
        self.assertIn("無法執行 LuaJIT", stderr.getvalue())
        self.assertIn("NOT VERIFIED 0 項；失敗 3 項", stderr.getvalue())

    def test_UnitT031_defer_requires_missing_translation_request_collector(self):
        git = Mock()
        with self.assertRaisesRegex(ValueError, "missing_translation_requests"):
            lint_changes(git, "base", defer_missing_translation_errors=True)
        git.assert_not_called()

    # Scenario: Git 變更清單使用 NUL 分隔，且 MOD 目錄含空白。
    # Purpose: 完整傳遞路徑至檢查器。
    def test_UnitT03_reads_nul_separated_paths(self):
        # Given
        path = "Warhammer 40,000 DARKTIDE/mods/My Mod/example_localization.lua"
        git = Mock(side_effect=[f"A\0{path}\0".encode("utf-8"), path.encode("utf-8") + b"\0",
                               "merge-base", b"return {}"])
        with patch("scripts.localization_lint._lint_paths") as lint:
            # When
            lint_changes(git, "base", "head")
            paths, = lint.call_args.args
            content = lint.call_args.kwargs["read"](next(iter(paths)))
        # Then
        self.assertEqual(list(paths), [path])
        lint.assert_called_once_with(paths, read=ANY, mood_types=None, read_baseline=ANY, english_ok={}, report=ANY,
                                     unchanged_renames=set(), localized_source_keys_by_path=None,
                                     missing_translation_requests=None, defer_missing_translation_errors=False)
        self.assertEqual(content, b"return {}")
        self.assertIn("base...head", git.call_args_list[0].args)
        git.assert_called_with("cat-file", "blob", f"head:{path}", raw=True)

    # Scenario：Git 的變更和快照清單夾帶非 UTF-8 的非 localization 路徑。
    # Purpose：以位元組解析完整的 NUL 記錄，仍檢查其中的 localization。
    def test_UnitT04_ignores_non_utf8_unrelated_git_paths(self):
        path = "Warhammer 40,000 DARKTIDE/mods/模組/example_localization.lua"
        encoded = path.encode("utf-8")
        unrelated = b"Warhammer 40,000 DARKTIDE/mods/other/no-utf8-\xff.txt"
        changes = b"R100\0old-\xff.txt\0" + unrelated + b"\0A\0" + encoded + b"\0"
        snapshot = unrelated + b"\0" + encoded + b"\0"

        def git(command, *args, raw=False):
            result = {"diff": changes, "ls-tree": snapshot, "ls-files": snapshot,
                      "merge-base": b"merge-base\n"}[command]
            return result if raw else result.decode("utf-8")

        for head in ("head", None):
            with self.subTest(head=head), patch("scripts.localization_lint._lint_paths") as lint:
                lint_changes(git, "base", head)
                self.assertEqual(list(lint.call_args.args[0]), [path])

    # Scenario：既有 Git 呼叫端只接受位置參數，並提供文字清單。
    # Purpose：保留 NUL 分隔清單的相容性，讓既有呼叫端可繼續篩選路徑。
    def test_UnitT05_accepts_legacy_git_text_list_callback(self):
        path = "Warhammer 40,000 DARKTIDE/mods/模組/example_localization.lua"

        def git(command, *args):
            return {"diff": f"A\0{path}\0", "ls-files": f"{path}\0"}[command]

        with patch("scripts.localization_lint._lint_paths") as lint:
            lint_changes(git, "base")
        self.assertEqual(list(lint.call_args.args[0]), [path])

    # Scenario: 自動更新從 index 移除既有的 localization 檔案。
    # Purpose: 已刪除檔案與非 localization 變更都不送進解析器。
    def test_InterT01_index_excludes_deleted_files(self):
        # Given
        with tempfile.TemporaryDirectory() as directory:
            def git(*args, raw=False):
                result = subprocess.check_output(["git", *args], cwd=directory)
                return result if raw else result.decode().strip()

            git("init", "--quiet")
            path = "Warhammer 40,000 DARKTIDE/mods/My Mod/example_localization.lua"
            old = Path(directory, path)
            old.parent.mkdir(parents=True)
            old.write_bytes(b"return {\n")
            git("add", "--", path)
            base = git("write-tree")
            old.unlink()
            old.with_name("example.lua").write_bytes(b"return {\n")
            git("add", "-A")
            tracked = Mock(side_effect=git)
            # When
            lint_changes(tracked, base)
            # Then
            self.assertTrue(all(call.args[0] != "cat-file" for call in tracked.call_args_list))


class LuaParserTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # Given
        luajit = resolve_luajit()
        # When / Then
        if luajit is None and os.environ.get("DARKTIDE_ALLOW_NO_LUAJIT") == "1":
            raise unittest.SkipTest(
                "已明確允許缺少 LuaJIT（DARKTIDE_ALLOW_NO_LUAJIT=1）"
            )
        if luajit is None:
            raise AssertionError("找不到 LuaJIT，請執行 python -m scripts.test_env 檢查")

    # Scenario: localization 檔第二行含語法錯誤。
    # Purpose: CLI 失敗且診斷指出檔案及行號。
    def test_InterT02_reports_filename_and_line(self):
        # Given
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory, "example_localization.lua")
            path.write_bytes(b"return {\n  label = ,\n}\n")
            stderr = io.StringIO()
            # When
            with contextlib.redirect_stderr(stderr):
                status = main([str(path)])
            # Then
            self.assertEqual(status, 1)
            self.assertRegex(stderr.getvalue(), rf"^{re.escape(str(path))}:2: .+")

    # Scenario: localization 雖有合法語法，執行時卻發生錯誤。
    # Purpose: 新增的受控載入必須阻擋執行期錯誤。
    def test_InterT03_runtime_error_is_blocked(self):
        # Given
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory, "example_localization.lua")
            path.write_text('error("test")\nreturn { en = "Start", ["zh-cn"] = "启动" }\n',
                            encoding="utf-8")
            # When
            with contextlib.redirect_stderr(io.StringIO()):
                status = main([str(path)])
            # Then
            self.assertEqual(status, 1)

    def test_InterT04_accepts_utf8_bom(self):
        lint_paths(["bom_localization.lua"], read=lambda _: BOM_UTF8 + b"return {}\n")

    def test_InterT05_accepts_hex_escape(self):
        lint_paths(["escape_localization.lua"], read=lambda _: rb'return { en = "\x41" }')
