import contextlib
import io
import os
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
        report.record_unverified("a_localization.lua", Unverified('return["a"]', "未知來源"), changed=False)
        report.record_unverified("b_localization.lua", Unverified("pairs(Breeds)", "無法列舉"), changed=False)
        stderr = io.StringIO()
        with patch.dict(os.environ, {"GITHUB_ACTIONS": "false"}), contextlib.redirect_stderr(stderr):
            report.emit()
        self.assertEqual(stderr.getvalue().splitlines(), [
            "存續驗證摘要：已驗證 3 個欄位；NOT VERIFIED 2 項；失敗 1 項",
            'NOT VERIFIED a_localization.lua return["a"]：未知來源',
            "NOT VERIFIED b_localization.lua pairs(Breeds)：無法列舉",
        ])

    # Scenario：嚴格模式同時遇到一筆新增、一筆未異動的動態項目。
    # Purpose：僅新增項目產生錯誤，兩筆仍列為未驗證。
    def test_UnitT20_strict_only_returns_failure_for_changed_items(self):
        report = LintReport(strict_dynamic=True)
        item = Unverified("key", "動態來源")
        self.assertIsNone(report.record_unverified("a.lua", item, changed=False))
        self.assertEqual(report.record_unverified("a.lua", item, changed=True),
                         "嚴格動態檢查：NOT VERIFIED a.lua key：動態來源")
        self.assertEqual(len(report.unverified), 2)
