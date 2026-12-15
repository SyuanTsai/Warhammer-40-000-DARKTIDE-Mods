import json
import tempfile
import unittest
from pathlib import Path

from scripts.localization_lint.runtime import DEFAULT_MOODS
from scripts.mod_update_orchestrate.mood_patch import (
    mood_name_entries, reapply_mood_name_patch, write_mood_list_evidence,
)

# 上游 VFX Swapper 678 的 mood 迴圈只有 en 與 zh-cn。
UPSTREAM = '''local localizations = {
\ttitle = { en = "VFX Swapper", ["zh-tw"] = "特效切換" },
}

local MoodSettings = require("scripts/settings/camera/mood/mood_settings")

for mood_type, _ in pairs(MoodSettings.mood_types) do
\tlocal label = string.gsub(mood_type, "_", " ")
\tlocalizations["hide_mood_vfx_" .. mood_type] = {
\t\ten = "Disable " .. label,
\t\t["zh-cn"] = "禁用" .. label,
\t}
end

return localizations
'''
NAME_TABLE = '''local mood_names_zh_tw = {
\tknocked_down = "被擊倒",
\t["zealot_combat_ability_dash"] = "有信者之怒",
}'''
ZH_TW_LINE = '\t\t["zh-tw"] = "停用 " .. (mood_names_zh_tw[mood_type] or label),\n'
# OLD 是 Mods 既有的私人 patch：名稱表與迴圈內的 zh-tw 欄位。
OLD = UPSTREAM.replace("for mood_type", NAME_TABLE + "\n\nfor mood_type").replace(
    '\t\t["zh-cn"] = "禁用" .. label,\n', '\t\t["zh-cn"] = "禁用" .. label,\n' + ZH_TW_LINE)


class ReapplyMoodNamePatchTests(unittest.TestCase):
    # Scenario: 上游只更新了其他欄位，mood 迴圈形狀不變。
    # Purpose: 私人 patch 原樣重套後，NEW 與 OLD 的 mood 區段逐位元組相同。
    def test_InterT832R5_reappliesOldPatchToUpstreamLoop(self):
        new = UPSTREAM.replace('"特效切換"', '"特效切換器"').encode("utf-8")
        result = reapply_mood_name_patch(OLD.encode("utf-8"), new)
        self.assertEqual(result, OLD.replace('"特效切換"', '"特效切換器"').encode("utf-8"))

    # Scenario: 上游檔案改用 CRLF，OLD 是 LF。
    # Purpose: 重套內容跟隨 NEW 的換行，不產生混合換行。
    def test_InterT832R5_followsNewCrlf(self):
        new = UPSTREAM.replace("\n", "\r\n").encode("utf-8")
        result = reapply_mood_name_patch(OLD.encode("utf-8"), new)
        self.assertEqual(result, OLD.replace("\n", "\r\n").encode("utf-8"))

    # Scenario: 任一處形狀不符。
    # Purpose: 不猜測、不部分重套，NEW 原樣交給 Skill 阻擋。
    def test_InterT832R5_leavesNewUnchangedWhenShapeDiffers(self):
        old = OLD.encode("utf-8")
        cases = {
            "upstream zh-cn text changed": (old, UPSTREAM.replace('"禁用"', '"关闭"')),
            "upstream loop body grew": (old, UPSTREAM.replace("\tlocal label", "\tlocal unused = 1\n\tlocal label")),
            "upstream already has names": (old, UPSTREAM.replace("for mood_type", "local mood_names_zh_tw = {}\nfor mood_type")),
            "upstream loop is nested": (old, UPSTREAM.replace("for mood_type", "\tfor mood_type")),
            "two upstream loops": (old, UPSTREAM.replace("return localizations", UPSTREAM.split("local MoodSettings")[1])),
            "mixed newlines": (old, UPSTREAM.replace("\n", "\r\n", 1)),
            "OLD has no name table": (UPSTREAM.encode("utf-8"), UPSTREAM),
            "OLD has no zh-tw field": (OLD.replace(ZH_TW_LINE, "").encode("utf-8"), UPSTREAM),
            "OLD has two zh-tw fields": (OLD.replace(ZH_TW_LINE, ZH_TW_LINE * 2).encode("utf-8"), UPSTREAM),
            "OLD missing": (None, UPSTREAM),
        }
        for case, (before, after) in cases.items():
            with self.subTest(case=case):
                new = after.encode("utf-8")
                self.assertIs(reapply_mood_name_patch(before, new), new)


class MoodListEvidenceTests(unittest.TestCase):
    # Scenario: 名稱表只有字面名稱與字串值。
    # Purpose: 名稱對照取自檔內私人 patch，供 Skill 比對候選。
    def test_InterT832R5_readsLiteralNameTable(self):
        self.assertEqual(mood_name_entries(OLD.encode("utf-8")),
                         {"knocked_down": "被擊倒", "zealot_combat_ability_dash": "有信者之怒"})
        for case, table in {
            "computed value": NAME_TABLE.replace('"被擊倒"', '"被" .. "擊倒"'),
            "duplicate name": NAME_TABLE.replace("}", '\tknocked_down = "倒地",\n}'),
            "escaped value": NAME_TABLE.replace('"被擊倒"', '"被\\"擊倒"'),
        }.items():
            with self.subTest(case=case):
                self.assertIsNone(mood_name_entries(OLD.replace(NAME_TABLE, table).encode("utf-8")))

    # Scenario: 重套後的 NEW 含 mood 迴圈。
    # Purpose: 寫出 Skill 讀取的 mood 清單與對照表；缺名稱者不列入，交由 Skill 判定不完整。
    def test_InterT832R5_writesMoodListEvidence(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary) / "mood-list"
            path = write_mood_list_evidence(directory, OLD.encode("utf-8"),
                                            ["knocked_down", "zealot_combat_ability_dash", "new_mood"])
            self.assertEqual(path, directory / "map.json")
            self.assertEqual((directory / "mood_settings.lua").read_text(encoding="utf-8"),
                             "return { mood_types = { knocked_down = 1, zealot_combat_ability_dash = 2, new_mood = 3 } }\n")
            mapping = json.loads(path.read_text(encoding="utf-8"))
            self.assertEqual(mapping, {
                "schemaVersion": 1, "sourcePath": "mood_settings.lua",
                "entries": {"knocked_down": "被擊倒", "zealot_combat_ability_dash": "有信者之怒"},
            })

    # Scenario: 一般 MOD 沒有 mood 迴圈。
    # Purpose: 不寫任何證據，也不傳 -DynamicListMapPath。
    def test_InterT832R5_skipsFilesWithoutMoodLoop(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary) / "mood-list"
            self.assertIsNone(write_mood_list_evidence(directory, b"return { a = { en = 'A' } }\n"))
            self.assertFalse(directory.exists())


if __name__ == "__main__":
    unittest.main()


VFX_SWAPPER_LOCALIZATION = (Path(__file__).resolve().parents[3] / "Warhammer 40,000 DARKTIDE" / "mods" / "vfx_swapper"
                            / "scripts" / "mods" / "vfx_swapper" / "vfx_swapper_localization.lua")


class MoodListLockTests(unittest.TestCase):
    # Scenario: 固定的 DEFAULT_MOODS 與 repo 內 VFX Swapper 實際的 mood_names_zh_tw 名稱表。
    # Purpose: 任一邊新增或移除 mood 都要讓 CI 失敗，並列出兩邊各自多出的鍵（SYP-870）。
    def test_UnitT870_default_moods_match_vfx_swapper_name_table(self):
        entries = mood_name_entries(VFX_SWAPPER_LOCALIZATION.read_bytes())
        self.assertIsNotNone(entries, "VFX Swapper 的 mood_names_zh_tw 名稱表不存在或不是純字面值")
        listed, named = set(DEFAULT_MOODS), set(entries)
        self.assertEqual(len(DEFAULT_MOODS), len(listed), "DEFAULT_MOODS 有重複名稱")
        self.assertTrue(
            listed == named,
            f"DEFAULT_MOODS 與 VFX Swapper 名稱表不一致：只在 DEFAULT_MOODS {sorted(listed - named)}；"
            f"只在名稱表 {sorted(named - listed)}",
        )
