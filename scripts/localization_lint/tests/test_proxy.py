import contextlib
import io
import os
from pathlib import Path
import time
import unittest
from unittest.mock import patch

from scripts.test_env import resolve_luajit

from scripts.localization_lint.__main__ import main
from scripts.localization_lint.runtime import (
    LocalizationValidationError, compare_localizations, dynamic_diagnostics, dynamic_length_sites, load_localization,
    validate_survival,
)


MOOD_SOURCE = b'''local m = require("scripts/settings/camera/mood/mood_settings")
local t = {}; for name in pairs(m.mood_types) do
t["mood_" .. name] = {en=name, ["zh-tw"]="TW"} end; return t'''


class ProxyTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        luajit = resolve_luajit()
        if luajit is None and os.environ.get("DARKTIDE_ALLOW_NO_LUAJIT") == "1":
            raise unittest.SkipTest(
                "已明確允許缺少 LuaJIT（DARKTIDE_ALLOW_NO_LUAJIT=1）"
            )
        if luajit is None:
            raise AssertionError("找不到 LuaJIT，請執行 python -m scripts.test_env 檢查")

    # Scenario: Missing globals, mod methods and modules are chained and formatted.
    # Purpose: Missing game APIs must not abort loading or lose provenance.
    def test_InterT10_lazy_dependencies_are_marked_at_values(self):
        loaded = load_localization(b'''local mod = get_mod("Example")
mod:add_global_localize_strings({}); Unknown:unused()
local api = require("scripts/example")
return {plain={en="Plain", ["zh-tw"]="TW"},
global={en=tostring(Color.blue(255)[2]) .. " tail"},
method={en=mod:unknown().label},
module={en="prefix " .. api.foo():bar().label},
formatted={en=string.format("%d", Color.red()[2])}}''')
        self.assertEqual(loaded['return["plain"]']['["en"]'], ("string", "Plain"))
        for key, origin in (("global", "Color"), ("method", "unknown"),
                            ("module", "scripts/example"), ("formatted", "Color")):
            kind, value = loaded[f'return["{key}"]']['["en"]']
            self.assertEqual(kind, "proxy")
            self.assertIn(origin, value)

    # Scenario: A localization helper highlights translated text with the game warning color.
    # Purpose: Keep the three locales and their formatting tokens statically verifiable.
    def test_InterT11_input_color_formats_known_localization(self):
        source = '''local input = require("scripts/managers/input/input_utils")
local function highlight(text)
    return input.apply_color_to_input_text(text, Color["terminal_text_warning_light"](255, true))
end
return {tooltip={en=highlight("Press Once") .. " %s",
                 ["zh-cn"]=highlight("按一次") .. " %s",
                 ["zh-tw"]=highlight("按一次") .. " %s"}}'''
        key = 'return["tooltip"]'
        loaded = load_localization(source.encode("utf-8"))
        for locale, text in (("en", "Press Once"), ("zh-cn", "按一次"), ("zh-tw", "按一次")):
            with self.subTest(locale=locale):
                self.assertEqual(loaded[key][f'["{locale}"]'],
                                 ("string", "{#color(255,170,30)}" + text + "{#reset()} %s"))
        with self.assertRaisesRegex(LocalizationValidationError, "tooltip"):
            validate_survival(source.encode("utf-8"), source.replace(
                '["zh-tw"]=highlight("按一次") .. " %s"', '').encode("utf-8"))

    # Scenario: The formatter receives an unresolved color or an unresolved text value.
    # Purpose: Preserve the unverified result and its source for inputs outside the concrete model.
    def test_InterT12_input_color_preserves_unverified_inputs(self):
        source = b'''local input = require("scripts/managers/input/input_utils")
return {unknown_color={en=input.apply_color_to_input_text("Label", Color.blue(255, true))},
        unknown_text={en=input.apply_color_to_input_text(Unknown.text,
                        Color.terminal_text_warning_light(255, true))},
        unsupported_color_form={en=input.apply_color_to_input_text("Label",
                               Color.terminal_text_warning_light(255, false))}}'''
        loaded = load_localization(source)
        for key, dependency in (("unknown_color", "Color.blue"), ("unknown_text", "Unknown.text"),
                                ("unsupported_color_form", "terminal_text_warning_light")):
            with self.subTest(key=key):
                kind, origin = loaded[f'return["{key}"]']['["en"]']
                self.assertEqual(kind, "proxy")
                self.assertIn(dependency, origin)

    # Scenario: A MOD selects named game colors through a localization helper.
    # Purpose: Verify colored labels and keep unsupported palette entries unverified.
    def test_InterT13_game_palette_formats_localization_labels(self):
        source = b'''local function colored(name, text)
    local color = Color[name](255, true)
    return string.format("{#color(%d,%d,%d)}%s{#reset()}", color[2], color[3], color[4], text)
end
return {salmon={en=colored("light_salmon", "Buff")},
        red={en=colored("ui_red_light", "Buff")},
        green={en=colored("citadel_nurgling_green", "Buff")},
        unknown={en=colored("not_a_game_color", "Buff")}}'''
        entries = load_localization(source)
        for key, rgb in (("salmon", "255,160,122"), ("red", "255,54,36"), ("green", "132,156,99")):
            with self.subTest(color=key):
                self.assertEqual(entries[f'return["{key}"]']['["en"]'],
                                 ("string", f"{{#color({rgb})}}Buff{{#reset()}}"))
        kind, provenance = entries['return["unknown"]']['["en"]']
        self.assertEqual(kind, "proxy")
        self.assertIn("Color.not_a_game_color", provenance)

    # Scenario: A notification highlights the text inside brackets in every locale.
    # Purpose: Verify the real game color and detect loss of the formatted zh-tw message.
    def test_InterT14_terminal_corner_color_formats_notifications(self):
        source = '''local color = Color.terminal_corner_selected(255, true)
local format = string.format("{#color(%d,%d,%d)}%%s{#reset()}", color[2], color[3], color[4])
local function highlight(text)
    return string.format(format, text)
end
local notification = {en="[Stimm] is ready! %s", ["zh-tw"]="[興奮劑]已就緒！ %s"}
for language, text in pairs(notification) do
    notification[language] = string.gsub(text, "%[(.-)%]", highlight)
end
return {notification=notification}'''
        entries = load_localization(source.encode("utf-8"))
        key = 'return["notification"]'
        self.assertEqual(entries[key]['["en"]'],
                         ("string", "{#color(250,189,73)}Stimm{#reset()} is ready! %s"))
        self.assertEqual(entries[key]['["zh-tw"]'],
                         ("string", "{#color(250,189,73)}興奮劑{#reset()}已就緒！ %s"))
        with self.assertRaisesRegex(LocalizationValidationError, "notification"):
            validate_survival(source.encode("utf-8"), source.replace(
                ', ["zh-tw"]="[興奮劑]已就緒！ %s"', '').encode("utf-8"))

    # Scenario: Proxy strings pass through table.concat, and API calls create keys.
    # Purpose: Concatenation preserves provenance and distinct call inputs keep keys distinct.
    def test_InterT15_table_concat_and_call_arguments_preserve_sources(self):
        loaded = load_localization(b'''Mods.lua.io.unknown:unused()
local api=require("game")
return {joined={en=table.concat({"prefix", api.label}, " ")},
[api.key("a")]={en="A"}, [api.key("b")]={en="B"}}''')
        self.assertEqual(loaded['return["joined"]']['["en"]'][0], "proxy")
        self.assertIn("game", loaded['return["joined"]']['["en"]'][1])
        self.assertEqual(sum(key.startswith('return[proxy:') for key in loaded), 2)

    # Scenario: Only one field is dynamic and an adjacent translation is removed.
    # Purpose: CLI diagnoses key/source without load failure; static checks survive.
    def test_InterT20_diagnostics_are_per_key_and_static_loss_still_fails(self):
        source = b'return {dynamic={en=Unknown.label}, plain={en="P", ["zh-tw"]="TW"}}'
        stderr = io.StringIO()
        with patch("scripts.localization_lint.Path.read_bytes", return_value=source), \
                contextlib.redirect_stderr(stderr):
            self.assertEqual(main(["example_localization.lua"]), 0)
        for text in ("example_localization.lua", "dynamic", "Unknown.label", "動態內容無法驗證"):
            self.assertIn(text, stderr.getvalue())
        with self.assertRaisesRegex(LocalizationValidationError, "plain.*zh-tw"):
            validate_survival(source, source.replace(b', ["zh-tw"]="TW"', b''))

    # Scenario: A missing API is used as a key, or an unused function is captured.
    # Purpose: Helpers/proxy tables must not be recursively validated as localization.
    def test_InterT30_proxy_keys_and_helper_functions_load(self):
        loaded = load_localization(b'''local mod=get_mod("Example")
mod.helper=function() end
local settings=mod:io_dofile("settings")
return {[settings.Enable]={en="Enable", ["zh-tw"]="TW"}}''')
        self.assertTrue(any("settings" in key and "Enable" in key for key in loaded))

    # Scenario：LoadoutMonitor 迭代 io_dofile 回傳的 class_index 以產生職業名稱。
    # Purpose：未知的職業清單須列為未驗證，並在嚴格模式下使檢查失敗。
    def test_InterT31_loadoutmonitor_class_lookup_iteration_is_unverified(self):
        source = b'''local mod = get_mod("LoadoutMonitor")
local datalookup = mod:io_dofile("LoadoutMonitor/scripts/mods/LoadoutMonitor/LoadoutMonitor_lookup")
local loc = {}
for _, class in pairs(datalookup.class_index) do
    loc["game_class_name_" .. class] = {en=class}
end
return loc
'''
        for options, status in (([], 0), (["--strict-dynamic"], 1)):
            stderr = io.StringIO()
            with self.subTest(options=options), \
                    patch("scripts.localization_lint.Path.read_bytes", return_value=source), \
                    contextlib.redirect_stderr(stderr):
                self.assertEqual(main([*options, "example_localization.lua"]), status)
                self.assertIn(f"NOT VERIFIED 1 項；失敗 {status} 項", stderr.getvalue())
                self.assertIn("pairs(io_dofile(LoadoutMonitor/scripts/mods/LoadoutMonitor/"
                              "LoadoutMonitor_lookup).class_index)", stderr.getvalue())

    # Scenario：詞條的 key 來自 proxy，英中欄位皆為靜態字串。
    # Purpose：直接檢查也須列出動態 key，嚴格模式須計入這一項。
    def test_InterT32_dynamic_key_is_unverified(self):
        source = 'return {[Unknown.key] = {en="A", ["zh-tw"]="譯文"}}'.encode()
        stderr = io.StringIO()
        with patch("scripts.localization_lint.Path.read_bytes", return_value=source), \
                contextlib.redirect_stderr(stderr):
            self.assertEqual(main(["--strict-dynamic", "example_localization.lua"]), 1)
        self.assertIn("NOT VERIFIED 1 項；失敗 1 項", stderr.getvalue())
        self.assertIn("return[proxy:global.Unknown.key]", stderr.getvalue())

    def test_InterT321_returned_tables_are_counted_once_under_return_path(self):
        source = '''local row = {en="A", ["zh-tw"]="譯文"}
local t = {a=row, [Unknown.key]={en="B", ["zh-tw"]=Unknown.tw}}
local alias = t
return alias
'''.encode()
        stderr = io.StringIO()
        with patch("scripts.localization_lint.Path.read_bytes", return_value=source), \
                contextlib.redirect_stderr(stderr):
            self.assertEqual(main(["--strict-dynamic", "example_localization.lua"]), 1)
        self.assertIn("已驗證 1 個欄位；NOT VERIFIED 2 項；失敗 2 項", stderr.getvalue())
        self.assertNotIn('local["', stderr.getvalue())
        self.assertIn('return[proxy:global.Unknown.key] 欄位 ["zh-tw"]', stderr.getvalue())

    # Scenario：table.merge 與 table.append 分別接收 proxy 作為來源或目標。
    # Purpose：兩個參數位置的動態內容都須列入未驗證診斷。
    def test_InterT34_table_helpers_report_proxy_arguments(self):
        source = b'''table.merge({}, Unknown.merge_source)
table.merge(Unknown.merge_target, {})
table.append({}, Unknown.append_source)
table.append(Unknown.append_target, {})
return {}'''
        stderr = io.StringIO()
        with patch("scripts.localization_lint.Path.read_bytes", return_value=source), \
                contextlib.redirect_stderr(stderr):
            self.assertEqual(main(["example_localization.lua"]), 0)
        self.assertIn("NOT VERIFIED 4 項；失敗 0 項", stderr.getvalue())
        for operation in ("merge", "append"):
            for argument in ("source", "target"):
                self.assertIn(f"table.{operation}(global.Unknown.{operation}_{argument})", stderr.getvalue())

    # Scenario：兩個就地合併函式各自接收 proxy 作為來源或目標。
    # Purpose：空表接收動態來源時，仍須保留診斷並在嚴格模式下失敗。
    def test_InterT35_in_place_merge_helpers_report_proxy_arguments(self):
        source = b'''table.merge_recursive({}, Unknown.recursive_source)
table.merge_recursive(Unknown.recursive_target, {})
table.add_missing({}, Unknown.missing_source)
table.add_missing(Unknown.missing_target, {})
return {}
'''
        for options, status, failures in (([], 0, 0), (["--strict-dynamic"], 1, 4)):
            stderr = io.StringIO()
            with self.subTest(options=options), \
                    patch("scripts.localization_lint.Path.read_bytes", return_value=source), \
                    contextlib.redirect_stderr(stderr):
                self.assertEqual(main([*options, "example_localization.lua"]), status)
                self.assertIn(f"NOT VERIFIED 4 項；失敗 {failures} 項", stderr.getvalue())
                for operation, name in (("merge_recursive", "recursive"), ("add_missing", "missing")):
                    for argument in ("source", "target"):
                        self.assertIn(f"table.{operation}(global.Unknown.{name}_{argument})", stderr.getvalue())

    # Scenario：一般表格在受控載入時執行 150000 次 next。
    # Purpose：proxy 的分派開銷不應耗盡一般表格原有的指令預算。
    def test_InterT36_native_next_fits_instruction_budget(self):
        loaded = load_localization(b'''local t = {label = {en="A"}}
for i = 1, 150000 do next(t) end
return t''')
        self.assertEqual(loaded['return["label"]']['["en"]'], ("string", "A"))
        self.assertEqual(loaded.unverified_sites, [])

    def test_InterT361_repeated_unknown_registration_fits_instruction_budget(self):
        source = '''local x = {a = {en="A", ["zh-tw"]="譯文"}}
for i = 1, 20 do x = {nested = x} end
for i = 1, 5000 do Unknown.register(x) end
Unknown.register(x)
return {}
'''.encode()
        loaded = load_localization(source)
        self.assertEqual(sorted(loaded.unverified_sites), [
            ("unverified_call", "global.Unknown.register", 3),
            ("unverified_call", "global.Unknown.register", 4),
        ])

    def test_InterT362_unknown_registration_rechecks_mutated_argument(self):
        loaded = load_localization(b'''local x = {}
for i = 1, 2 do
    Unknown.register(x)
    x.label = {en="A"}
end
return {}
''')
        self.assertEqual(loaded.unverified_sites, [("unverified_call", "global.Unknown.register", 3)])

    # Scenario：就地合併含有既有子表、純量和新增子表的具體資料。
    # Purpose：確認回傳原表、遞迴覆寫與複製，以及僅補缺項的語意。
    def test_InterT37_in_place_merge_helpers_match_darktide(self):
        loaded = load_localization(b'''local row = {en="Old", fr="Original"}
local dst = {entry=row, replace={old=true}, new=false}
local src = {entry={en="Updated", de="Neu"}, replace=0, new={child={en="New"}}}
assert(table.merge_recursive(dst, src) == dst)
assert(dst.entry == row and row.en == "Updated" and row.fr == "Original" and row.de == "Neu")
assert(dst.replace == 0)
assert(dst.new ~= src.new and dst.new.child ~= src.new.child and dst.new.child.en == "New")
assert(src.entry.fr == nil)
local cycle = {}
cycle.self = cycle
local merged = table.merge_recursive({}, cycle)
assert(merged.self == merged)
cycle.self, merged.self = nil, nil
local defaults = {entry={it="Nuovo"}, disabled=true, added={en="Added"}}
dst.disabled = false
assert(table.add_missing(dst, defaults) == dst)
assert(dst.entry == row and row.it == nil and dst.disabled == false and dst.added == defaults.added)
return {entry=dst.entry, added=dst.added}
''')
        self.assertEqual(loaded['return["entry"]']['["en"]'], ("string", "Updated"))
        self.assertEqual(loaded['return["added"]']['["en"]'], ("string", "Added"))
        self.assertEqual(loaded.unverified_sites, [])

    # Scenario：local 輔助表以 zh-tw 存放引號對等具體子表（Radar 的 _name_quote_marks）。
    # Purpose：不誤判為非字串譯文，子表字串仍以 local 路徑記錄；回傳詞條的型別規則不變。
    def test_InterT39_local_helper_zh_tw_table_is_flattened(self):
        loaded = load_localization('''local marks = {en={"", ""}, ["zh-tw"]={"「", "」"}}
local function quoted(lang, name) return marks[lang][1] .. name .. marks[lang][2] end
return {label={en="A", ["zh-tw"]=quoted("zh-tw", "譯文")}}'''.encode())
        self.assertEqual(loaded['return["label"]']['["zh-tw"]'], ("string", "「譯文」"))
        self.assertEqual(loaded['local["marks"]["zh-tw"]']['[1]'], ("string", "「"))
        self.assertEqual(loaded['local["marks"]["zh-tw"]']['[2]'], ("string", "」"))
        self.assertNotIn('["zh-tw"]', loaded['local["marks"]'])
        with self.assertRaisesRegex(LocalizationValidationError, "必須是字串"):
            load_localization(b'return {broken = {en="A", ["zh-tw"]={"x"}}}')
        source = '''local marks = {en={"", ""}, ["zh-tw"]={"「", "」"}}
return {label={en="A", ["zh-tw"]="譯文"}}'''.encode()
        validate_survival(source, source)
        with self.assertRaisesRegex(LocalizationValidationError, r'local\["marks"\]\["zh-tw"\] 欄位 \[2\]'):
            validate_survival(source, source.replace("」".encode(), b""))

    # Scenario：列舉 proxy 之後，執行期或回傳表的型別驗證失敗。
    # Purpose：直接檔案模式仍須彙整失敗前已收集的 proxy 診斷。
    def test_InterT38_direct_load_failure_retains_proxy_diagnostics(self):
        for tail, error in (
            ('error("測試中止")'.encode(), "測試中止"),
            (b'return {broken = {en="A", ["zh-tw"]=false}}', "必須是字串"),
        ):
            source = b'local k = next(Unknown.rows)\n' + tail
            stderr = io.StringIO()
            with self.subTest(error=error), \
                    patch("scripts.localization_lint.Path.read_bytes", return_value=source), \
                    contextlib.redirect_stderr(stderr):
                self.assertEqual(main(["example_localization.lua"]), 1)
                self.assertIn(error, stderr.getvalue())
                self.assertIn("NOT VERIFIED 1 項；失敗 1 項", stderr.getvalue())
                self.assertIn("next(global.Unknown.rows)", stderr.getvalue())

    # Scenario: Environment, explicit arguments and the CLI supply complete moods.
    # Purpose: No hard-coded default silently discards newly introduced moods.
    def test_InterT40_moods_environment_argument_and_cli(self):
        with patch.dict(os.environ, {"SYP_MOOD_TYPES": "custom_a,custom_b"}):
            self.assertIn('return["mood_custom_b"]', load_localization(MOOD_SOURCE))
            explicit = load_localization(MOOD_SOURCE, mood_types=("explicit",))
            self.assertIn('return["mood_explicit"]', explicit)
            self.assertNotIn('return["mood_custom_a"]', explicit)
            with patch("scripts.localization_lint.__main__.lint_paths") as lint:
                self.assertEqual(main(["--mood-types", "new_a,new_b", "a_localization.lua"]), 0)
                self.assertEqual(lint.call_args.kwargs["mood_types"], ("new_a", "new_b"))

    # Scenario: The same generator is evaluated with added or removed moods.
    # Purpose: Both directions of list drift must be reported, including additions.
    def test_InterT50_same_prefix_reports_added_and_removed_moods(self):
        old = load_localization(MOOD_SOURCE, mood_types=("a", "b"))
        new = load_localization(MOOD_SOURCE, mood_types=("a", "c"))
        with self.assertRaisesRegex(LocalizationValidationError, "(?s)mood_b.*mood_c"):
            compare_localizations(old, new, old_source=MOOD_SOURCE, new_source=MOOD_SOURCE)
        with self.assertRaisesRegex(LocalizationValidationError, r"mood_types 清單改變.*新增 \['c'\]"):
            validate_survival(MOOD_SOURCE, MOOD_SOURCE, old_mood_types=("a",), new_mood_types=("a", "c"))

    # Scenario: A generator filters out a newly injected mood in both revisions.
    # Purpose: Input-list drift must be reported even when generated keys coincide.
    def test_InterT55_filtered_mood_list_drift_is_reported(self):
        source = MOOD_SOURCE.replace(b't["mood_"', b'if name == "a" then t["mood_"')
        source = source.replace(b'end; return', b'end end; return')
        with self.assertRaisesRegex(LocalizationValidationError, "mood_types.*c"):
            validate_survival(source, source, old_mood_types=("a",), new_mood_types=("a", "c"))

    # Scenario: A dynamic-key generator keeps every old key and adds new ones.
    # Purpose: Additions cannot lose OLD zh-TW, so they pass; any removal is still blocked.
    def test_InterT56_dynamic_key_additions_only_pass_but_removals_block(self):
        def source(names):
            listed = ", ".join(f'"{name}"' for name in names)
            return (f'local t = {{}}\nfor _, n in ipairs({{{listed}}}) do\n'
                    f'    t["x_" .. n] = {{en = n, ["zh-tw"] = "甲" .. n}}\nend\nreturn t\n').encode()
        self.assertEqual(validate_survival(source(["a"]), source(["a", "b"])), [])
        with self.assertRaisesRegex(LocalizationValidationError, "(?s)動態 key 清單改變.*x_a"):
            validate_survival(source(["a", "b"]), source(["b", "c"]))

    # Scenario: Only a comment mentions a dynamic-key generator, and upstream removes a static key.
    # Purpose: Commented-out code generates no keys, so the removal is reported as deleted, not blocked (SYP-739).
    def test_InterT58_commented_generator_prefix_does_not_block_static_removal(self):
        for comment in (b'-- t["group_" .. id] = {...}\n', b'--[==[ t["group_" .. id] ]==]\n'):
            old = comment + 'return {group_a={en="A", ["zh-tw"]="甲"}, group_b={en="B", ["zh-tw"]="乙"}}\n'.encode()
            new = comment + 'return {group_b={en="B", ["zh-tw"]="乙"}, group_c={en="C", ["zh-tw"]="丙"}}\n'.encode()
            with self.subTest(comment=comment):
                self.assertEqual(validate_survival(old, new), ['return["group_a"]'])

    # Scenario: A real generator's prefix string itself contains "--" and loses an instance.
    # Purpose: Comment stripping must not treat "--" inside a string as a comment; the drop still blocks.
    def test_InterT59_generator_prefix_containing_dashes_still_blocks(self):
        def source(names):
            listed = ", ".join(f'"{name}"' for name in names)
            return (f'local t = {{}}\nfor _, n in ipairs({{{listed}}}) do\n'
                    f'    t["x--" .. n] = {{en = n, ["zh-tw"] = "甲" .. n}} -- trailing note\nend\nreturn t\n').encode()
        with self.assertRaisesRegex(LocalizationValidationError, "(?s)動態 key 清單改變.*x--a"):
            validate_survival(source(["a", "b"]), source(["b", "c"]))

    # Scenario: A CR-only source has a line comment followed by a real generator that loses an instance.
    # Purpose: A line comment ends at CR as in Lua, so the generator after it is still scanned and blocks.
    def test_InterT59a_line_comment_ends_at_carriage_return(self):
        def source(names):
            listed = ", ".join(f'"{name}"' for name in names)
            return (f'-- header note\rlocal t = {{}}\rfor _, n in ipairs({{{listed}}}) do\r'
                    f'    t["x_" .. n] = {{en = n, ["zh-tw"] = "甲" .. n}}\rend\rreturn t\r').encode()
        with self.assertRaisesRegex(LocalizationValidationError, "(?s)動態 key 清單改變.*x_a"):
            validate_survival(source(["a", "b"]), source(["b", "c"]))

    # Scenario: A short string continues across an escaped newline (CRLF, LF, CR) or a \\z escape,
    # and its next line starts with "--", followed by a real generator that loses an instance.
    # Purpose: String continuations are not comments, so the generator is still scanned and blocks.
    def test_InterT59b_escaped_newline_in_string_is_not_a_comment(self):
        for newline in ("\r\n", "\n", "\r"):
            for escape in ("\\", "\\z"):
                def source(names, newline=newline, escape=escape):
                    listed = ", ".join(f'"{name}"' for name in names)
                    return (f'local t = {{}}\nlocal note = "header{escape}{newline}--continued"; '
                            f'for _, n in ipairs({{{listed}}}) do t["x_" .. n] = {{en = n, ["zh-tw"] = "甲" .. n}} end\n'
                            f'return t\n').encode()
                with self.subTest(newline=newline, escape=escape), \
                        self.assertRaisesRegex(LocalizationValidationError, "(?s)動態 key 清單改變.*x_a"):
                    validate_survival(source(["a", "b"]), source(["b", "c"]))

    # Scenario: A loop is driven by the length of an io_dofile result or of an undeclared global.
    # Purpose: LuaJIT ignores __len on tables, so the sandbox sees 0 rows; the site must be NOT VERIFIED
    # (a strict failure), never silently zero (SYP-737 lint-proxy-length-and-io-dofile-generators).
    def test_InterT66_length_of_dynamic_source_is_not_verified(self):
        sources = {
            "#src": b'local mod = get_mod("P")\nlocal src = mod:io_dofile("P/data")\nlocal t = {}\n'
                    b'for i = 1, #src do t["row_" .. i] = {en = "Row"} end\nreturn t\n',
            "#Unknown": b'local t = {}\nif #Unknown.rows == 0 then t.empty = {en = "Empty"} end\nreturn t\n',
        }
        for subject, source in sources.items():
            with self.subTest(subject=subject):
                items = [item for item in dynamic_diagnostics(load_localization(source))
                         if "取長度" in item.reason]
                self.assertEqual(len(items), 1, items)
                self.assertIn(subject, items[0].subject)
                self.assertTrue(items[0].strict_failure)

    # Scenario: `#` on a local table literal, a function parameter, inside a string, or in a comment.
    # Purpose: Only possibly-dynamic sources are reported; ordinary code and {#color} markup stay quiet.
    def test_InterT67_length_of_static_values_is_not_reported(self):
        source = (b'local rows = {"a", "b"}\nlocal function count(list) return #list end\n'
                  b'-- #Commented\nlocal t = {}\nfor i = 1, #rows do t["r" .. i] = {en = "{#color(1,2,3)}R{#reset()}"} end\n'
                  b't.n = {en = tostring(count(rows))}\nreturn t\n')
        self.assertEqual([item for item in dynamic_diagnostics(load_localization(source))
                          if "取長度" in item.reason], [])
        # 同一行的 require 不污染前一個敘述；其他作用域的同名 require 繫結不污染這裡。
        for quiet in (b'local rows = {"a", "b"}; local api = require("game")\nlocal n = #rows\n',
                      b'local function helper()\n  local rows = require("game")\n  return rows\nend\n'
                      b'local rows = {"a", "b"}\nlocal n = #rows\n',
                      b'local rows = {"a"}\nlocal function helper()\n  local rows = require("game")\n  return rows\nend\n'
                      b'local n = #rows\n',
                      # 大括號裡的 loader 只讓元素成為 proxy，表格長度已知（Codex 4929221012）。
                      b'local rows = {require("game")}\nlocal n = #rows\n',
                      # repeat 區塊的 local 在 until 條件內仍可見（Codex 4929221025）。
                      b'repeat local rows = {"a"} until #rows == 1\n',
                      # 多重賦值依位置對應初始式（Codex 4930055060）。
                      b'local rows, api = {"a", "b"}, require("game")\nlocal n = #rows\n',
                      # 數字字面值不是名稱（Codex 4930400235）；表格欄位鍵不是引用。
                      b'local rows = string.rep("x", 0x2)\nreturn #rows\n',
                      b'local t = {rows = {"a"}}\nreturn #t.rows\n',
                      # 沙盒的真實內建不是 proxy（Codex 4930585127）。
                      b'local rows = assert({"a", "b"})\nreturn #rows\n',
                      b'local rows = unpack({{"a", "b"}})\nreturn #rows\n',
                      # 巢狀函式內的 local 在其初始式結束後生效（Codex 4930585114）。
                      b'local api = {fn = function() local rows = {"a"}; return #rows end}\n',
                      # 同一區塊重新宣告是新繫結，舊別名的寫入不影響它（Codex 4932161994）。
                      b'local rows = {}; local alias = rows; local rows = {items = {"a"}}; '
                      b'alias.items = require("game")\nreturn #rows.items\n',
                      # 欄位鍵與 `=` 之間換行仍是欄位鍵（Codex 4932616206）。
                      b'local rows = {items\n = {"a"}}\nreturn #rows.items\n',
                      # 呼叫結果的成員不是參數的成員。
                      b'local function f(x) return {"a"} end\n'
                      b'local api = {rows = require("game")}; local rows = f(api).rows\nreturn #rows\n',
                      # 建構式內的函式本體有自己的作用域（Codex 4932863196）。
                      b'local root = {rows = {"a"}, count = function(list) return #list end}\nreturn #root.rows\n',
                      # 欄位鍵叫 require 不是 loader（Codex 4933746907）。
                      b'local rows = {require = {"a", "b"}}\nreturn #rows.require\n',
                      # 冒號方法的隱含 self（Codex 4933929804）；讀取叫 require 的成員（Codex 4933929817）。
                      b'local obj = {rows = {"a"}}; function obj:count() return #self.rows end\n',
                      b'local helper = {require = {"a"}}; local rows = helper.require\nreturn #rows\n',
                      # 不加分號的下一個敘述不屬於前一個初始式（Codex 4934120274）。
                      b'local x = 1 y = require("game")\nreturn #x\n',
                      # 同一區塊內無條件改指向別的表格，舊別名關係解除（Codex 4934333677）。
                      b'local rows = {items = {"a"}}; local alias = rows; alias = {}; alias.items = require("game")\n'
                      b'return #rows.items\n',
                      # `.` 之後換行的成員名稱不是獨立的全域（Codex 4934548527）。
                      b'local helper = {items = {"a"}}; local root = {rows = helper.\nitems}\nreturn #root.rows\n',
                      b'local helper = {items = {"a"}}; local rows = helper.\nitems\nreturn #rows\n',
                      # 無條件重新賦值取代舊的來源（Codex 4934773079）；多重賦值先求右側（Codex 4934773092）。
                      b'local rows = require("game"); rows = {"a"}\nreturn #rows\n',
                      b'local rows = {}; local alias = rows; rows, alias = {items = {"a"}}, rows; '
                      b'alias.items = require("game")\nreturn #rows.items\n',
                      # 左側成員目標寫進更新前的表格（Codex 4934969773）。
                      b'local rows = {}; rows, rows.items = {items = {"a"}}, require("game")\nreturn #rows.items\n',
                      # 遮蔽 loader 名稱的靜態繫結只是一般表格（Codex 4935367790）。
                      b'local require = {"a"}; local rows = require\nreturn #rows\n',
                      b'require = {"a"}\nlocal rows = require\nreturn #rows\n',
                      # 目標比初始式多時也要更新多出來的目標（Codex 4935607121）。
                      b'local rows = require("game"); local unused; unused, rows = {}; rows = rows or {"a"}\n'
                      b'return #rows\n',
                      # 括號內的複合運算式依 and/or 的可能結果判定，不看第一個名稱（Codex 4935786458）。
                      b'return {key = {en = tostring(#(Unknown and {"a"} or {"b"}))}}\n',
                      # 不會展開的初始式讓多出來的目標是 nil（Codex 4938112547）。
                      b'local unused, rows = {items = Unknown}; rows = rows or {items = {"a"}}\n'
                      b'return {key = {en = tostring(#rows.items)}}\n',
                      b'local rows = {items = require("game")}; local unused; unused, rows = (Unknown)\n'
                      b'rows = rows or {items = {"a"}}\nreturn #rows.items\n',
                      # 多出來的 nil 目標不和最後一個初始式成為別名（Codex 4938112547）。
                      b'local src = {items = {"a"}}; local a, rows; a, rows = src\nrows.items = Unknown\nreturn #src.items\n',
                      # 索引初始式只有一個值（Codex 4938311069）。
                      b'local src = {items = Unknown}; local unused, rows = src["items"]; rows = rows or {"a"}\n'
                      b'return {key = {en = tostring(#rows)}}\n',
                      b'local src = {items = {Unknown}}; local unused, rows = src.items[1]; rows = rows or {"a"}\n'
                      b'return #rows\n',
                      # 頂層有運算子的初始式只有一個值（Codex 4938464891）。
                      b'local unused, rows = Unknown .. "x"; rows = rows or {"a"}; return {key={en=tostring(#rows)}}\n',
                      b'local unused, rows = 1 + Unknown("n"); rows = rows or {"a"}\nreturn #rows\n',
                      # 初始式的值依 and/or 可能的結果判定，條件不是值（Codex 4938464904）。
                      b'local rows = Unknown and {"a"} or {"b"}; return {key={en=tostring(#rows)}}\n',
                      b'local rows; rows = require("game") and {"a"} or {"b"}\nreturn #rows\n',
                      # 分組括號內的 and/or 也依可能的結果判定（Codex 4938613667）。
                      b'local rows = (Unknown and {"a"} or {"b"}); return {key={en=tostring(#rows)}}\n',
                      b'local rows = Unknown and (Unknown and {"a"} or {"b"}) or {"c"}\nreturn #rows\n',
                      b'local rows = (Unknown) and ({"a"})\nreturn #rows\n',
                      # 長度運算元多包一層括號時也遞迴拆開（Codex 4938759782）。
                      b'return {key = {en = tostring(#((Unknown and {"a"} or {"b"})))}}\n',
                      # 建構式內只取長度的名稱存入數字，不是表格參照（Codex 4938892485）。
                      b'local rows = {items={"a"}}; local box = {count=#rows}; box.other=Unknown\n'
                      b'return {key={en=tostring(#rows.items)}}\n',
                      # 右側的長度運算看賦值前的繫結（Codex 4938892496）。
                      b'local rows = {items={"a"}}; rows = {n=#rows.items, extra=Unknown}; return {key={en="static"}}\n',
                      # runtime.lua 的 Localize 回傳一般字串（Codex 4938112560）。
                      b'local text = Localize("some_key"); return {key = {en = tostring(#text)}}\n'):
            with self.subTest(source=quiet):
                self.assertEqual(dynamic_length_sites(quiet), [])

    # Scenario: The tainted binding is the one in scope at the length operation, inside a helper.
    # Purpose: Scope tracking must not hide a real dynamic length (SYP-737).
    def test_InterT68_scoped_dynamic_length_is_reported(self):
        source = b'local rows = {"a"}\nlocal function helper()\n  local rows = require("game")\n  return #rows\nend\n'
        self.assertEqual(dynamic_length_sites(source), [(4, "rows")])
        # 右側運算式跨行時仍要追到 loader（Codex 4929220998）。
        for continued in (b'local rows =\n  require("game")\nreturn #rows\n',
                          b'local rows = mod\n  :io_dofile("data")\nreturn #rows\n'):
            with self.subTest(source=continued):
                self.assertEqual(dynamic_length_sites(continued), [(3, "rows")])
        # 遮蔽後呼叫與未遮蔽的讀取仍是動態（Codex 4935367790）。
        # 括號內複合運算式的可能結果仍可能是動態的（Codex 4935786458）。
        for grouped in (b'local rows = {"a"}\nreturn #(rows or Unknown)\n',
                        b'return #(({"a"} and (Unknown or {"b"})))\n',
                        b'local rows = {"a"}\nreturn #({} or require("game"))\n'):
            with self.subTest(source=grouped):
                self.assertTrue(dynamic_length_sites(grouped))
        # 右側的長度運算看賦值前的繫結：舊值動態時，換成靜態值之前的 #rows 仍要報出（Codex 4938892496）。
        self.assertEqual(dynamic_length_sites(b'local rows = require("game")\nrows = {n = #rows}\nreturn #rows\n'),
                         [(2, "rows")])
        for loader in (b'local require = {"a"}; local rows = require("game")\nreturn #rows\n',
                       # 多回傳值仍沿用最後一個初始式的來源（Codex 4935607121）。
                       b'local rows = {}; local a; a, rows = require("game")\nreturn #rows\n',
                       # 以呼叫結尾的初始式仍會展開（Codex 4938112547）。
                       b'local a, rows = {}, require("game")\nreturn #rows\n',
                       b'local a, rows = Unknown("x")\nreturn #rows\n',
                       b'local a; local rows = {}; a, rows = Unknown {"x"}\nreturn #rows\n',
                       b'local a, rows = Unknown [[x]]\nreturn #rows\n',
                       # and/or 的結果運算元仍可能是動態值（Codex 4938464904）。
                       b'local rows = {"a"} and Unknown or {"b"}\nreturn #rows\n',
                       b'local rows = {"a"} and {"b"} or require("game")\nreturn #rows\n',
                       b'local a, rows = {}, (f or g)(1)\nreturn #rows\n',
                       b'local rows = ({"a"} and (Unknown or {"b"}))\nreturn #rows\n',
                       # 建構式內以值存入的表格仍是別名；賦值完成後才換成新的繫結。
                       b'local rows = {}; local box = {list=rows}; box.list.items = Unknown\nreturn #rows.items\n',
                       b'local rows = {}; rows = require("game"); local n = 0\nreturn #rows\n',
                       b'local a, rows = Unknown [==[x]==]\nreturn #rows\n',
                       b'local a, rows = Unknown["f"]("x")\nreturn #rows\n',
                       b'local rows = require\nreturn #rows\n'):
            with self.subTest(source=loader):
                self.assertEqual(dynamic_length_sites(loader), [(2, "rows")])
        # 緊接在區塊關鍵字後的重新賦值也要追蹤（Codex 4930055075）。
        for reassigned in (b'local rows = {}; if true then rows = require("game") end\nreturn #rows\n',
                           b'local rows = {}\nlocal api\napi, rows = 1, require("game")\nreturn #rows\n',
                           # 可能沒執行的分支不能洗掉污染（Codex 4930226061）。
                           b'local rows = {}; if true then rows = require("game") else rows = {} end\nreturn #rows\n',
                           # 別名與成員存取沿用來源繫結（Codex 4930226048）。
                           b'local api = require("game")\nlocal rows = api.rows\nreturn #rows\n',
                           # 表格成員含 proxy 時，對成員取長度要回報（Codex 4930400207）。
                           b'local rows = {items = require("game")}\nreturn #rows.items\n',
                           # 初始式內的同名引用仍指外層繫結（Codex 4930400226）。
                           b'local rows = require("game"); do local rows = {#rows} end\n',
                           # 建構後才寫入的動態成員（Codex 4930585143）。
                           b'local rows = {}; rows.items = require("game")\nreturn #rows.items\n',
                           # 透過別名寫入成員（Codex 4930909233）。
                           b'local rows = {}; local alias = rows; alias.items = require("game")\nreturn #rows.items\n',
                           # 別名以繫結為單位，遮蔽不轉移更新（Codex 4931223693）。
                           b'local rows = {}; local alias = rows; do local rows = {}; alias.items = require("game") end\n'
                           b'return #rows.items\n',
                           # 名稱與成員混合的多重賦值（Codex 4931223703）。
                           b'local rows = {}; local t = {}; rows, t.x = require("game"), 1\nreturn #rows\n',
                           # 多重賦值逐位置建立別名（Codex 4931446252）。
                           b'local rows = {}; local alias, unused = rows, 1; alias.items = require("game")\n'
                           b'return #rows.items\n',
                           # 重新賦值的目標與 `=` 之間換行（Codex 4931446271）。
                           b'local rows = {}\nrows\n = require("game")\nreturn #rows\n',
                           # `#` 的運算元在下一行或括號內（Codex 4931702520）。
                           b'local rows = require("game")\nlocal n = #\nrows\n',
                           b'local rows = require("game")\nlocal n = #(rows)\n',
                           # 成員後綴或成員目標鏈跨行（Codex 4932161961、4932161983）。
                           b'local api = {rows = require("game")}\nlocal rows = api\n .rows\nreturn #rows\n',
                           b'local rows = {}\nrows\n .items = require("game")\nreturn #rows.items\n',
                           # `.` 之後換行、分組括號包住的別名（Codex 4932401028、4932401041）。
                           b'local rows = {}\nrows.\nitems = require("game")\nreturn #rows.items\n',
                           b'local rows = {}; local alias = (rows); alias.items = require("game")\nreturn #rows.items\n',
                           # 分組括號之後的成員存取（Codex 4932616192）。
                           b'local api = {rows = require("game")}; local rows = (api).rows\nreturn #rows\n',
                           # 未宣告全域的第一次賦值在條件路徑上（Codex 4932863177）。
                           b'if false then rows = {} end\nreturn #rows\n',
                           # 分組括號包住成員賦值的基底（Codex 4933929788）；成員裡的 loader 呼叫仍是動態。
                           b'local rows = {}; (rows).items = require("game")\nreturn #rows.items\n',
                           b'local rows = helper.require("x")\nreturn #rows\n',
                           # 不加分號的相鄰敘述（Codex 4934120274）；括號內的成員路徑基底（Codex 4934120300）。
                           b'local rows = {}; local x = 1 rows = require("game")\nreturn #rows\n',
                           # 可能沒執行的區塊內重新賦值、或指回自己時，保留別名關係。
                           b'local rows = {}; local alias = rows; if c then alias = {} end; alias.items = require("game")\n'
                           b'return #rows.items\n',
                           b'local rows = {}; local alias = rows; alias = alias; alias.items = require("game")\nreturn #rows.items\n',
                           b'local rows = {items = {}}; (rows.items).data = require("game")\nreturn #rows.items.data\n',
                           # 宣告的 `=` 前換行（Codex 4930909249）。
                           b'local rows\n = require("game")\nreturn #rows\n',
                           # 表格內函式本體的賦值敘述（Codex 4930909275）。
                           b'local rows = {}; local helpers = {load = function() rows = require("game") end}\n'
                           b'return #rows\n'):
            with self.subTest(source=reassigned):
                self.assertEqual([name for _, name in dynamic_length_sites(reassigned)], ["rows"])

    # Scenario: The syntax-level length scan itself raises.
    # Purpose: A scanner failure is NOT VERIFIED and a strict failure, never "no sites" (fail closed).
    def test_InterT70_length_scan_failure_fails_closed(self):
        source = 'return { key = { en = "Key", ["zh-tw"] = "鍵" } }\n'.encode("utf-8")
        with patch("scripts.localization_lint.runtime.dynamic_length_sites", side_effect=RecursionError("deep")):
            items = [item for item in dynamic_diagnostics(load_localization(source)) if "語法層掃描失敗" in item.subject]
        self.assertEqual(len(items), 1)
        self.assertTrue(items[0].strict_failure)
        self.assertIn("RecursionError", items[0].subject)

    # Scenario: An alias initialized from a member path writes a dynamic member.
    # Purpose: The write reaches the root binding, so '#root.items.rows' is reported (Codex 4931702537).
    def test_InterT72_member_path_alias_propagates_to_root(self):
        source = (b'local root = {items = {}}; local alias = root.items; alias.rows = require("game")\n'
                  b'return #root.items.rows\n')
        self.assertEqual(dynamic_length_sites(source), [(2, "root")])
        # 分組括號只包住成員路徑的基底（Codex 4933746919）。
        grouped = (b'local root = {items = {}}; local alias = (root).items; alias.rows = require("game")\n'
                   b'return #root.items.rows\n')
        self.assertEqual(dynamic_length_sites(grouped), [(2, "root")])
        # 存進建構式或成員的表格參照，之後被寫入動態成員時也回推到容器（Codex 4931936643）。
        for contained in (b'local rows = {}; local root = {items = rows}; rows.data = require("game")\n'
                          b'return #root.items.data\n',
                          b'local rows = {}; local root = {}; root.items = rows; rows.data = require("game")\n'
                          b'return #root.items.data\n'):
            with self.subTest(source=contained):
                self.assertEqual(dynamic_length_sites(contained), [(2, "root")])

    # Scenario: Globals the sandbox does not provide (arg, utf8).
    # Purpose: The sandbox's environment metatable returns proxies for them, so their length is reported
    # (Codex 4930909262).
    def test_InterT71_globals_missing_from_sandbox_are_dynamic(self):
        self.assertEqual(dynamic_length_sites(b'return #utf8.rows\n'), [(1, "utf8")])
        self.assertEqual(dynamic_length_sites(b'return #arg\n'), [(1, "arg")])

    # Scenario: A large returned table with thousands of fields.
    # Purpose: The scan stays linear; a quadratic scan of this size takes minutes (Codex 4929221040).
    def test_InterT69_length_scan_is_linear_on_large_tables(self):
        fields = "".join(f'  field_{index} = {{\n    en = "Field {index}",\n  }},\n' for index in range(20000))
        source = f"return {{\n{fields}}}\n".encode("utf-8")
        started = time.monotonic()
        self.assertEqual(dynamic_length_sites(source), [])
        self.assertLess(time.monotonic() - started, 10)

    # Scenario: A proxy translation disappears or becomes an empty string.
    # Purpose: An unknown prior value does not excuse deleting its translation slot.
    def test_InterT57_missing_proxy_translation_is_still_blocked(self):
        before = b'return {a={en="A", ["zh-tw"]=Unknown.label}}'
        for after in (b'return {a={en="A", fr="A"}}', b'return {a={en="A", ["zh-tw"]=""}}'):
            with self.subTest(after=after), self.assertRaisesRegex(LocalizationValidationError, "a.*zh-tw"):
                validate_survival(before, after)

    # Scenario: Large output and a non-terminating loop are submitted.
    # Purpose: Proxy support must retain output and instruction limits.
    def test_InterT65_execution_and_output_limits_remain(self):
        for source, message in (
            (b'while true do end', "指令超出限制"),
            (b'local s=string.rep("x", 1000000); return {a=s,b=s,c=s,d=s,e=s,f=s,g=s,h=s,i=s}',
             "攤平結果超出限制"),
        ):
            with self.subTest(message=message), self.assertRaisesRegex(LocalizationValidationError, message):
                load_localization(source)

    # Scenario: Untrusted source attempts host IO/module loading but returns a table.
    # Purpose: Proxies cannot accidentally expose the host through fallback lookup.
    def test_InterT60_host_capabilities_remain_inaccessible(self):
        for action in ('os.execute("echo unsafe")', 'io.open("secret")',
                       'require("ffi").C.system("unsafe")', 'require("socket").connect("host", 80)',
                       'debug.getregistry()', 'loadstring("return 1")()', 'dofile("secret")'):
            with self.subTest(action=action):
                loaded = load_localization((action + '; return {ok={en="safe"}}').encode())
                self.assertEqual(loaded['return["ok"]']['["en"]'], ("string", "safe"))

    # Scenario：檔案開啟失敗使本地化程式略過讀檔分支。
    # Purpose：維持 nil 回傳值，並明確標記讀檔無法驗證。
    def test_InterT62_mods_io_open_returns_nil_and_records_call_site(self):
        loaded = load_localization(b'''local file = Mods.lua.io.open("translations.lua", "r")
assert(file == nil)
return {}
''')
        self.assertEqual(loaded.unverified_sites, [("unverified_call", "Mods.lua.io.open", 1)])

    # Scenario: Load every real repository localization through the public CLI.
    # Purpose: New dependency shapes cannot silently break all PRs touching a mod.
    def test_InterT70_repository_localizations_smoke(self):
        root = Path(__file__).resolve().parents[3]
        paths = sorted((root / "Warhammer 40,000 DARKTIDE/mods").rglob("*_localization.lua"))
        self.assertGreaterEqual(len(paths), 105)
        stderr = io.StringIO()
        with contextlib.redirect_stderr(stderr):
            result = main([str(path) for path in paths])
        self.assertEqual(result, 0, stderr.getvalue())
        self.assertNotIn("stack traceback", stderr.getvalue())
