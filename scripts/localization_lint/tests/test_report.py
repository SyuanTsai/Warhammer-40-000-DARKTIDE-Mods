import contextlib
import io
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from scripts.localization_lint.report import LintReport, Unverified


class LintReportTests(unittest.TestCase):
    # Scenario：一份報告包含兩筆未驗證、靜態驗證計數及錯誤。
    # Purpose：固定三種結果和逐項診斷的輸出格式。
    def test_UnitT10_summary_formats_all_counters(self):
        report = LintReport()
        report.verified = 3
        report.failed = 1
        report.record_unverified("a_localization.lua", Unverified('return["a"]', "未知來源"))
        report.record_unverified("b_localization.lua", Unverified("pairs(Breeds)", "無法列舉"))
        stderr = io.StringIO()
        with patch.dict(os.environ, {"GITHUB_ACTIONS": "false"}), contextlib.redirect_stderr(stderr):
            report.emit()
        self.assertEqual(stderr.getvalue().splitlines(), [
            "存續驗證摘要：已驗證 3 個欄位；NOT VERIFIED 2 項；失敗 1 項",
            'NOT VERIFIED a_localization.lua return["a"]：未知來源',
            "NOT VERIFIED b_localization.lua pairs(Breeds)：無法列舉",
        ])

    # Scenario：Actions 以 ASCII 編碼接收含繁中的警告。
    # Purpose：無法編碼的字元可替代輸出，且同來源的兩個 key 可以區分。
    def test_UnitT20_actions_annotations_support_non_utf8_stdout(self):
        report = LintReport()
        for key in ("first", "second"):
            report.record_unverified("a_localization.lua", Unverified(key, "動態來源"))
        buffer = io.BytesIO()
        with io.TextIOWrapper(buffer, encoding="ascii", errors="strict") as stdout, \
                patch.dict(os.environ, {"GITHUB_ACTIONS": "true", "GITHUB_STEP_SUMMARY": ""}), \
                contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(io.StringIO()):
            report.emit()
            warnings = buffer.getvalue().decode("ascii").splitlines()
        self.assertEqual(len(warnings), 2)
        self.assertIn("first", warnings[0])
        self.assertIn("second", warnings[1])

    # Scenario：既有步驟摘要以 Markdown 表格結尾，且沒有換行。
    # Purpose：附加結果前先插入空白行，使新表格獨立呈現。
    def test_UnitT30_actions_summary_starts_with_blank_line(self):
        previous = "| 原表格 |\n| --- |\n| 內容 |"
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "step-summary.md"
            path.write_text(previous, encoding="utf-8")
            with patch.dict(os.environ, {"GITHUB_ACTIONS": "true", "GITHUB_STEP_SUMMARY": str(path)}), \
                    contextlib.redirect_stderr(io.StringIO()):
                LintReport().emit()
            self.assertTrue(path.read_text(encoding="utf-8").startswith(previous + "\n\n| 存續驗證結果"))
