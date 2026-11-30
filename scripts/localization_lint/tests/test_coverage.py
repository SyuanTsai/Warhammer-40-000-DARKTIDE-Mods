import json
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
ALLOWLIST = "scripts/localization_lint/english_ok.json"
FIXTURES = Path(__file__).with_name("fixtures")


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
        self.assertEqual(len(unverified), 2)
        for line, key in zip(unverified, ("blank", "number")):
            self.assertTrue(line.startswith(f"NOT CHECKED：{key}"), line)

    # Scenario：新增詞條的繁中欄位可能為空、非字串、複製英文或共用符號。
    # Purpose：只在字串完全相等且含 ASCII 字母時判定為複製英文。
    def test_UnitT20_checks_translation_value_and_exact_ascii_copy(self):
        for english, translation, reason in (
            ("Hello", ("string", ""), "繁中翻譯為空白"),
            ("Hello", ("string", "\t　"), "繁中翻譯為空白"),
            ("Hello", ("number", "42"), "必須是字串"),
            ("Hello", ("string", "Hello"), "繁中與英文完全相同"),
            (" Hello ", ("string", "Hello\t"), "繁中與英文完全相同"),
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

    # Scenario：新增位置式詞條，部分詞條同時提供具名繁中欄位。
    # Purpose：阻擋繁中欄位不明的新詞條，保留同名舊詞條的豁免。
    def test_UnitT30_requires_named_locale_evidence_for_positional_english(self):
        new = {
            "list": {"[1]": ("string", "First"), "[2]": ("string", "Second")},
            "single": {"[1]": ("string", "First")},
            "named": {"[1]": ("string", "First"), TW: ("string", "")},
        }
        self.assertEqual(translation_coverage({}, new), ([
            "list：無法判定繁中欄位（位置式）",
            f"named 欄位 {TW}：繁中翻譯為空白",
            "single：無法判定繁中欄位（位置式）",
        ], []))
        self.assertEqual(translation_coverage({"list": new["list"]}, {"list": new["list"]}), ([], []))

    # Scenario：既有位置式詞條變更英文，並可能提供具名繁中。
    # Purpose：異動需要可用的繁中，英文原樣保留時仍可沿用缺譯。
    def test_UnitT31_checks_changed_positional_english(self):
        before = {"item": {"[1]": ("string", "Before")}}
        for english, translation, expected in (
            ("Before", {}, []),
            ("After", {}, ["item：無法判定繁中欄位（位置式）"]),
            ("After", {TW: ("string", "之後")}, []),
            ("After", {TW: ("string", "After")}, [f"item 欄位 {TW}：繁中與英文完全相同"]),
        ):
            with self.subTest(english=english, translation=translation):
                after = {"item": {"[1]": ("string", english), **translation}}
                self.assertEqual(translation_coverage(before, after), (expected, []))

    # Scenario：繁中與英文相同，字母只存在於格式佔位符或標記。
    # Purpose：允許共用格式，仍拒絕含可見英文字母的原文。
    def test_UnitT35_ignores_letters_inside_format_tokens(self):
        for text in ("%d %s %02d %.2f", "{count} / {0}", "{#color(255, 0, 0)}{count}{#reset()}"):
            with self.subTest(text=text):
                fields = {EN: ("string", text), TW: ("string", text)}
                self.assertEqual(translation_coverage({}, {"key": fields}), ([], []))
        for text in ("Count: {count}", "{#color(1,2,3)}Alpha", "%%d"):
            with self.subTest(text=text):
                fields = {EN: ("string", text), TW: ("string", text)}
                errors, _ = translation_coverage({}, {"key": fields})
                self.assertEqual(errors, [f"key 欄位 {TW}：繁中與英文完全相同"])

    # Scenario：舊英文為動態欄位，候選版本改用可辨識的字串。
    # Purpose：無法確定英文是否異動時，列出舊來源供查核。
    def test_UnitT40_reports_unverifiable_baseline_english(self):
        old = {"key": {EN: ("proxy", "global.Unknown.label")}}
        new = {"key": {EN: ("string", "New")}}
        errors, unverified = translation_coverage(old, new)
        self.assertEqual(errors, [])
        self.assertEqual(len(unverified), 1)
        self.assertTrue(unverified[0].startswith(f"NOT VERIFIED：key 舊版欄位 {EN}"))
        self.assertIn("global.Unknown.label", unverified[0])

    # Scenario：新增詞條的繁中值只含不可見字元，或同時含可見文字。
    # Purpose：辨識格式、控制、分隔、組合字元及空白填充字元。
    def test_UnitT50_rejects_invisible_only_translation(self):
        for text in ("\u00ad", "\x00\x07", "\u00a0", "\u2028", "\u2029", "\u0301",
                     "\u2800", "\u3164", "\ufeff", *map(chr, range(0x200B, 0x2010)),
                     "\u2060", " \u0301\u2800\u200b", "\u115f", "\u1160", "\uffa0",
                     "\u2065", "\ufff8", "\U000e0fff"):
            with self.subTest(text=text):
                fields = {EN: ("string", "Alpha"), TW: ("string", text)}
                errors, _ = translation_coverage({}, {"key": fields})
                self.assertEqual(errors, [f"key 欄位 {TW}：繁中翻譯為空白"])
        fields = {EN: ("string", "Alpha"), TW: ("string", "\u200b譯\u0301")}
        self.assertEqual(translation_coverage({}, {"key": fields}), ([], []))

    # Scenario：英文原文加入不可見字元，或加入會改變字形的重音符號。
    # Purpose：判定英文原文時略過不可見格式，但保留會改變文字的字元。
    def test_UnitT51_strips_invisible_formatting_from_english_copy(self):
        for english, translation, is_copy in (
            ("Item", "Item\u200b", True),
            ("I\u2065tem", "\u115fItem\uffa0", True),
            ("Item", "I\u0000tem", True),
            ("Item name", "Item\nname", False),
            ("Item", "Ite\u0301m", False),
        ):
            with self.subTest(english=english, translation=translation):
                fields = {EN: ("string", english), TW: ("string", translation)}
                expected = [f"key 欄位 {TW}：繁中與英文完全相同"] if is_copy else []
                self.assertEqual(translation_coverage({}, {"key": fields}), (expected, []))

    # Scenario：舊詞條英文不變，原有的繁中被替換成不可見字元。
    # Purpose：英文未異動的豁免仍保留，新增的無效繁中會被拒絕。
    def test_UnitT55_rejects_new_invisible_value_for_unchanged_english(self):
        old = {"key": {EN: ("string", "Alpha"), TW: ("string", "舊譯")}}
        new = {"key": {EN: ("string", "Alpha "), TW: ("string", "\u200b")}}
        self.assertEqual(translation_coverage(old, new), ([f"key 欄位 {TW}：繁中翻譯為空白"], []))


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

    def write(self, path, *entries, newline="\n"):
        file = self.repo / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(newline.join(("return {", ("," + newline).join(entries), "}", "")).encode("utf-8"))

    def write_allowlist(self, entries, *, version=1):
        file = self.repo / ALLOWLIST
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(json.dumps({"schemaVersion": version, "entries": entries}), encoding="utf-8")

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

    # Scenario：新檔案從本機輔助表迴圈產生已有翻譯的回傳詞條。
    # Purpose：覆蓋率只檢查回傳值中可達的詞條。
    def test_InterT51_diff_accepts_generated_translations_with_local_ids(self):
        (self.repo / ADDED).write_text(
            'local ids = {"item"}\n'
            'local entries = {}\n'
            'for _, id in ipairs(ids) do\n'
            '    entries[id] = {en="Item", ["zh-tw"]="物品"}\n'
            'end\n'
            'return entries\n',
            encoding="utf-8",
        )
        result = self.run_diff(self.commit("新增迴圈生成的詞條"))
        self.assertEqual((result.returncode, result.stderr), (0, ""))

    # Scenario：將 debuff_indicator 的實際 localization 當成全新檔案。
    # Purpose：options 等本機輔助表可參與產生詞條而不會被要求翻譯。
    def test_InterT52_diff_checks_only_returned_debuff_indicator_entries(self):
        (self.repo / ADDED).write_bytes((FIXTURES / "debuff_indicator_localization.lua").read_bytes())
        result = self.run_diff(self.commit("新增 debuff_indicator 樣本"))
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertNotIn('local["options"]', result.stderr)
        self.assertIn(f'{ADDED}: return["stagger"] 欄位 ["zh-tw"]：缺少繁中翻譯', result.stderr)
        self.assertTrue(all(line.startswith(f'{ADDED}: return[') for line in result.stderr.splitlines()))

    # Scenario：巢狀群組內以 en 作為詞條名稱。
    # Purpose：依巢狀表格的形狀找到英文欄位並檢查譯文。
    def test_InterT53_diff_checks_nested_entry_named_en(self):
        self.write(ADDED, 'group = {en={en="English"}}')
        self.assert_diff_rejected(f'{ADDED}: return["group"]["en"] 欄位 ["zh-tw"]：缺少繁中翻譯')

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

    # Scenario：三行舊檔改名，舊列加上逗號並接上一筆新列，Git 無法辨識改名。
    # Purpose：PR 和 index 都透過 key 配對，只要求新列有翻譯。
    def test_InterT81_low_similarity_rename_uses_key_overlap(self):
        self.assertEqual(len((self.repo / EXISTING).read_bytes().splitlines()), 3)
        (self.repo / EXISTING).unlink()
        self.write(ADDED, LEGACY, 'new_entry = {en="A newly added row", ["zh-tw"]="新加的詞條"}')
        self.git("add", "--all")
        status = self.git("diff", "--cached", "--name-status", "-M20%", self.base).splitlines()
        self.assertFalse(any(line.startswith("R") for line in status), status)
        lint_changes(self.git, self.base)
        result = self.run_diff(self.commit("改名並加入已翻譯的詞條"))
        self.assertEqual((result.returncode, result.stderr), (0, ""))

        self.write(ADDED, LEGACY, 'new_entry = {en="A newly added row still requiring translation"}')
        self.git("add", "--all")
        expected = f'{ADDED}: return["new_entry"] 欄位 ["zh-tw"]：缺少繁中翻譯'
        with self.assertRaises(LocalizationSyntaxError) as context:
            lint_changes(self.git, self.base)
        self.assertEqual(str(context.exception), expected)
        self.assert_diff_rejected(expected)

    # Scenario：新檔移到不同父目錄並改名，只有 Git 的較低門檻能配對。
    # Purpose：PR 和 index 都採用 20% 的改名門檻。
    def test_InterT82_uses_lower_git_rename_threshold(self):
        moved = ADDED.replace("Example Mod", "Renamed Mod")
        (self.repo / EXISTING).unlink()
        self.write(moved, 'new_entry = {en="Newly added English label", ["zh-tw"]="新詞條"}', LEGACY)
        self.git("add", "--all")
        for threshold, found in (("-M50%", False), ("-M20%", True)):
            status = self.git("diff", "--cached", "--name-status", threshold, self.base).splitlines()
            self.assertEqual(any(line.startswith("R") for line in status), found, status)
        lint_changes(self.git, self.base)
        result = self.run_diff(self.commit("跨目錄改名並新增譯文"))
        self.assertEqual((result.returncode, result.stderr), (0, ""))

    # Scenario：兩個被刪除的檔案都與同一新檔的路徑及 key 相符。
    # Purpose：配對歧義時拒絕變更，並指出所有相關來源與目的檔案。
    def test_InterT83_rejects_ambiguous_rename_key_overlaps(self):
        self.write(DELETED, LEGACY)
        self.base = self.commit("建立兩筆重複的基準")
        for path in (EXISTING, DELETED):
            (self.repo / path).unlink()
        self.write(ADDED, LEGACY, 'new_entry = {en="A newly added row", ["zh-tw"]="新加的詞條"}')
        result = self.run_diff(self.commit("加入有兩個可能基準的檔案"))
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("改名配對不明確", result.stderr)
        for path in (ADDED, DELETED, EXISTING):
            self.assertIn(path, result.stderr)

    # Scenario：跨目錄移動同檔名檔案時，候選版本先保留一半舊 key，再少留一個。
    # Purpose：以舊檔的 key 數量計算門檻，恰好一半可配對，低於一半按新檔檢查。
    def test_InterT84_rename_by_file_stem_requires_half_of_old_keys(self):
        self.write(EXISTING, LEGACY, 'second = {en="Second"}',
                   'third = {en="Third"}', 'fourth = {en="Fourth"}')
        self.base = self.commit("建立四筆舊詞條")
        (self.repo / EXISTING).unlink()
        moved = EXISTING.replace("Example Mod", "Renamed Mod")
        renamed = self.repo / moved
        renamed.parent.mkdir(parents=True)
        renamed.write_bytes(f'return {{ {LEGACY}, second = {{en="Second"}} }}\n'.encode())
        self.git("add", "--all")
        status = self.git("diff", "--cached", "--name-status", "-M20%", self.base).splitlines()
        self.assertFalse(any(line.startswith("R") for line in status), status)
        result = self.run_diff(self.commit("改名後保留一半的 key"))
        self.assertEqual((result.returncode, result.stderr), (0, ""))

        renamed.write_bytes(f'return {{ {LEGACY} }}\n'.encode())
        self.assert_diff_rejected(f'{moved}: return["legacy"] 欄位 ["zh-tw"]：缺少繁中翻譯')

    # Scenario：index 新增缺譯檔案，工作目錄隨後補上翻譯。
    # Purpose：新增檔案仍以暫存的版本判定。
    def test_InterT85_index_rejects_untranslated_staged_file(self):
        self.write(ADDED, 'new_key = {en="New key"}')
        self.git("add", "--", ADDED)
        self.write(ADDED, 'new_key = {en="New key", ["zh-tw"]="新詞條"}')
        with self.assertRaises(LocalizationSyntaxError) as context:
            lint_changes(self.git, self.base)
        self.assertEqual(str(context.exception),
                         f'{ADDED}: return["new_key"] 欄位 ["zh-tw"]：缺少繁中翻譯')

    # Scenario：在不同 MOD 目錄下改名，並分別檢查 index 和 PR 提交。
    # Purpose：純改名保留舊詞條豁免，小幅編輯只阻擋真正的新詞條。
    def test_InterT86_rename_uses_source_baseline(self):
        legacy = tuple(f'legacy_{i} = {{en="Legacy text {i}"}}' for i in range(8))
        self.write(EXISTING, *legacy)
        self.base = self.commit("保留缺譯舊詞條")
        moved = ADDED.replace("Example Mod", "Renamed 模組")
        (self.repo / moved).parent.mkdir(parents=True)
        self.git("mv", "--", EXISTING, moved)
        with self.subTest(mode="index", changed=False):
            lint_changes(self.git, self.base)
        pure = self.commit("移動檔案")
        with self.subTest(mode="diff", changed=False):
            result = self.run_diff(pure)
            self.assertEqual((result.returncode, result.stderr), (0, ""))
        self.write(moved, *legacy, 'new_key = {en="New key"}')
        self.git("add", "--", moved)
        expected = f'{moved}: return["new_key"] 欄位 ["zh-tw"]：缺少繁中翻譯'
        with self.subTest(mode="index", changed=True):
            with self.assertRaises(LocalizationSyntaxError) as context:
                lint_changes(self.git, self.base)
            self.assertEqual(str(context.exception), expected)
        with self.subTest(mode="diff", changed=True):
            self.assert_diff_rejected(expected)

    # Scenario：新增詞條含位置式英文、空白英文、非字串英文或缺少英文。
    # Purpose：阻擋繁中欄位不明的位置式詞條，其他列逐筆標記 NOT CHECKED。
    def test_InterT87_diff_distinguishes_positional_and_nontranslatable_rows(self):
        self.write(ADDED, 'pos = {"Alpha"}', 'pair = {"Alpha", "簡"}',
                   'named_tw = {"Alpha", ["zh-tw"]="繁中"}',
                   'blank = {en=" \t"}', 'number = {en=42}', 'absent = {fr="Nom"}',
                   'empty = {}', 'table_en = {en={"Alpha"}}')
        result = self.run_diff(self.commit("新增詞條格式"))
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual([line for line in result.stderr.splitlines() if "無法判定" in line], [
            f'{ADDED}: return["pair"]：無法判定繁中欄位（位置式）',
            f'{ADDED}: return["pos"]：無法判定繁中欄位（位置式）',
        ])
        for key in ("absent", "blank", "empty", "number", "table_en"):
            self.assertIn(f'{ADDED}: NOT CHECKED：return["{key}"]：', result.stderr)
        self.assertNotIn("named_tw", result.stderr)

    # Scenario：CRLF 檔案將位置式英文改為具名，另一詞條只修改英文邊緣空白。
    # Purpose：同一段英文保留兩個舊詞條的缺譯豁免。
    def test_InterT88_diff_accepts_unchanged_legacy_english_in_crlf(self):
        self.write(EXISTING, LEGACY, 'pos = {"Alpha"}', newline="\r\n")
        self.base = self.commit("建立 CRLF 基準")
        self.write(EXISTING, 'legacy = {en=" Legacy "}', 'pos = {en="Alpha"}', newline="\r\n")
        result = self.run_diff(self.commit("調整英文欄位與空白"))
        self.assertEqual((result.returncode, result.stderr), (0, ""))

    # Scenario：CRLF 檔案新增的詞條缺少繁中。
    # Purpose：用原始 CRLF blob 仍可精準指出缺譯詞條。
    def test_InterT89_diff_rejects_missing_translation_in_crlf(self):
        self.write(ADDED, 'new_key = {en="New key"}', newline="\r\n")
        self.assert_diff_rejected(f'{ADDED}: return["new_key"] 欄位 ["zh-tw"]：缺少繁中翻譯')

    # Scenario：兩個詞條沿用英文，清單只允許其中一個。
    # Purpose：例外以待檢查版本的相對路徑及完整 key 精確套用。
    def test_InterT90_diff_allowlist_only_exempts_listed_key(self):
        self.write(ADDED, 'brand = {en="Brand", ["zh-tw"]="Brand"}',
                   'copy = {en="Copy", ["zh-tw"]="Copy"}')
        self.write_allowlist({ADDED: ['return["brand"]']})
        self.assert_diff_rejected(f'{ADDED}: return["copy"] 欄位 ["zh-tw"]：繁中與英文完全相同')

    # Scenario：只有允許清單變更，其中包含不存在的檔案或詞條。
    # Purpose：即使沒有 localization 變更，過期項目也會阻擋 PR。
    def test_InterT91_diff_rejects_unknown_allowlist_references(self):
        for path, key, error in (
            (ADDED, 'return["brand"]', f"找不到 localization 檔案 {ADDED}"),
            (UNTOUCHED, 'return["typo"]', f'{UNTOUCHED} 找不到詞條 return["typo"]'),
        ):
            with self.subTest(path=path, key=key):
                self.write_allowlist({path: [key]})
                result = self.run_diff(self.commit("新增失效的允許項目"))
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertIn(f"{ALLOWLIST}: {error}", result.stderr)

    # Scenario：index 的允許清單保留品牌名稱，工作目錄的清單隨後清空。
    # Purpose：暫存的清單與暫存的 localization 必須使用同一份快照。
    def test_InterT92_index_uses_staged_allowlist(self):
        self.write(ADDED, 'brand = {en="Brand", ["zh-tw"]="Brand"}')
        self.write_allowlist({ADDED: ['return["brand"]']})
        self.git("add", "--", ADDED, ALLOWLIST)
        self.write_allowlist({})
        lint_changes(self.git, self.base)

    # Scenario：允許清單宣告不支援的格式版本。
    # Purpose：無效設定會明確報錯。
    def test_InterT93_diff_rejects_unsupported_allowlist_version(self):
        self.write_allowlist({}, version=2)
        result = self.run_diff(self.commit("改成不支援的版本"))
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn(f"{ALLOWLIST}: schemaVersion 必須為 1", result.stderr)

    # Scenario：無可辨識英文的詞條中，有一筆明示非字串繁中。
    # Purpose：型別錯誤優先於 NOT CHECKED，其他詞條仍會略過覆蓋率。
    def test_InterT94_diff_rejects_malformed_tw_even_without_english(self):
        self.write(ADDED, 'blank = {en="", ["zh-tw"]=false}',
                   'number = {en=42}', 'absent = {}')
        result = self.run_diff(self.commit("新增無英文文字的詞條"))
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(result.stderr.splitlines(), [
            f'{ADDED}: NOT CHECKED：return["absent"]：缺少非空的英文文字',
            f'{ADDED}: NOT CHECKED：return["number"]：缺少非空的英文文字',
            f'{ADDED}: return["blank"] 欄位 ["zh-tw"] 必須是字串',
        ])

    # Scenario：允許清單在頂層或 entries 物件重複宣告同一成員。
    # Purpose：讀取時拒絕重複欄位，避免 JSON 解析靜默覆寫先前的值。
    def test_InterT95_diff_rejects_duplicate_allowlist_members(self):
        self.write(ADDED, 'first = {en="First", ["zh-tw"]="第一"}')
        self.write_allowlist({})
        path = json.dumps(ADDED)
        for source, duplicate in (
            ('{"schemaVersion":1,"schemaVersion":1,"entries":{}}', "schemaVersion"),
            ('{"schemaVersion":1,"entries":{' + path + ':[], ' + path + ':[]}}', ADDED),
        ):
            with self.subTest(duplicate=duplicate):
                (self.repo / ALLOWLIST).write_text(source, encoding="utf-8")
                result = self.run_diff(self.commit("引入重複的允許清單成員"))
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertIn(f"{ALLOWLIST}: JSON 無效：重複的物件成員 {duplicate}", result.stderr)
