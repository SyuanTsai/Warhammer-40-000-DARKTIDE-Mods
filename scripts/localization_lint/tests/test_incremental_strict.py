"""SYP-736：增量 strict 只擋 PR 新增的無法驗證寫法，base 集合在 merge-base 上即時算出。"""

import subprocess
import sys
import unittest

from scripts.localization_lint import LocalizationSyntaxError, lint_changes
from scripts.localization_lint.report import LintReport, Unverified
from scripts.localization_lint.runtime import dynamic_diagnostics, load_localization
from scripts.localization_lint.tests import test_coverage


EXISTING = test_coverage.EXISTING


NEW_MOD = "Warhammer 40,000 DARKTIDE/mods/New Mod/new_localization.lua"
STATIC = 'static = {en="Static", ["zh-tw"]="靜態"}'
DYNAMIC = 'dynamic = {en=Unknown.label, ["zh-tw"]="動態"}'
LOOP = "for k in pairs(Unknown.list) do t[k] = {en = k} end"


def generator(*statements):
    return ("local t = {}\n" + "\n".join(statements) + "\nreturn t\n").encode("utf-8")


class IncrementalStrictTests(unittest.TestCase):
    # 共用 ChangedTranslationTests 的暫存 repo 夾具，但不在本模組綁定該類別，以免重跑它的測試。
    setUpClass = test_coverage.ChangedTranslationTests.__dict__["setUpClass"]
    setUp = test_coverage.ChangedTranslationTests.setUp
    git = test_coverage.ChangedTranslationTests.git
    write = test_coverage.ChangedTranslationTests.write
    commit = test_coverage.ChangedTranslationTests.commit
    run_diff = test_coverage.ChangedTranslationTests.run_diff

    def write_raw(self, path, source):
        file = self.repo / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(source)

    def lint(self, head, **options):
        report = LintReport(strict_new_dynamic=True, **options)
        try:
            lint_changes(self.git, self.base, head, report=report)
        except LocalizationSyntaxError as error:
            return report, str(error)
        return report, None

    def assert_new_rejected(self, head, subject):
        report, error = self.lint(head)
        self.assertIsNotNone(error, "新增的無法驗證寫法必須失敗")
        self.assertIn("嚴格動態檢查（新增的無法驗證寫法）", error)
        self.assertIn(subject, error)
        self.assertGreater(report.failed, 0)

    # Scenario: The PR adds a new dynamic field next to existing static entries.
    # Purpose: A new unverifiable construct fails, even though full strict is not enabled.
    def test_InterT736a_new_dynamic_entry_fails(self):
        self.write(EXISTING, STATIC)
        self.base = self.commit("static baseline")
        self.write(EXISTING, STATIC, DYNAMIC)
        self.assert_new_rejected(self.commit("add dynamic"), 'return["dynamic"] 欄位 ["en"]')

    # Scenario: The base already has one proxy-driven loop and the PR adds an identical second one.
    # Purpose: Identity is compared as a multiset, so a duplicate of an existing construct is still new.
    def test_InterT736b_duplicate_of_existing_construct_fails(self):
        self.write_raw(EXISTING, generator(LOOP))
        self.base = self.commit("one loop")
        self.write_raw(EXISTING, generator(LOOP, LOOP))
        self.assert_new_rejected(self.commit("second identical loop"), "pairs(")

    # Scenario: An existing dynamic field keeps its key but its expression changes.
    # Purpose: The normalized expression is part of the identity, so a rewrite counts as new.
    def test_InterT736c_rewritten_expression_fails(self):
        self.write(EXISTING, DYNAMIC)
        self.base = self.commit("dynamic baseline")
        self.write(EXISTING, 'dynamic = {en=Unknown.other_label, ["zh-tw"]="動態"}')
        self.assert_new_rejected(self.commit("rewrite expression"), "Unknown.other_label")

    # Scenario: A new MOD file has no base at all.
    # Purpose: Every unverifiable item in a new file is new; the mode equals full strict there.
    def test_InterT736d_new_mod_is_full_strict(self):
        self.write(NEW_MOD, DYNAMIC)
        self.assert_new_rejected(self.commit("new mod"), 'return["dynamic"] 欄位 ["en"]')

    # Scenario: The PR only shifts existing dynamic entries and a loop to other lines.
    # Purpose: Line numbers are not part of the identity, so moved items stay existing and pass.
    def test_InterT736e_line_shift_only_passes(self):
        self.write_raw(EXISTING, generator(LOOP, "t.dynamic = {en = Unknown.label}"))
        self.base = self.commit("loop baseline")
        self.write_raw(EXISTING, generator("", "", "t.static = {en = \"Static\", [\"zh-tw\"] = \"靜態\"}",
                                           LOOP, "", "t.dynamic = {en = Unknown.label}"))
        report, error = self.lint(self.commit("shift lines"))
        self.assertIsNone(error)
        self.assertEqual(report.failed, 0)
        self.assertTrue(report.unverified, "既有項目仍要顯示為 NOT VERIFIED")

    # Scenario: The base cannot be computed: no merge-base, or the base file itself fails to load.
    # Purpose: Fail closed; never treat "no baseline" as "nothing new".
    def test_InterT736f_missing_baseline_fails_closed(self):
        self.write(EXISTING, DYNAMIC)
        self.base = self.commit("dynamic baseline")
        self.git("checkout", "--quiet", "--orphan", "unrelated")
        self.write(EXISTING, DYNAMIC)
        unrelated = self.commit("unrelated history")
        with self.subTest("no merge-base"):
            result = self.run_diff(unrelated, "--strict-new-dynamic")
            self.assertEqual(result.returncode, 1, result.stderr)
        with self.subTest("baseline unavailable"):
            report = LintReport(strict_new_dynamic=True)
            item = Unverified('return["dynamic"] 欄位 ["en"]', "動態內容無法驗證；來源：Unknown.label")
            report.record_baseline(EXISTING, None)
            report.record_unverified(EXISTING, item)
            self.assertEqual(len(report.strict_errors()), 1)
            self.assertEqual(report.failed, 1)
        with self.subTest("baseline never recorded"):
            report = LintReport(strict_new_dynamic=True)
            report.record_unverified(EXISTING, item)
            self.assertEqual(len(report.strict_errors()), 1)

    # Scenario: The PR edits the zh-TW of an entry whose EN is already dynamic in the base.
    # Purpose: Touching existing unverifiable items passes, but the summary lists them for review.
    def test_InterT736g_touched_existing_item_passes_and_is_listed(self):
        self.write(EXISTING, STATIC, DYNAMIC)
        self.base = self.commit("dynamic baseline")
        self.write(EXISTING, STATIC, 'dynamic = {en=Unknown.label, ["zh-tw"]="動態修正"}')
        head = self.commit("fix existing dynamic translation")
        report, error = self.lint(head)
        self.assertIsNone(error)
        self.assertEqual(report.failed, 0)
        self.assertEqual([item.subject for _, item in report.touched], ['return["dynamic"] 欄位 ["en"]'])
        result = self.run_diff(head, "--strict-new-dynamic")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("本 PR 觸及 1 個無法驗證的既有項目，需人工核對", result.stderr)

    # Scenario: The PR replaces an existing dynamic EN with a static string and keeps the zh-TW.
    # Purpose: The comparison-only "old field" diagnostic describes base content, so removing dynamic
    # code passes (Codex 4929733083).
    def test_InterT736k_replacing_dynamic_value_with_static_passes(self):
        self.write(EXISTING, DYNAMIC)
        self.base = self.commit("dynamic baseline")
        self.write(EXISTING, 'dynamic = {en="Label", ["zh-tw"]="動態"}')
        head = self.commit("make it static")
        report, error = self.lint(head)
        self.assertIsNone(error)
        self.assertEqual(report.failed, 0)
        self.assertTrue(any(" 舊版欄位 " in item.subject for _, item in report.unverified),
                        "the old dynamic field must still be shown as NOT VERIFIED")
        self.assertEqual(self.run_diff(head, "--strict-new-dynamic").returncode, 0)

    # Scenario: Full strict is requested together with the incremental flag, or through the environment.
    # Purpose: The incremental mode never loosens full strict.
    def test_InterT736h_full_strict_wins(self):
        self.write(EXISTING, DYNAMIC)
        self.base = self.commit("dynamic baseline")
        self.write(EXISTING, STATIC, DYNAMIC)
        head = self.commit("unrelated static change")
        report, error = self.lint(head)
        self.assertIsNone(error)
        report, error = self.lint(head, strict_dynamic=True)
        self.assertIsNotNone(error)
        self.assertIn("嚴格動態檢查：", error)

    # Scenario: The incremental flag is used without a PR range.
    # Purpose: It needs a merge-base, so the CLI refuses to run rather than silently use full lint.
    def test_InterT736i_requires_diff(self):
        result = self.run_diff(self.base, "--strict-new-dynamic")
        self.assertEqual(result.returncode, 0, result.stderr)
        result = subprocess.run([sys.executable, "-m", "scripts.localization_lint", "--strict-new-dynamic", EXISTING],
                                cwd=self.repo, env=self.env, capture_output=True, encoding="utf-8", timeout=60)
        self.assertEqual(result.returncode, 2)
        self.assertIn("--strict-new-dynamic requires --diff", result.stderr)

    # Scenario: A generator keeps the last table of a pairs() loop in a local, over many string keys.
    # Purpose: The sandbox iterates in a fixed order, so separate LuaJIT processes give the same
    # diagnostics; otherwise base and head sets differ at random and incremental strict fails falsely.
    def test_InterT736j_diagnostics_are_reproducible_across_processes(self):
        groups = ",\n".join(f'g{index:02d} = {{k{index:02d} = {{en = Unknown.c{index:02d}, ["zh-tw"] = "譯"}}}}' for index in range(40))
        source = (f"local raw = {{\n{groups}\n}}\nlocal t = {{}}\n"
                  "for group, entries in pairs(raw) do t[group] = {en = \"Group\"} end\nreturn t\n").encode("utf-8")
        results = {tuple(sorted((item.subject, item.reason) for item in dynamic_diagnostics(load_localization(source))))
                   for _ in range(12)}
        self.assertEqual(len(results), 1, f"{len(results)} different diagnostic sets")
