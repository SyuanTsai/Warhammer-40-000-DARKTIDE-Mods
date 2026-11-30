import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from scripts.localization_lint import LocalizationSyntaxError, lint_changes
from scripts.localization_lint.runtime import EN, TW, translation_coverage
from scripts.test_env import resolve_luajit


MOD = "Warhammer 40,000 DARKTIDE/mods/Example Mod"
EXISTING = f"{MOD}/existing_localization.lua"
ADDED = f"{MOD}/added_localization.lua"
DELETED = f"{MOD}/deleted_localization.lua"
UNTOUCHED = f"{MOD}/untouched_localization.lua"
LEGACY = 'legacy = {en="Legacy"}'


class TranslationCoverageTests(unittest.TestCase):
    # Scenario：新增或修改的英文有字串、空白與其他型別。
    # Purpose：只要求有可辨識英文的新詞條或英文異動補譯。
    def test_UnitT10_checks_new_and_changed_nonempty_english(self):
        old = {"changed": {EN: ("string", "Before")}, "legacy": {EN: ("string", "Legacy")}}
        new = {
            "blank": {EN: ("string", " \t")},
            "changed": {EN: ("string", "After")},
            "legacy": {EN: ("string", "Legacy"), '["fr"]': ("string", "Ancien")},
            "new": {EN: ("string", "New")},
            "number": {EN: ("number", "42")},
        }
        errors, unverified = translation_coverage(old, new)
        self.assertEqual(errors, [f"{key} 欄位 {TW}：缺少繁中翻譯" for key in ("changed", "new")])
        self.assertEqual(unverified, [])

    # Scenario：新增詞條的繁中欄位可能為空、非字串、複製英文或共用符號。
    # Purpose：只在字串完全相等且含 ASCII 字母時判定為複製英文。
    def test_UnitT20_checks_translation_value_and_exact_ascii_copy(self):
        for english, translation, reason in (
            ("Hello", ("string", ""), "繁中翻譯為空白"),
            ("Hello", ("string", "\t　"), "繁中翻譯為空白"),
            ("Hello", ("number", "42"), "必須是字串"),
            ("Hello", ("string", "Hello"), "繁中與英文完全相同"),
            (" Hello ", ("string", "Hello"), None),
            ("Hello", ("string", "你好"), None),
            ("123 + {0}?!", ("string", "123 + {0}?!"), None),
        ):
            with self.subTest(english=english, translation=translation):
                errors, unverified = translation_coverage({}, {"key": {EN: ("string", english), TW: translation}})
                if reason is None:
                    self.assertEqual(errors, [])
                else:
                    self.assertEqual(len(errors), 1)
                    self.assertIn(reason, errors[0])
                self.assertEqual(unverified, [])

    # Scenario：位置式資料既可能是一般清單，也可能用 [1] 搭配具名繁中欄位。
    # Purpose：有具名繁中欄位時辨識 [1]，其餘位置欄位維持舊檢查。
    def test_UnitT30_requires_named_locale_evidence_for_positional_english(self):
        new = {
            "list": {"[1]": ("string", "First"), "[2]": ("string", "Second")},
            "named": {"[1]": ("string", "First"), TW: ("string", "")},
        }
        self.assertEqual(translation_coverage({}, new), ([f"named 欄位 {TW}：繁中翻譯為空白"], []))

    # Scenario：舊英文為動態欄位，候選版本改用可辨識的字串。
    # Purpose：無法確定英文是否異動時，列出舊來源供查核。
    def test_UnitT40_reports_unverifiable_baseline_english(self):
        old = {"key": {EN: ("proxy", "global.Unknown.label")}}
        new = {"key": {EN: ("string", "New")}}
        errors, unverified = translation_coverage(old, new)
        self.assertEqual(errors, [])
        self.assertEqual(len(unverified), 1)
        self.assertIn(f"key 舊版欄位 {EN}", unverified[0])
        self.assertIn("global.Unknown.label", unverified[0])


class ChangedTranslationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.luajit = resolve_luajit()
        if cls.luajit is None and os.environ.get("DARKTIDE_ALLOW_NO_LUAJIT") == "1":
            raise unittest.SkipTest("已明確允許缺少 LuaJIT（DARKTIDE_ALLOW_NO_LUAJIT=1）")
        if cls.luajit is None:
            raise AssertionError("找不到 LuaJIT，請執行 python -m scripts.test_env 檢查")

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.repo = Path(directory.name)
        self.env = {
            **os.environ,
            "LUAJIT": self.luajit,
            "PYTHONPATH": str(Path(__file__).resolve().parents[3]),
            "PYTHONIOENCODING": "utf-8",
            "GIT_CONFIG_GLOBAL": os.devnull,
            "GIT_CONFIG_NOSYSTEM": "1",
        }
        self.git("init", "--quiet")
        self.git("config", "core.autocrlf", "false")
        self.git("config", "core.excludesFile", os.devnull)
        self.write(EXISTING, LEGACY)
        self.write(DELETED, 'obsolete = {en="Obsolete", ["zh-tw"]="過時"}')
        self.write(UNTOUCHED, 'untouched = {en="Untouched"}')
        self.base = self.commit("基準")

    def git(self, *args, raw=False):
        result = subprocess.check_output(["git", *args], cwd=self.repo, env=self.env)
        return result if raw else result.decode("utf-8")

    def write(self, path, *entries):
        file = self.repo / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(('return {\n' + ',\n'.join(entries) + '\n}\n').encode("utf-8"))

    def commit(self, message):
        self.git("add", "--all")
        self.git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                 "commit", "--quiet", "-m", message)
        return self.git("rev-parse", "HEAD").strip()

    def run_diff(self, head):
        return subprocess.run(
            [sys.executable, "-m", "scripts.localization_lint", "--diff", self.base, head],
            cwd=self.repo, env=self.env, capture_output=True, encoding="utf-8", timeout=60,
        )

    def assert_diff_rejected(self, *lines):
        head = self.commit("候選版本")
        with self.assertRaises(LocalizationSyntaxError) as context:
            lint_changes(self.git, self.base, head)
        self.assertEqual(str(context.exception).splitlines(), list(lines))
        result = self.run_diff(head)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(result.stderr.splitlines(), list(lines))

    # Scenario：PR 新增一個含兩筆純英文詞條的檔案。
    # Purpose：直接呼叫與 CI 指令都回報每筆新詞條的檔案、key 與缺譯原因。
    def test_InterT10_diff_rejects_new_file_without_translations(self):
        self.write(ADDED, 'first = {en="First"}', 'second = {en="Second"}')
        self.assert_diff_rejected(
            f'{ADDED}: return["first"] 欄位 ["zh-tw"]：缺少繁中翻譯',
            f'{ADDED}: return["second"] 欄位 ["zh-tw"]：缺少繁中翻譯',
        )

    # Scenario：PR 在既有檔案新增純英文詞條，並保留原有缺譯詞條。
    # Purpose：只回報新增的 key。
    def test_InterT20_diff_rejects_new_key_without_translation(self):
        self.write(EXISTING, LEGACY, 'new_key = {en="New key"}')
        self.assert_diff_rejected(f'{EXISTING}: return["new_key"] 欄位 ["zh-tw"]：缺少繁中翻譯')

    # Scenario：PR 修改既有缺譯詞條的英文。
    # Purpose：英文內容更新時要求補上繁中。
    def test_InterT30_diff_rejects_changed_english_without_translation(self):
        self.write(EXISTING, 'legacy = {en="Updated"}')
        self.assert_diff_rejected(f'{EXISTING}: return["legacy"] 欄位 ["zh-tw"]：缺少繁中翻譯')

    # Scenario：候選檔案只有空字串與全空白的繁中。
    # Purpose：兩種空白內容都會讓 CI 失敗。
    def test_InterT35_diff_rejects_empty_translations(self):
        self.write(ADDED, 'empty = {en="Empty", ["zh-tw"]=""}',
                   'whitespace = {en="Whitespace", ["zh-tw"]="　 "}')
        self.assert_diff_rejected(
            f'{ADDED}: return["empty"] 欄位 ["zh-tw"]：繁中翻譯為空白',
            f'{ADDED}: return["whitespace"] 欄位 ["zh-tw"]：繁中翻譯為空白',
        )

    # Scenario：同一 PR 含空白、非字串與英文原文等無效繁中。
    # Purpose：型別錯誤後仍繼續檢查，跨檔案逐筆彙整原因。
    def test_InterT40_diff_aggregates_unusable_translations(self):
        self.write(ADDED, 'empty = {en="Empty", ["zh-tw"]=""}',
                   'whitespace = {en="Whitespace", ["zh-tw"]="　 "}',
                   'invalid_boolean = {en="Boolean", ["zh-tw"]=false}',
                   'invalid_table = {en="Table", ["zh-tw"]={}}')
        self.write(EXISTING, LEGACY, 'copied = {en="Copied", ["zh-tw"]="Copied"}')
        self.assert_diff_rejected(
            f'{ADDED}: return["empty"] 欄位 ["zh-tw"]：繁中翻譯為空白',
            f'{ADDED}: return["invalid_boolean"] 欄位 ["zh-tw"] 必須是字串',
            f'{ADDED}: return["invalid_table"] 欄位 ["zh-tw"] 必須是字串',
            f'{ADDED}: return["whitespace"] 欄位 ["zh-tw"]：繁中翻譯為空白',
            f'{EXISTING}: return["copied"] 欄位 ["zh-tw"]：繁中與英文完全相同',
        )

    # Scenario：新增詞條的唯一問題是繁中照抄英文。
    # Purpose：即使欄位已有非空字串，CI 仍會阻擋。
    def test_InterT45_diff_rejects_exact_english_copy(self):
        self.write(EXISTING, LEGACY, 'copied = {en="Copied", ["zh-tw"]="Copied"}')
        self.assert_diff_rejected(f'{EXISTING}: return["copied"] 欄位 ["zh-tw"]：繁中與英文完全相同')

    # Scenario：新檔案與新增 key 均有翻譯，既有詞條未改英文，另一檔案刪除。
    # Purpose：CI 接受新譯文、原有缺譯與檔案刪除。
    def test_InterT50_diff_accepts_translated_entries_and_legacy_gaps(self):
        self.write(ADDED, 'first = {en="First", ["zh-tw"]="第一"}',
                   'second = {en="Second", ["zh-tw"]="第二"}')
        self.write(EXISTING, 'legacy = {en="Legacy", fr="Ancien"}',
                   'new_key = {en="New key", ["zh-tw"]="新詞條"}')
        (self.repo / DELETED).unlink()
        head = self.commit("完整翻譯")
        lint_changes(self.git, self.base, head)
        result = self.run_diff(head)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, "")

    # Scenario：新增詞條的英文或繁中來自遊戲動態 API。
    # Purpose：CI 在 stderr 列出未驗證欄位與來源，讓這些欄位通過。
    def test_InterT60_diff_reports_proxies_without_failing(self):
        self.write(ADDED, 'english = {en=Unknown.english}',
                   'translation = {en="Translate", ["zh-tw"]=Unknown.translation}')
        result = self.run_diff(self.commit("動態詞條"))
        self.assertEqual(result.returncode, 0, result.stderr)
        for key, field in (("english", "en"), ("translation", "zh-tw")):
            with self.subTest(key=key):
                self.assertIn(f'{ADDED}: NOT VERIFIED：return["{key}"] 欄位 ["{field}"]', result.stderr)
                self.assertIn(f"來源：global.Unknown.{key}", result.stderr)

    # Scenario：暫存區的新增 key 缺譯，工作目錄已補譯。
    # Purpose：以暫存區內容為準，阻擋仍缺譯的版本。
    def test_InterT70_index_rejects_untranslated_staged_entry(self):
        self.write(EXISTING, LEGACY, 'new_key = {en="New key"}')
        self.git("add", "--", EXISTING)
        self.write(EXISTING, LEGACY, 'new_key = {en="New key", ["zh-tw"]="新詞條"}')
        with self.assertRaises(LocalizationSyntaxError) as context:
            lint_changes(self.git, self.base)
        self.assertEqual(str(context.exception),
                         f'{EXISTING}: return["new_key"] 欄位 ["zh-tw"]：缺少繁中翻譯')

    # Scenario：暫存區的新檔案有譯文，工作目錄移除譯文。
    # Purpose：接受暫存區有完整翻譯的版本。
    def test_InterT80_index_accepts_translated_staged_file(self):
        self.write(ADDED, 'new_key = {en="New key", ["zh-tw"]="新詞條"}')
        self.git("add", "--", ADDED)
        self.write(ADDED, 'new_key = {en="New key"}')
        lint_changes(self.git, self.base)
