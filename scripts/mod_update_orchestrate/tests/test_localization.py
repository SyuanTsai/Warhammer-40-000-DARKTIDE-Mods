import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from scripts.test_env import resolve_luajit

from scripts.mod_update_orchestrate.loc_layout import (
    decode_lua_string, preserve_layout, unwrap_literal_outer_double_quotes,
)
from scripts.mod_update_orchestrate import localization
from scripts.mod_update_orchestrate.localization import Localization, LocalizationError, read_json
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


class SkillOutputTests(unittest.TestCase):
    # Scenario: 任一 Skill 本地化入口執行前，MOD resolver 找不到 LuaJIT。
    # Purpose: 提供修復指令，並在 PowerShell 啟動前阻擋。
    def test_UnitT05_requires_resolved_luajit_before_starting_skill(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        loc = Localization(root, root / "run", root, root / "skill", "mods/Example",
                           "base", "nexus-123", root / "cache")
        with (patch("scripts.test_env.resolve_luajit", return_value=None),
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
print('{"result":"passed"}')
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
        self.assertEqual((status, json.loads(result)), (3, {"result": "passed"}))
        self.assertRegex(lines, r"\d{4}-\d{2}-\d{2}T[^ ]+ Skill test.*workset started")
        self.assertIn("late diagnostic", lines)
        self.assertIn("failure [已遮蔽]", lines)
        self.assertNotIn("fake-test-secret", lines)
        self.assertTrue(all(call.kwargs.get("flush") for call in logged.call_args_list))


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
            return {"result": "passed"}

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

        def skill_step(script, *args):
            if script == "Apply-LocalizationWorkset":
                self.staged.write_bytes(UPSTREAM.encode("utf-8"))
            return {"result": "passed"}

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
                with patch.object(self.loc, "powershell", return_value={"result": "passed"}):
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
            return {"result": "passed"}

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
