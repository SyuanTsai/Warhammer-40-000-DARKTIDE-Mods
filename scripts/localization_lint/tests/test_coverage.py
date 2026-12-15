import contextlib
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from scripts.localization_lint import LocalizationSyntaxError, lint_changes
from scripts.localization_lint.report import LintReport
from scripts.localization_lint.runtime import (
    EN, TW, dynamic_diagnostics, load_localization, returned_entries, translation_coverage,
)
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
    def test_UnitT08_new_named_english_proxy_missing_translation_can_be_deferred(self):
        proxy = 'TextUtils.localize_to_upper("loc_x")'
        key = 'return["localized_upper"]'
        missing = []

        errors, _ = translation_coverage(
            {}, {key: {EN: ("proxy", proxy)}}, missing_translation_keys=missing,
            defer_missing_translation_errors=True)
        self.assertEqual(errors, [])
        self.assertEqual(missing, [key])
        self.assertEqual(translation_coverage({}, {key: {EN: ("proxy", proxy)}})[0], [
            f"{key} 欄位 {TW}：缺少繁中翻譯"
        ])

        positional_key = 'return["positional_proxy"]'
        positional_missing = []
        positional_errors, _ = translation_coverage(
            {}, {positional_key: {"[1]": ("proxy", proxy)}},
            missing_translation_keys=positional_missing, defer_missing_translation_errors=True)
        self.assertEqual(positional_missing, [])
        self.assertEqual(positional_errors, [
            f"{positional_key} 欄位 {TW}：缺少繁中翻譯"
        ])

        non_english_missing = []
        non_english_errors, _ = translation_coverage(
            {}, {"return[\"french_proxy\"]": {'["fr"]': ("proxy", proxy)}},
            missing_translation_keys=non_english_missing, defer_missing_translation_errors=True)
        self.assertEqual(non_english_missing, [])
        self.assertEqual(non_english_errors, [])

    def test_UnitT09_structures_only_missing_zh_tw_errors(self):
        old = {
            "changed": {EN: ("string", "Before")},
            "old_proxy": {EN: ("proxy", "TextUtils.localize_to_upper(loc_x)")},
            "game_token": {EN: ("string", "Before token")},
        }
        new = {
            "changed": {EN: ("string", "After")},
            "blank": {EN: ("string", "Blank"), TW: ("string", " ")},
            "bad_type": {EN: ("string", "Bad"), TW: ("number", "42")},
            "old_proxy": {EN: ("string", "Changed from proxy")},
            "game_token": {EN: ("string", "<localize:ui_text>")},
        }
        missing = []
        errors, _ = translation_coverage(old, new, missing_translation_keys=missing)
        self.assertEqual(missing, ["changed", "old_proxy"])
        self.assertEqual(len(errors), 4)
        deferred_missing = []
        deferred, _ = translation_coverage(
            old, new, missing_translation_keys=deferred_missing, defer_missing_translation_errors=True)
        self.assertEqual(deferred_missing, ["changed", "old_proxy"])
        self.assertEqual(deferred, errors[:2])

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

    def test_UnitT15_receipt_verified_localized_source_keys_are_not_missing_translation_errors(self):
        root_key = 'return["loading_overlay_hotkey"]'
        global_key = 'return[global]["loc_loading_mission"]'
        nested_key = 'return["section"]["loc_loading_mission"]'
        new = {
            root_key: {EN: ("string", 'Localize("loc_a") .. ": " .. Localize("loc_b")')},
            global_key: {EN: ("proxy", "global.TextUtils.localize_to_upper(loc_x)")},
            nested_key: {EN: ("string", "TextUtils.localize_to_upper(\"loc_y\")")},
        }
        errors, unverified = translation_coverage(
            {}, new, localized_source_keys={root_key, global_key, nested_key})
        self.assertEqual(errors, [])
        self.assertEqual({item.subject for item in unverified}, {root_key, global_key, nested_key})
        self.assertTrue(all(item.reason == "Skill 判定由遊戲依語系解析，無法驗證繁中" for item in unverified))

        for allowed in (set(), {global_key, nested_key, 'return["unrelated"]'}):
            with self.subTest(allowed=allowed):
                errors, _ = translation_coverage({}, {root_key: new[root_key]}, localized_source_keys=allowed)
                self.assertEqual(errors, [f"{root_key} 欄位 {TW}：缺少繁中翻譯"])
        errors, _ = translation_coverage(
            {}, {root_key: {EN: new[root_key][EN], TW: ("string", "")}},
            localized_source_keys={root_key})
        self.assertEqual(errors, [f"{root_key} 欄位 {TW}：繁中翻譯為空白"])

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
        positional = {"position": {"[1]": ("string", "First")}}
        with_source_key = translation_coverage({}, positional, localized_source_keys={"position"})
        self.assertEqual(with_source_key, translation_coverage({}, positional))
        self.assertIn("position", with_source_key[0][0])
        self.assertIn("\u4f4d\u7f6e\u5f0f", with_source_key[0][0])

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
        missing = []
        errors, unverified = translation_coverage(old, new, missing_translation_keys=missing)
        self.assertEqual(errors, [f"key 欄位 {TW}：缺少繁中翻譯"])
        self.assertEqual(missing, ["key"])
        self.assertEqual(len(unverified), 1)
        self.assertEqual(unverified[0].subject, f"key 舊版欄位 {EN}")
        self.assertIn("global.Unknown.label", unverified[0].reason)

    def test_UnitT41_old_and_new_proxy_keep_unverified_diagnostic_without_missing_error(self):
        old = {"key": {EN: ("proxy", "global.Unknown.old_label")}}
        new = {"key": {EN: ("proxy", "global.Unknown.new_label")}}
        missing = []

        errors, coverage_diagnostics = translation_coverage(old, new, missing_translation_keys=missing)
        dynamic = list(dynamic_diagnostics(new))

        self.assertEqual(errors, [])
        self.assertEqual(missing, [])
        self.assertEqual(coverage_diagnostics, [])
        self.assertTrue(any(item.subject == f"key 欄位 {EN}" for item in dynamic))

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

    # Scenario：繁中只有樣式標記、未指派字元或零寬字元，英文也可能是空字串。
    # Purpose：即使英文覆蓋率無法檢查，明示的繁中仍須有可見內容。
    def test_UnitT56_rejects_invisible_translation_with_or_without_english(self):
        for english, translation in (("Alpha", "{#color(255,0,0)}{#reset()}"),
                                     ("Alpha", "\uffff"), ("", "\u200b")):
            with self.subTest(english=english, translation=translation):
                fields = {EN: ("string", english), TW: ("string", translation)}
                self.assertEqual(translation_coverage({}, {"key": fields}),
                                 ([f"key 欄位 {TW}：繁中翻譯為空白"], []))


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
        for name in ("GITHUB_ACTIONS", "GITHUB_STEP_SUMMARY", "LOCALIZATION_LINT_STRICT_DYNAMIC"):
            self.env.pop(name, None)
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

    def run_diff(self, head, *options, cwd=None):
        return subprocess.run(
            [sys.executable, "-m", "scripts.localization_lint", "--diff", self.base, head, *options],
            cwd=cwd or self.repo, env=self.env, capture_output=True, encoding="utf-8", timeout=60,
        )

    @staticmethod
    def static_summary(verified, failed=0):
        return f"存續驗證摘要：已驗證 {verified} 個欄位；NOT VERIFIED 0 項；失敗 {failed} 項\n"

    def assert_diff_rejected(self, *lines):
        head = self.commit("候選版本")
        with self.assertRaises(LocalizationSyntaxError) as context:
            lint_changes(self.git, self.base, head)
        self.assertEqual(str(context.exception).splitlines(), list(lines))
        result = self.run_diff(head)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(result.stderr.splitlines()[:-1], list(lines))
        self.assertTrue(result.stderr.splitlines()[-1].endswith(f"失敗 {len(lines)} 項"), result.stderr)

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

    # Scenario：基準檔有畸形的 zh-tw（false），候選修好、未修好，或修好但刪掉其他既有繁中。
    # Purpose：基準畸形不擋修復它的 PR；未修好仍失敗；其他 OLD 繁中的存續檢查不放寬（SYP-739）。
    def test_InterT32_invalid_baseline_translation_does_not_block_its_repair(self):
        kept = 'kept = {en="Kept", ["zh-tw"]="保留"}'
        self.write(EXISTING, 'broken = {en="Broken", ["zh-tw"]=false}', kept)
        self.base = self.commit("畸形基準")
        self.write(EXISTING, 'broken = {en="Broken", ["zh-tw"]="修好"}', kept)
        head = self.commit("修復候選")
        lint_changes(self.git, self.base, head)
        result = self.run_diff(head)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.write(EXISTING, 'broken = {en="Broken", ["zh-tw"]=false}', kept, 'added = {en="Added", ["zh-tw"]="新增"}')
        head = self.commit("仍畸形的候選")
        with self.assertRaises(LocalizationSyntaxError) as context:
            lint_changes(self.git, self.base, head)
        self.assertIn(f'{EXISTING}: return["broken"] 欄位 ["zh-tw"] 必須是字串', str(context.exception).splitlines())
        result = self.run_diff(head)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("必須是字串", result.stderr)
        self.write(EXISTING, 'broken = {en="Broken", ["zh-tw"]="修好"}', 'kept = {en="Kept"}')
        head = self.commit("修復但刪除既有繁中")
        with self.assertRaises(LocalizationSyntaxError) as context:
            lint_changes(self.git, self.base, head)
        self.assertIn('return["kept"]', str(context.exception))

    def test_InterT31_diff_uses_only_explicitly_supplied_receipt_verified_keys(self):
        self.write(ADDED, 'game_localized = {en="Game localized text"}')
        head = self.commit("新增由遊戲依語系解析的詞條")
        expected = f'{ADDED}: return["game_localized"] 欄位 ["zh-tw"]：缺少繁中翻譯'
        with self.assertRaises(LocalizationSyntaxError) as context:
            lint_changes(self.git, self.base, head)
        self.assertEqual(str(context.exception), expected)
        report = LintReport(strict_dynamic=True)
        lint_changes(self.git, self.base, head, report=report,
                     localized_source_keys_by_path={ADDED: {'return["game_localized"]'}})
        self.assertEqual(report.failed, 0)
        self.assertEqual(report.strict_errors(), [])
        self.assertEqual(report.unverified[0][1].reason, "Skill 判定由遊戲依語系解析，無法驗證繁中")
        self.assertEqual(self.run_diff(head).returncode, 1)

    # Scenario：候選 Lua 含遊戲依語系解析的英文 proxy。
    # Purpose：只豁免收據驗證的 EN 欄位，zh-tw proxy 仍維持嚴格檢查。
    def test_InterT32_real_lua_localized_source_proxy_is_not_a_strict_dynamic_failure(self):
        source = FIXTURES.joinpath("localized_source.lua").read_bytes()
        (self.repo / EXISTING).write_bytes(source)
        head = self.commit("localized source proxy fixture")
        concat_key = 'return["loading_overlay_hotkey"]'
        proxy_key = 'return["localized_upper"]'
        localized_keys = {concat_key, proxy_key}

        loaded = returned_entries(load_localization(source))
        self.assertEqual(loaded[concat_key][EN][0], "string")
        self.assertEqual(loaded[proxy_key][EN][0], "proxy")
        self.assertIn("localize_to_upper", loaded[proxy_key][EN][1])
        old = {'return["legacy"]': {EN: ("string", "Legacy")}}
        without_exemption, _ = translation_coverage(old, loaded)
        self.assertEqual(len(without_exemption), 2)
        self.assertTrue(any(concat_key in error for error in without_exemption))
        self.assertTrue(any(proxy_key in error for error in without_exemption))

        proxy_diagnostic = next(item for item in dynamic_diagnostics(
            load_localization(source), localized_source_keys=localized_keys)
            if item.subject.startswith(proxy_key) and item.subject.endswith(EN))
        self.assertFalse(proxy_diagnostic.strict_failure)
        unrelated_proxy = next(item for item in dynamic_diagnostics(
            load_localization(source), localized_source_keys={concat_key})
            if item.subject.startswith(proxy_key) and item.subject.endswith(EN))
        self.assertTrue(unrelated_proxy.strict_failure)
        field_diagnostics = list(dynamic_diagnostics(
            {"same": {EN: ("proxy", "en-source"), TW: ("proxy", "tw-source")}},
            localized_source_keys={"same"},
        ))
        self.assertFalse(next(item for item in field_diagnostics if item.subject.endswith(EN)).strict_failure)
        self.assertTrue(next(item for item in field_diagnostics if item.subject.endswith(TW)).strict_failure)

        with self.assertRaises(LocalizationSyntaxError) as missing:
            lint_changes(self.git, self.base, head)
        self.assertTrue(any(concat_key in error for error in str(missing.exception).splitlines()))
        self.assertTrue(any(proxy_key in error for error in str(missing.exception).splitlines()))

        report = LintReport(strict_dynamic=True)
        lint_changes(self.git, self.base, head, report=report,
                     localized_source_keys_by_path={EXISTING: localized_keys})
        self.assertEqual(report.failed, 0)
        self.assertEqual(report.strict_errors(), [])
        self.assertTrue(any(item.subject.startswith(proxy_key) and item.subject.endswith(EN)
                            and not item.strict_failure
                            for _, item in report.unverified))

    # Scenario：基準已有 localized_source 的 EN proxy，後續 commit 只修改其他詞條。
    # Purpose：相同 EN proxy 在 OLD 與 NEW 都不造成 strict_dynamic 失敗。
    def test_InterT33_strict_dynamic_accepts_unchanged_baseline_localized_source_proxy(self):
        localized_key = 'return["localized"]'
        proxy = 'localized = {en=Unknown.other}'
        self.write(EXISTING, proxy, 'other = {en="Other", ["zh-tw"]="Translated"}')
        self.base = self.commit("baseline with localized source proxy")
        self.write(EXISTING, proxy, 'other = {en="Other", ["zh-tw"]="Updated"}')
        head = self.commit("update unrelated translation")

        report = LintReport(strict_dynamic=True)
        lint_changes(self.git, self.base, head, report=report,
                     localized_source_keys_by_path={EXISTING: {localized_key}})

        self.assertEqual(report.failed, 0)
        self.assertEqual(report.strict_errors(), [])
        old_proxy = next(item for location, item in report.unverified
                         if location == f"OLD {EXISTING}" and item.subject.endswith(EN))
        self.assertFalse(old_proxy.strict_failure)

    # Scenario：基準含 localized_source 的 EN proxy，而候選版本改成不同的 proxy。
    # Purpose：變更的舊 EN proxy 仍是 strict_dynamic failure。
    def test_InterT34_strict_dynamic_rejects_changed_baseline_localized_source_proxy(self):
        localized_key = 'return["localized"]'
        self.write(EXISTING, 'localized = {en=Unknown.other}',
                   'other = {en="Other", ["zh-tw"]="Translated"}')
        self.base = self.commit("baseline with localized source proxy")
        self.write(EXISTING, 'localized = {en=Unknown.changed}',
                   'other = {en="Other", ["zh-tw"]="Translated"}')
        head = self.commit("change localized source proxy")

        report = LintReport(strict_dynamic=True)
        with self.assertRaises(LocalizationSyntaxError) as context:
            lint_changes(self.git, self.base, head, report=report,
                         localized_source_keys_by_path={EXISTING: {localized_key}})

        old_proxy = next(item for location, item in report.unverified
                         if location == f"OLD {EXISTING}" and item.subject.endswith(EN))
        self.assertTrue(old_proxy.strict_failure)
        self.assertEqual(report.failed, 1)
        self.assertEqual(len(report.strict_errors()), 1)
        self.assertIn(f"NOT VERIFIED OLD {EXISTING}", str(context.exception))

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

    # Scenario：從儲存庫根目錄和其他子目錄分別檢查同一份候選內容。
    # Purpose：PR 與 index 均能找到根目錄下的變更、基準及英文例外清單。
    def test_InterT46_git_paths_are_rooted_from_subdirectory(self):
        subdirectory = self.repo / "other" / "nested"
        subdirectory.mkdir(parents=True)
        self.write_allowlist({ADDED: ['return["brand"]']})
        expected_error = f'{EXISTING}: return["legacy"] 欄位 ["zh-tw"]：缺少繁中翻譯\n'

        def git_in_subdirectory(*args, raw=False):
            result = subprocess.check_output(["git", *args], cwd=subdirectory, env=self.env)
            return result if raw else result.decode("utf-8")

        for translation, status, errors, verified in (("", 1, expected_error, 2),
                                                       (', ["zh-tw"]="已更新"', 0, "", 4)):
            with self.subTest(translation=translation):
                self.write(ADDED, 'brand = {en="Brand", ["zh-tw"]="Brand"}')
                self.write(EXISTING, f'legacy = {{en="Updated"{translation}}}')
                head = self.commit("檢查子目錄的路徑解析")
                for cwd in (self.repo, subdirectory):
                    result = self.run_diff(head, cwd=cwd)
                    self.assertEqual(result.returncode, status, cwd)
                    self.assertEqual(result.stderr, errors + self.static_summary(verified, status), cwd)
                if translation:
                    lint_changes(git_in_subdirectory, self.base)
                else:
                    with self.assertRaises(LocalizationSyntaxError) as context:
                        lint_changes(git_in_subdirectory, self.base)
                    self.assertEqual(str(context.exception), expected_error.rstrip("\n"))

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
        self.assertEqual(result.stderr, self.static_summary(6))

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
        self.assertEqual((result.returncode, result.stderr), (0, self.static_summary(2)))

    # Scenario：將 debuff_indicator 的實際 localization 當成全新檔案。
    # Purpose：options 等本機輔助表可參與產生詞條而不會被要求翻譯。
    def test_InterT52_diff_checks_only_returned_debuff_indicator_entries(self):
        source = (FIXTURES / "debuff_indicator_localization.lua").read_bytes()
        (self.repo / ADDED).write_bytes(source)
        loaded = load_localization(source)
        for key, translation in (("enable_electrocuted", "切換"), ("color_electrocuted_arc", "顏色"),
                                 ("group_electrocuted", "    電擊")):
            with self.subTest(key=key):
                self.assertEqual(loaded.get(f'return["{key}"]', {}).get(TW), ("string", translation))
        result = self.run_diff(self.commit("新增 debuff_indicator 樣本"))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn('local["options"]', result.stderr)
        self.assertIn(f'NOT VERIFIED {ADDED} return["stagger"]', result.stderr)

    # Scenario：巢狀群組內以 en 作為詞條名稱。
    # Purpose：依巢狀表格的形狀找到英文欄位並檢查譯文。
    def test_InterT53_diff_checks_nested_entry_named_en(self):
        self.write(ADDED, 'group = {en={en="English"}}')
        self.assert_diff_rejected(f'{ADDED}: return["group"]["en"] 欄位 ["zh-tw"]：缺少繁中翻譯')

    # Scenario：Lua 透過 Darktide 的 table.merge 加入缺譯詞條。
    # Purpose：檢查器能看見合併結果，且 merge 回傳原表。
    def test_InterT54_diff_checks_table_merge_entries(self):
        (self.repo / ADDED).write_text('''local loc = {}
local extra = {merged={en="Merged"}}
local result = table.merge(loc, extra)
assert(result == loc)
return loc
''', encoding="utf-8")
        self.assert_diff_rejected(f'{ADDED}: return["merged"] 欄位 ["zh-tw"]：缺少繁中翻譯')

    # Scenario：就地合併將具體的純英文詞條加入 localization。
    # Purpose：PR 檢查須回報兩種合併方式加入的缺譯詞條。
    def test_InterT53_diff_rejects_untranslated_in_place_merge_rows(self):
        (self.repo / ADDED).write_text('''local loc = {group={}}
table.merge_recursive(loc, {group={nested={en="Nested"}}})
table.add_missing(loc, {plain={en="Plain"}})
return loc
''', encoding="utf-8")
        self.assert_diff_rejected(
            f'{ADDED}: return["group"]["nested"] 欄位 ["zh-tw"]：缺少繁中翻譯',
            f'{ADDED}: return["plain"] 欄位 ["zh-tw"]：缺少繁中翻譯',
        )

    # Scenario：table.append 擴充選項陣列，ipairs 再依選項產生詞條。
    # Purpose：保留陣列順序及原表身分，並驗證新增選項衍生的翻譯。
    def test_InterT55_diff_checks_table_append_generated_entries(self):
        (self.repo / ADDED).write_text('''local options = {"first"}
local extra = {"second", "third"}
assert(table.append(options, extra) == options)
assert(options[2] == "second" and options[3] == "third")
local loc = {}
for _, id in ipairs(options) do
    loc[id] = {en=id, ["zh-tw"]=id ~= "second" and "譯文" or nil}
end
return loc
''', encoding="utf-8")
        self.assert_diff_rejected(f'{ADDED}: return["second"] 欄位 ["zh-tw"]：缺少繁中翻譯')

    # Scenario：MOD 在回傳 localization 表之前另行註冊全域詞條。
    # Purpose：即使語句捨棄回傳值，仍能檢查全域詞條的缺譯。
    def test_InterT56_diff_checks_globally_registered_entries(self):
        source = '''local mod = get_mod("Example")
mod:add_global_localize_strings({global_label={en="Global Label"}})
'''
        for returned in ("return {}\n", ""):
            with self.subTest(returned=returned):
                (self.repo / ADDED).write_text(source + returned, encoding="utf-8")
                self.assert_diff_rejected(
                    f'{ADDED}: return[global]["global_label"] 欄位 ["zh-tw"]：缺少繁中翻譯',
                )

    # Scenario：未知 MOD 方法與 proxy 方法都以語句形式收到詞條表。
    # Purpose：列出可能改動 localization 的呼叫，避免靜默忽略。
    def test_InterT57_diff_reports_unverified_localization_calls(self):
        (self.repo / ADDED).write_text('''local mod = get_mod("Example")
mod:register_other({label={en="Other"}})
local api = require("game")
api:register_nested({group={label={en="Nested"}}})
return {}
''', encoding="utf-8")
        head = self.commit("呼叫動態註冊方法")
        result = self.run_diff(head)
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = result.stderr.splitlines()[1:]
        self.assertEqual(len(lines), 2, lines)
        self.assertTrue(all(line.startswith(f"NOT VERIFIED {ADDED} ") for line in lines), lines)
        for call in ("get_mod(Example).register_other", "require(game).register_nested"):
            self.assertIn(call, result.stderr)

    # Scenario：英文和繁中使用相同遊戲詞條，另有只宣告英文的遊戲詞條。
    # Purpose：接受遊戲翻譯並明示無法驗證的語系回退。
    def test_InterT58_diff_accepts_game_localization_passthrough(self):
        self.write(ADDED, 'shared = {en=Localize("loc_stagger"), ["zh-tw"]=Localize("loc_stagger")}',
                   'only_english = {en=Localize("loc_stagger")}',
                   'only_game_tw = {en="Stagger", ["zh-tw"]=Localize("loc_stagger")}')
        result = self.run_diff(self.commit("沿用遊戲詞條"))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr.splitlines()[1:], [
            f'NOT VERIFIED {ADDED} return["only_english"]：由遊戲解析詞條 loc_stagger，無法驗證繁中',
        ])

    # Scenario：AutoBlitz 式的 cf 包裝讓英文成為 proxy，繁中欄位確定缺少。
    # Purpose：保留英文未驗證的診斷，同時拒絕可確認的缺譯。
    def test_InterT59_diff_rejects_missing_translation_with_proxy_english(self):
        (self.repo / ADDED).write_text('''local mod = get_mod("AutoBlitz")
local cf = mod:io_dofile("AutoBlitz/scripts/mods/AutoBlitz/ColorFunctions").color_text
return {new_setting={en=cf("New setting", "ui_ogryn")}}
''', encoding="utf-8")
        result = self.run_diff(self.commit("加入動態英文的設定"))
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn(f'NOT VERIFIED {ADDED} return["new_setting"] 欄位 ["en"]', result.stderr)
        self.assertIn(f'{ADDED}: return["new_setting"] 欄位 ["zh-tw"]：缺少繁中翻譯', result.stderr)

    # Scenario：新增詞條的英文或繁中來自遊戲動態 API。
    # Purpose：CI 在 stderr 明示略過的欄位，預設相容於動態詞條。
    def test_InterT60_diff_reports_proxies_without_failing(self):
        self.write(ADDED, 'english = {en=Unknown.english, ["zh-tw"]="英文"}',
                   'translation = {en="Translate", ["zh-tw"]=Unknown.translation}')
        result = self.run_diff(self.commit("動態詞條"))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("NOT VERIFIED 2 項；失敗 0 項", result.stderr)
        for key, field in (("english", "en"), ("translation", "zh-tw")):
            with self.subTest(key=key):
                self.assertIn(f'NOT VERIFIED {ADDED} return["{key}"] 欄位 ["{field}"]', result.stderr)
                self.assertIn(f"來源：global.Unknown.{key}", result.stderr)

    # Scenario：PR 新增 AutoBlitz 式動態詞條，下一個 PR 只調整同檔的縮排。
    # Purpose：只要檔案有變更，嚴格模式就會對其中每個未驗證項目報錯。
    def test_InterT62_strict_dynamic_checks_formatting_only_changes(self):
        source = '''local mod = get_mod("AutoBlitz")
local cf = mod:io_dofile("AutoBlitz/ColorFunctions").color_text
return {
    dynamic = {en=cf("Setting", Color["blue"]), ["zh-tw"]=cf("設定", Color["blue"])},
    stable = {en="Stable", ["zh-tw"]="穩定"},
}
'''
        (self.repo / ADDED).write_text(source, encoding="utf-8")
        head = self.commit("新增動態詞條")
        for options, status in (((), 0), (("--strict-dynamic",), 1)):
            result = self.run_diff(head, *options)
            self.assertEqual(result.returncode, status, result.stderr)
            self.assertIn(f"NOT VERIFIED 2 項；失敗 {status * 2} 項", result.stderr)
            self.assertEqual(sum(line.startswith(f"NOT VERIFIED {ADDED} ")
                                 for line in result.stderr.splitlines()), 2)
            self.assertIn("ColorFunctions", result.stderr)
            self.assertIn("Color.blue", result.stderr)
        self.base = head
        (self.repo / ADDED).write_text(source.replace("    dynamic", "  dynamic"), encoding="utf-8")
        head = self.commit("只調整既有詞條的縮排")
        self.env["LOCALIZATION_LINT_STRICT_DYNAMIC"] = "1"
        result = self.run_diff(head)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("NOT VERIFIED 4 項；失敗 4 項", result.stderr)
        self.assertIn('嚴格動態檢查：NOT VERIFIED', result.stderr)
        self.assertIn(f'NOT VERIFIED OLD {ADDED} return["dynamic"]', result.stderr)

    # Scenario：另一檔案有既有動態詞條，也列在未修改的英文例外清單。
    # Purpose：驗證例外參考時，未變更檔案的翻譯和動態診斷不納入摘要。
    def test_InterT63_strict_dynamic_skips_untouched_localization(self):
        self.write(UNTOUCHED, 'dynamic = {en=Unknown.label, ["zh-tw"]="標籤"}')
        self.write_allowlist({UNTOUCHED: ['return["dynamic"]']})
        self.base = self.commit("保留既有動態詞條和例外清單")
        (self.repo / "notes.txt").write_text("修改說明", encoding="utf-8")
        result = self.run_diff(self.commit("只修改說明"), "--strict-dynamic")
        self.assertEqual((result.returncode, result.stderr), (0, self.static_summary(0)))

    def test_InterT631_diff_reports_old_dynamic_calls_removed_from_candidate(self):
        (self.repo / EXISTING).write_text(
            'Unknown.register({a = {en="A", ["zh-tw"]="譯"}}); return {}', encoding="utf-8",
        )
        self.base = self.commit("建立動態註冊基準")
        self.write(EXISTING)
        head = self.commit("移除動態註冊")
        self.env["GITHUB_ACTIONS"] = "true"
        for options, status in (((), 0), (("--strict-dynamic",), 1)):
            with self.subTest(options=options):
                result = self.run_diff(head, *options)
                self.assertEqual(result.returncode, status, result.stderr)
                self.assertIn(f"NOT VERIFIED 1 項；失敗 {status} 項", result.stderr)
                self.assertIn(f"NOT VERIFIED OLD {EXISTING} 第 1 行 global.Unknown.register", result.stderr)
                self.assertIn(f"::warning title=NOT VERIFIED::OLD {EXISTING}:", result.stdout)

    # Scenario：pairs、ipairs 和 next 讀取代理來源，同檔也有正常的 table 迴圈。
    # Purpose：零列來源保留診斷，靜態迴圈仍產生並驗證譯文。
    def test_InterT64_proxy_iterations_are_reported(self):
        source = '''local loc = {}
for key in pairs(Breeds) do loc[key] = {} end
for _, key in ipairs(Unknown.options) do loc[key] = {} end
assert(next(Unknown.items) == nil)
for key, entry in pairs({static={en="Static", ["zh-tw"]="靜態"}}) do loc[key] = entry end
return loc
'''
        (self.repo / ADDED).write_text(source, encoding="utf-8")
        head = self.commit("動態產生來源")
        result = self.run_diff(head)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("NOT VERIFIED 3 項；失敗 0 項", result.stderr)
        for origin in ("global.Breeds", "global.Unknown.options", "global.Unknown.items"):
            self.assertIn(f"動態來源被迭代，產生的 key 無法列舉：{origin}", result.stderr)
        strict = self.run_diff(head, "--strict-dynamic")
        self.assertEqual(strict.returncode, 1, strict.stderr)
        self.assertIn("NOT VERIFIED 3 項；失敗 3 項", strict.stderr)
        self.base = head
        (self.repo / ADDED).write_text(source.replace("靜態", "固定"), encoding="utf-8")
        changed = self.run_diff(self.commit("保留舊迭代來源"), "--strict-dynamic")
        self.assertEqual(changed.returncode, 1, changed.stderr)
        self.assertIn("NOT VERIFIED 6 項；失敗 6 項", changed.stderr)

    # Scenario：proxy 表有實存的英文詞條，透過 pairs、ipairs 或 next 複製至回傳表。
    # Purpose：動態來源仍列為未驗證，三種迭代方式都保留可驗證的缺譯詞條。
    def test_InterT65_proxy_iterations_keep_concrete_rows(self):
        for operation, key, loop, path in (
            ("pairs", ".label", "for k, row in pairs(rows) do result[k] = row end", 'return["label"]'),
            ("ipairs", "[1]", "for k, row in ipairs(rows) do result[k] = row end", "return[1]"),
            ("next", ".label", "for k, row in next, rows do result[k] = row end", 'return["label"]'),
        ):
            with self.subTest(operation=operation):
                (self.repo / ADDED).write_text(
                    f'local rows = Unknown.rows; rows{key} = {{en="Needs translation"}}\n'
                    f'local result = {{}}\n{loop}\nreturn result\n', encoding="utf-8",
                )
                result = self.run_diff(self.commit(f"列舉 {operation} 的實存詞條"))
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertIn(f'{ADDED}: {path} 欄位 ["zh-tw"]：缺少繁中翻譯', result.stderr)
                self.assertIn("NOT VERIFIED 1 項；失敗 1 項", result.stderr)

    # Scenario：靜態詞條新增，鄰近的動態詞條在下一版保留但靜態翻譯被移除。
    # Purpose：確認全靜態摘要的計數，且動態項目永遠無法掩蓋靜態缺譯。
    def test_InterT66_static_counts_and_static_loss(self):
        self.write(ADDED, 'plain = {en="Plain", ["zh-tw"]="靜態"}')
        result = self.run_diff(self.commit("新增靜態譯文"))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, self.static_summary(2))
        dynamic = 'dynamic = {en=Unknown.en, ["zh-tw"]=Unknown.tw}'
        self.write(ADDED, dynamic, 'plain = {en="Plain", ["zh-tw"]="靜態"}')
        self.base = self.commit("加入動態詞條至基準")
        self.write(ADDED, dynamic, 'plain = {en="Plain"}')
        result = self.run_diff(self.commit("移除既有靜態譯文"), "--strict-dynamic")
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn('return["plain"] 欄位 ["zh-tw"]：繁中遺失', result.stderr)
        self.assertIn("NOT VERIFIED 4 項；失敗 6 項", result.stderr)

    # Scenario：Actions 收到超過 50 筆未驗證項目，來源含百分號及換行。
    # Purpose：終端及 annotation 各限 50 筆，Actions 轉義安全且步驟摘要保留總數。
    def test_InterT68_actions_annotations_and_output_cap(self):
        self.write(ADDED, *(f'key_{i:02} = {{en="Label", ["zh-tw"]=Unknown["x%\\r\\ny"]}}'
                            for i in range(52)))
        summary_path = self.repo / "step-summary.md"
        head = self.commit("大量動態欄位")
        previous = "| 前一個摘要 |\n| --- |\n| 原有內容 |"
        summary_path.write_text(previous, encoding="utf-8")
        self.env["GITHUB_STEP_SUMMARY"] = str(summary_path)
        local = self.run_diff(head)
        self.assertNotIn("::warning", local.stdout + local.stderr)
        self.assertEqual(summary_path.read_text(encoding="utf-8"), previous)
        self.env["GITHUB_ACTIONS"] = "true"
        result = self.run_diff(head)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("NOT VERIFIED 52 項；失敗 0 項", result.stderr)
        self.assertEqual(sum(line.startswith(f"NOT VERIFIED {ADDED} ")
                             for line in result.stderr.splitlines()), 50)
        self.assertIn("共 52 項", result.stderr)
        warnings = result.stdout.splitlines()
        self.assertEqual(len(warnings), 50, warnings)
        self.assertTrue(all(line.startswith(f"::warning title=NOT VERIFIED::{ADDED}: ") for line in warnings))
        self.assertIn("%25%0D%0A", warnings[0])
        self.assertIn('return["key_00"]', warnings[0])
        self.assertIn('return["key_01"]', warnings[1])
        rendered = summary_path.read_text(encoding="utf-8")
        self.assertTrue(rendered.startswith(previous + "\n\n| 存續驗證結果"), rendered)
        for row in ("| 已驗證欄位 | 0 |", "| NOT VERIFIED | 52 |", "| 失敗 | 0 |"):
            self.assertIn(row, rendered)

    # Scenario：嚴格模式遇到超過 50 個未驗證項目。
    # Purpose：完整計入失敗總數，限制明細並標註省略數量。
    def test_InterT69_strict_failure_details_are_capped(self):
        self.write(ADDED, *(f'key_{i:02} = {{en="Label", ["zh-tw"]=Unknown.label}}' for i in range(52)))
        result = self.run_diff(self.commit("加入大量動態欄位"), "--strict-dynamic")
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("NOT VERIFIED 52 項；失敗 52 項", result.stderr)
        lines = result.stderr.splitlines()
        self.assertEqual(sum(line.startswith("嚴格動態檢查：NOT VERIFIED") for line in lines), 50)
        self.assertIn("嚴格動態檢查共 52 項，另有 2 項未列出", lines)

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
        self.assertEqual((result.returncode, result.stderr), (0, self.static_summary(2)))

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
        self.assertEqual((result.returncode, result.stderr), (0, self.static_summary(2)))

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

    # Scenario：同一 MOD 跨目錄改名時，候選版本先保留一半舊 key，再少留一個。
    # Purpose：舊 key 恰好保留一半可配對，低於一半按新檔檢查。
    def test_InterT84_rename_within_mod_requires_half_of_old_keys(self):
        self.write(EXISTING, LEGACY, 'second = {en="Second"}',
                   'third = {en="Third"}', 'fourth = {en="Fourth"}')
        self.base = self.commit("建立四筆舊詞條")
        (self.repo / EXISTING).unlink()
        moved = f"{MOD}/scripts/moved_localization.lua"
        renamed = self.repo / moved
        renamed.parent.mkdir(parents=True)
        renamed.write_bytes(f'return {{ {LEGACY}, second = {{en="Second"}} }}\n'.encode())
        self.git("add", "--all")
        status = self.git("diff", "--cached", "--name-status", "-M20%", self.base).splitlines()
        self.assertFalse(any(line.startswith("R") for line in status), status)
        result = self.run_diff(self.commit("改名後保留一半的 key"))
        self.assertEqual((result.returncode, result.stderr), (0, self.static_summary(0)))

        renamed.write_bytes(f'return {{ {LEGACY} }}\n'.encode())
        self.assert_diff_rejected(f'{moved}: return["legacy"] 欄位 ["zh-tw"]：缺少繁中翻譯')

    # Scenario：不同 MOD 各有 scripts 目錄，新增和刪除的詞條共用一般名稱。
    # Purpose：相同的父目錄名稱或檔名無法讓新 MOD 沿用舊 MOD 的缺譯。
    def test_InterT86_cross_mod_common_keys_do_not_pair_renames(self):
        old = f"{MOD}/scripts/labels_localization.lua"
        self.write(old, 'mod_name = {en="Mod name"}', 'toggle = {en="Toggle"}')
        self.base = self.commit("建立舊 MOD 的詞條")
        (self.repo / old).unlink()
        new = "Warhammer 40,000 DARKTIDE/mods/Unrelated Mod/scripts/new_labels_localization.lua"
        candidate = self.repo / new
        candidate.parent.mkdir(parents=True)
        candidate.write_text(
            'return { mod_name={en="Mod name", ["zh-tw"]="模組"}, toggle={en="Toggle"} }\n',
            encoding="utf-8",
        )
        self.git("add", "--all")
        status = self.git("diff", "--cached", "--name-status", "-M20%", self.base).splitlines()
        self.assertFalse(any(line.startswith("R") for line in status), status)
        self.assert_diff_rejected(f'{new}: return["toggle"] 欄位 ["zh-tw"]：缺少繁中翻譯')

    # Scenario：同目錄的候選檔保留全部舊 key，但重疊不到新檔的一半。
    # Purpose：新檔的 key 也須達到 50% 門檻，才能沿用基準。
    def test_InterT85_same_directory_rename_requires_half_of_new_keys(self):
        (self.repo / EXISTING).unlink()
        (self.repo / ADDED).write_text(
            'return {legacy={en="Legacy"}, first={en="First", ["zh-tw"]="第一"}, '
            'second={en="Second", ["zh-tw"]="第二"}}\n', encoding="utf-8",
        )
        self.git("add", "--all")
        status = self.git("diff", "--cached", "--name-status", "-M20%", self.base).splitlines()
        self.assertFalse(any(line.startswith("R") for line in status), status)
        self.assert_diff_rejected(f'{ADDED}: return["legacy"] 欄位 ["zh-tw"]：缺少繁中翻譯')

    # Scenario：index 新增缺譯檔案，工作目錄隨後補上翻譯。
    # Purpose：新增檔案仍以暫存的版本判定。
    def test_InterT75_index_rejects_untranslated_staged_file(self):
        self.write(ADDED, 'new_key = {en="New key"}')
        self.git("add", "--", ADDED)
        self.write(ADDED, 'new_key = {en="New key", ["zh-tw"]="新詞條"}')
        with self.assertRaises(LocalizationSyntaxError) as context:
            lint_changes(self.git, self.base)
        self.assertEqual(str(context.exception),
                         f'{ADDED}: return["new_key"] 欄位 ["zh-tw"]：缺少繁中翻譯')

    # Scenario：index 只修改含既有動態詞條的檔案格式，工作目錄另外改成靜態值。
    # Purpose：lint_changes 對暫存快照中的所有未驗證項目執行嚴格檢查。
    def test_InterT76_index_strict_dynamic_checks_staged_content(self):
        self.write(EXISTING, 'label = {en=Unknown.label, ["zh-tw"]="標籤"}')
        self.base = self.commit("建立動態詞條基準")
        self.write(EXISTING, '    label = {en=Unknown.label, ["zh-tw"]="標籤"}')
        self.git("add", "--", EXISTING)
        self.write(EXISTING, 'label = {en="Label", ["zh-tw"]="標籤"}')
        stderr = io.StringIO()
        with patch.dict(os.environ, {"LOCALIZATION_LINT_STRICT_DYNAMIC": "1"}), \
                contextlib.redirect_stderr(stderr), \
                self.assertRaisesRegex(LocalizationSyntaxError, r"嚴格動態檢查：.*Unknown.label"):
            lint_changes(self.git, self.base)
        self.assertIn("NOT VERIFIED 2 項；失敗 2 項", stderr.getvalue())

    # Scenario：在不同 MOD 目錄下改名，並分別檢查 index 和 PR 提交。
    # Purpose：純改名保留舊詞條豁免，小幅編輯只阻擋真正的新詞條。
    def test_InterT77_git_rename_uses_source_baseline(self):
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
            self.assertEqual((result.returncode, result.stderr), (0, self.static_summary(0)))
        self.write(moved, *legacy, 'new_key = {en="New key"}')
        self.git("add", "--", moved)
        expected = f'{moved}: return["new_key"] 欄位 ["zh-tw"]：缺少繁中翻譯'
        with self.subTest(mode="index", changed=True):
            with self.assertRaises(LocalizationSyntaxError) as context:
                lint_changes(self.git, self.base)
            self.assertEqual(str(context.exception), expected)
        with self.subTest(mode="diff", changed=True):
            self.assert_diff_rejected(expected)

    # Scenario：既有動態 localization 先原樣改名，再於改名後調整格式。
    # Purpose：純改名通過，改名且編輯時檢查目的路徑內的所有動態項目。
    def test_InterT78_strict_dynamic_checks_rename_with_edits(self):
        dynamic = 'label = {en=Unknown.label, ["zh-tw"]="標籤"}'
        static = 'stable = {en="Stable translation", ["zh-tw"]="穩定譯文"}'
        self.write(EXISTING, dynamic, static)
        self.base = self.commit("建立動態詞條基準")
        self.git("mv", "--", EXISTING, ADDED)
        pure = self.run_diff(self.commit("原樣改名"), "--strict-dynamic")
        self.assertEqual(pure.returncode, 0, pure.stderr)
        self.write(ADDED, "  " + dynamic, static)
        head = self.commit("編輯已改名的檔案")
        status = self.git("diff", "--name-status", "-M20%", self.base, head).split()[0]
        self.assertRegex(status, r"^R0[2-9][0-9]$")
        edited = self.run_diff(head, "--strict-dynamic")
        self.assertEqual(edited.returncode, 1, edited.stderr)
        self.assertIn(f'嚴格動態檢查：NOT VERIFIED {ADDED} return["label"]', edited.stderr)

    # Scenario：改名時互換兩個詞條的順序，Git 仍將相似度標為 100%。
    # Purpose：純改名須以檔案內容判定，避免改名且修改的檔案逃過嚴格檢查。
    def test_InterT79_strict_dynamic_checks_edited_rename_with_full_similarity(self):
        dynamic = 'label = {en=Unknown.label, ["zh-tw"]="標籤"}'
        static = 'stable = {en="Stable translation", ["zh-tw"]="穩定譯文"}'
        # 每列的逗號都保留，讓 Git 在重排行後仍計為 R100。
        self.write(EXISTING, dynamic, static + ",")
        self.base = self.commit("建立動態詞條基準")
        self.git("mv", "--", EXISTING, ADDED)
        self.write(ADDED, static, dynamic + ",")
        head = self.commit("改名並調整詞條順序")
        self.assertEqual(self.git("diff", "--name-status", "-M20%", self.base, head).split()[0], "R100")
        edited = self.run_diff(head, "--strict-dynamic")
        self.assertEqual(edited.returncode, 1, edited.stderr)
        self.assertIn("NOT VERIFIED 2 項；失敗 2 項", edited.stderr)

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
        self.assertEqual((result.returncode, result.stderr), (0, self.static_summary(0)))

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

    def test_InterT911_validates_unchanged_allowlist_references(self):
        self.write_allowlist({UNTOUCHED: ['return["missing"]']})
        self.base = self.commit("基準清單含失效的詞條參照")
        self.write(EXISTING, LEGACY, 'added = {en="Added", ["zh-tw"]="新增"}')
        head = self.commit("只修改其他本地化檔案")
        expected = f'{ALLOWLIST}: {UNTOUCHED} 找不到詞條 return["missing"]'
        result = self.run_diff(head)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn(expected, result.stderr)
        with self.assertRaises(LocalizationSyntaxError) as context:
            lint_changes(self.git, self.base)
        self.assertEqual(str(context.exception), expected)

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
            self.static_summary(0, 1).rstrip(),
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
