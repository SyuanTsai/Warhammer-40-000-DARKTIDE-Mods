"""不依賴排版 parser 的 LuaJIT 繁中存續驗證。"""

import os
from pathlib import Path
import functools
import re
import subprocess
import unicodedata
import warnings

from scripts import test_env
from .report import Unverified


class LocalizationValidationError(ValueError):
    """語法、受控載入或繁中存續無法驗證；呼叫端必須停止發布。"""

    def __init__(self, message, *, unverified=()):
        super().__init__(message)
        self.unverified = unverified


class DynamicLocalizationWarning(UserWarning):
    """只有列出的動態欄位無法驗證；其他靜態欄位仍會檢查。"""


class LocalizationEntries(dict):
    """攤平資料附帶執行輸入，讓跨遊戲版本比較不會忽略 mood 清單漂移。"""

    def __init__(self, mood_types):
        super().__init__()
        self.mood_types = frozenset(mood_types)
        self.unverified_sites = []
        self.unverified_keys = []


# 固定輸入使 OLD 與候選可重現；遊戲新增 mood 時可由呼叫端注入完整清單。
DEFAULT_MOODS = tuple("""corruption corruption_taken corruptor_proximity critical_health damage_taken
knocked_down last_wound expeditions_death_imminent no_toughness toughness_absorbed
toughness_absorbed_melee toughness_broken suppression_low suppression_high suppression_ongoing
sprinting sprinting_overtime stealth generic_stealth warped warped_critical warped_low_to_high
warped_high_to_critical veteran_combat_ability_stance veteran_stealth veteran_stealth_and_stance
zealot_combat_ability_dash psyker_combat_ability_shout psyker_force_field_sphere
ogryn_combat_ability_charge ogryn_combat_ability_shout ogryn_combat_ability_stance
adamant_combat_ability_charge broker_combat_ability_focus broker_combat_ability_punk_rage
cryptic_grenade_ability_force_field syringe_ability syringe_power syringe_speed syringe_broker
story_echo spillway_nurgle_transition""".split())
TW = '["zh-tw"]'
EN = '["en"]'
POSITIONAL_EN = "[1]"
MISSING = (None, "")
INVISIBLE_CATEGORIES = {"Cf", "Cc", "Cn", "Zs", "Zl", "Zp", "Mn"}
# Unicode 17.0 DerivedCoreProperties.txt 的 Default_Ignorable_Code_Point，另含點字空白。
INVISIBLE_FORMAT = re.compile(
    r"[\u00ad\u034f\u061c\u115f-\u1160\u17b4-\u17b5\u180b-\u180f"
    r"\u200b-\u200f\u202a-\u202e\u2060-\u206f\u2800\u3164\ufe00-\ufe0f"
    r"\ufeff\uffa0\ufff0-\ufff8\U0001bca0-\U0001bca3\U0001d173-\U0001d17a"
    r"\U000e0000-\U000e0fff]"
)
STYLE_MARKUP = re.compile(r"\{#[A-Za-z_][A-Za-z_0-9]*(?:\([^{}]*\))?\}")
LOCALIZE_TOKEN = re.compile(r"<localize:([^<>\s]+)>")
FORMAT_TOKEN = re.compile(
    r"%%|%[-+ #0]*[0-9]*(?:\.[0-9]+)?[cdiouxXeEfgGaAqs]"
    r"|\{(?:[A-Za-z_][A-Za-z_0-9]*|[0-9]+)\}"
    rf"|{STYLE_MARKUP.pattern}|{LOCALIZE_TOKEN.pattern}"
)


def luajit_command():
    executable = test_env.resolve_luajit()
    if executable is None:
        raise LocalizationValidationError("找不到 LuaJIT，請執行 python -m scripts.test_env 檢查")
    return executable


def resolve_mood_types(mood_types=None):
    """參數優先，其次 SYP_MOOD_TYPES（逗號分隔），最後固定預設清單。"""
    if mood_types is None:
        mood_types = os.environ.get("SYP_MOOD_TYPES", DEFAULT_MOODS)
    if isinstance(mood_types, str):
        mood_types = tuple(name.strip() for name in mood_types.split(","))
    else:
        mood_types = tuple(mood_types)
    if (not mood_types or any(not isinstance(name, str) or
            not re.fullmatch(r"[A-Za-z_][A-Za-z_0-9]*", name) for name in mood_types)):
        raise LocalizationValidationError("MoodSettings.mood_types 必須提供非空名稱清單")
    return tuple(dict.fromkeys(mood_types))


def dynamic_diagnostics(entries, localized_source_keys=()):
    """列出載入時觀察到的動態來源。"""
    localized_source_keys = frozenset(localized_source_keys or ())
    for kind, name, line in sorted(getattr(entries, "unverified_sites", ())):
        if kind == "proxy_iteration":
            origin = name.partition("(")[2][:-1]
            reason = f"動態來源被迭代，產生的 key 無法列舉：{origin}"
        elif kind == "proxy_length":
            reason = f"對動態來源取長度，沙盒內一律為 0，相關的 key 無法列舉：{name}"
        else:
            reason = f"無法驗證呼叫對詞條表的影響：{name}"
        yield Unverified(f"第 {line} 行 {name}" if line > 0 else name, reason)
    for key, origin in sorted(getattr(entries, "unverified_keys", ())):
        yield Unverified(key, f"動態 key 無法驗證；來源：{origin}")
    for key, fields in sorted(entries.items()):
        for field, (kind, value) in sorted(fields.items()):
            if kind == "proxy":
                localized_source_en = key in localized_source_keys and field == EN
                yield Unverified(f"{key} 欄位 {field}", f"動態內容無法驗證；來源：{value}",
                                 strict_failure=not localized_source_en)


def load_localization(source, *, mood_types=None, allow_invalid_tw=False, localized_source_keys=()):
    """以獨立行程執行白名單環境，回傳 key → 欄位 → (型別, 值)。"""
    executable = luajit_command()
    if len(source) > 4_000_000:
        raise LocalizationValidationError("Lua 來源超過 4 MB 載入上限")
    mood_types = resolve_mood_types(mood_types)
    try:
        result = subprocess.run(
            [executable, "-E", str(Path(__file__).with_name("runtime.lua")), ",".join(mood_types)],
            input=source.removeprefix(b"\xef\xbb\xbf"), capture_output=True, timeout=10,
        )
    except (OSError, subprocess.TimeoutExpired) as error:
        raise LocalizationValidationError(f"LuaJIT 受控載入失敗：{error}") from error
    entries = LocalizationEntries(mood_types)
    try:
        for row in result.stdout.decode("ascii").splitlines():
            path, field, kind, value = row.split("\t")
            path, field, value = (bytes.fromhex(part).decode("utf-8") for part in (path, field, value))
            if kind in ("unverified_call", "proxy_iteration"):
                entries.unverified_sites.append((kind, value, int(field)))
                continue
            if kind == "proxy_key":
                entries.unverified_keys.append((path, value))
                continue
            entry = entries.setdefault(path, {})
            if field:
                entry[field] = (kind, value)
    except (ValueError, UnicodeError) as error:
        if not result.returncode:
            raise LocalizationValidationError("LuaJIT 攤平結果無效",
                                              unverified=tuple(dynamic_diagnostics(
                                                  entries, localized_source_keys=localized_source_keys))) from error
    if result.returncode:
        raise LocalizationValidationError(result.stderr.decode("utf-8", errors="replace").strip(),
                                          unverified=tuple(dynamic_diagnostics(
                                              entries, localized_source_keys=localized_source_keys)))
    try:
        length_sites = [("proxy_length", f"#{name}", line) for line, name in dynamic_length_sites(source)]
    except Exception as error:  # noqa: BLE001 - 掃描器失敗須 fail closed，不可當成沒有命中。
        length_sites = [("proxy_length", f"語法層掃描失敗（{type(error).__name__}）", 0)]
    entries.unverified_sites.extend(length_sites)
    if not allow_invalid_tw:
        for key, fields in entries.items():
            error = _translation_type_error(key, fields)
            if error:
                raise LocalizationValidationError(error, unverified=tuple(dynamic_diagnostics(
                    entries, localized_source_keys=localized_source_keys)))
    return entries


def _translation_type_error(key, fields):
    if TW in fields and fields[TW][0] not in ("string", "proxy"):
        return f"{key} 欄位 {TW} 必須是字串"


def _has_visible_text(text):
    return any(unicodedata.category(char) not in INVISIBLE_CATEGORIES and not INVISIBLE_FORMAT.fullmatch(char)
               for char in STYLE_MARKUP.sub("", text))


def _copy_comparison_text(text):
    return "".join(
        char for char in INVISIBLE_FORMAT.sub("", text)
        if char.isspace() or unicodedata.category(char) not in {"Cf", "Cc"}
    ).strip()


def returned_entries(entries):
    return {key: fields for key, fields in entries.items() if key == "return" or key.startswith("return[")}


def translation_coverage(old, new, *, english_ok=(), verified=None, localized_source_keys=(),
                         missing_translation_keys=None, defer_missing_translation_errors=False):
    """回傳候選版本的繁中錯誤與覆蓋率診斷。"""
    verified = verified if verified is not None else set()
    localized_source_keys = frozenset(localized_source_keys or ())
    errors, diagnostics = [], []
    for key, fields in sorted(new.items()):
        type_error = _translation_type_error(key, fields)
        if type_error:
            errors.append(type_error)
            verified.discard((key, TW))
            continue
        is_new = key not in old
        previous = old.get(key, {})
        field = EN if EN in fields else POSITIONAL_EN
        old_field = EN if EN in previous else POSITIONAL_EN
        kind, value = fields.get(field, MISSING)
        old_kind, old_value = previous.get(old_field, MISSING)
        value = value.strip()
        needs_coverage = (kind == "string" and bool(value)
                          and (old_kind != "string" or value != old_value.strip()))
        tw = fields.get(TW, MISSING)
        tw_kind, translation = tw
        missing_translation = (
            tw_kind is None and (
                (needs_coverage and not LOCALIZE_TOKEN.fullmatch(value)
                 and not (field == POSITIONAL_EN and TW not in fields))
                or (is_new and kind == "proxy" and field == EN)
            )
        )
        if missing_translation and missing_translation_keys is not None:
            missing_translation_keys.append(key)
        if (tw_kind is None and key in localized_source_keys and field == EN
                and (needs_coverage or (is_new and kind == "proxy"))):
            diagnostics.append(Unverified(key, "Skill 判定由遊戲依語系解析，無法驗證繁中", strict_failure=False))
            continue
        if tw_kind == "string" and (tw != previous.get(TW) or (needs_coverage and old_kind != "proxy")):
            if not _has_visible_text(translation):
                errors.append(f"{key} 欄位 {TW}：繁中翻譯為空白")
                verified.discard((key, TW))
                continue
            verified.add((key, TW))
        if not needs_coverage:
            if is_new and kind == "proxy" and tw_kind is None:
                if not (missing_translation and defer_missing_translation_errors
                        and missing_translation_keys is not None):
                    errors.append(f"{key} 欄位 {TW}：缺少繁中翻譯")
            elif is_new and kind != "proxy" and (fields or key != "return"):
                diagnostics.append(f"NOT CHECKED：{key}：缺少非空的英文文字")
            continue
        if old_kind == "proxy":
            diagnostics.append(Unverified(f"{key} 舊版欄位 {old_field}", f"動態內容無法比對；來源：{old_value}"))
            if not missing_translation:
                continue
        game_key = LOCALIZE_TOKEN.fullmatch(value)
        if tw_kind is None and game_key:
            diagnostics.append(Unverified(key, f"由遊戲解析詞條 {game_key[1]}，無法驗證繁中"))
            continue
        # 第三欄起的存續保護不指定語系，繁中覆蓋率須有具名欄位。
        if field == POSITIONAL_EN and TW not in fields:
            errors.append(f"{key}：無法判定繁中欄位（位置式）")
            continue
        if tw_kind is None:
            if not (defer_missing_translation_errors and missing_translation_keys is not None):
                errors.append(f"{key} 欄位 {TW}：缺少繁中翻譯")
        elif tw_kind == "string" and key not in english_ok:
            english = _copy_comparison_text(value)
            if (_copy_comparison_text(translation) == english
                    and re.search(r"[A-Za-z]", FORMAT_TOKEN.sub("", english))):
                errors.append(f"{key} 欄位 {TW}：繁中與英文完全相同")
                verified.discard((key, TW))
                continue
        if tw_kind == "string":
            verified.add((key, field))
    return errors, diagnostics


def _protected(fields, key=None):
    # 未具名的輔助翻譯資料保守保護第三欄起；不猜測中文簡繁字形。
    # local 輔助表的 zh-tw 子表（例如引號對）已在路徑上標明語系，其所有非空欄位都視為繁中。
    in_tw = key is not None and key.endswith(TW)
    return [field for field in fields if fields[field][1].strip() and (in_tw or field == TW or
            (re.fullmatch(r"\[\d+\]", field) and int(field[1:-1]) >= 3))]


_LONG_BRACKET = re.compile(rb"\[(=*)\[")


def _long_bracket_end(source, match):
    end = source.find(b"]" + match.group(1) + b"]", match.end())
    return len(source) if end < 0 else end + len(match.group(1)) + 2


_LUA_SPACE = b" \t\r\n\v\f"


def _short_string_end(source, j, quote):
    """Index just past a short string's closing quote; an unescaped newline ends it unterminated."""
    n = len(source)
    while j < n:
        char = source[j:j + 1]
        if char == quote:
            return j + 1
        if char in (b"\n", b"\r"):
            return j
        if char != b"\\":
            j += 1
            continue
        escaped = source[j + 1:j + 2]
        j += 2
        if escaped in (b"\n", b"\r"):
            # 跳脫換行：\r\n 或 \n\r 視為一個換行，字串繼續。
            pair = source[j:j + 1]
            if pair in (b"\n", b"\r") and pair != escaped:
                j += 1
        elif escaped == b"z":
            while j < n and source[j:j + 1] in _LUA_SPACE:
                j += 1
    return n


def strip_lua_comments(source):
    """Blank out Lua comments so byte scans ignore commented-out code (SYP-739).

    Strings and long strings are kept verbatim; byte offsets and line breaks are preserved.
    """
    out, i, n = bytearray(), 0, len(source)
    while i < n:
        char = source[i:i + 1]
        if char in (b'"', b"'"):
            j = _short_string_end(source, i + 1, char)
            out += source[i:j]
        elif char == b"[" and (match := _LONG_BRACKET.match(source, i)):
            j = _long_bracket_end(source, match)
            out += source[i:j]
        elif source.startswith(b"--", i):
            match = _LONG_BRACKET.match(source, i + 2)
            if match:
                j = _long_bracket_end(source, match)
            else:
                # Lua 也把單獨的 CR 視為換行。
                ends = [end for end in (source.find(b"\n", i), source.find(b"\r", i)) if end >= 0]
                j = min(ends, default=n)
            out += re.sub(rb"[^\r\n]", b" ", source[i:j])
        else:
            j = i + 1
            out += char
        i = j
    return bytes(out)


_LUA_NAME = r"[A-Za-z_][A-Za-z0-9_]*"
# 二元與一元運算子：頂層出現時運算式只有一個值。
_LUA_OPERATORS = frozenset({"..", "+", "-", "*", "/", "%", "^", "==", "~=", "<", ">", "<=", ">=", "#",
                            "and", "or", "not"})
# 沙盒內這些全域是真實的標準函式庫或函式，不是 proxy。
# 與 runtime.lua 的沙盒環境一致：這些是真實內建，不會產生 proxy（Codex 4930585127）。
# arg、utf8 不在沙盒環境內，會由環境的 metatable 給出 proxy，因此不算安全（Codex 4930909262）。
_LENGTH_SAFE_GLOBALS = frozenset({"string", "table", "math", "select", "type", "tostring", "tonumber",
                                  "pairs", "ipairs", "next", "assert", "error", "pcall", "unpack",
                                  # runtime.lua 的 Localize 回傳一般字串（Codex 4938112560）。
                                  "Localize"})


def _blank_lua_literals(source):
    """Comments removed and string contents blanked (quotes kept), so token scans see only code."""
    code = strip_lua_comments(source)
    out, i, n = bytearray(code), 0, len(code)

    def blank(start, end):
        for index in range(start, end):
            if out[index] not in (10, 13):
                out[index] = 0x20

    while i < n:
        char = code[i:i + 1]
        if char in (b'"', b"'"):
            j = _short_string_end(code, i + 1, char)
            blank(i + 1, max(i + 1, j - 1))
        elif char == b"[" and (match := _LONG_BRACKET.match(code, i)):
            j = _long_bracket_end(code, match)
            blank(match.end(), max(match.end(), j - len(match.group(1)) - 2))
        else:
            j = i + 1
        i = j
    return bytes(out).decode("utf-8", errors="replace")


# 數字字面值先於識別字比對，避免 0x2、1e3 被拆成數字與名稱（Codex 4930400235）。
_LUA_NUMBER = (r"0[xX][0-9A-Fa-f]*(?:\.[0-9A-Fa-f]*)?(?:[pP][+-]?\d+)?(?:[uU]?[lL]{2}|i)?"
               r"|(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?(?:[uU]?[lL]{2}|i)?")
_LUA_TOKEN = re.compile(_LUA_NUMBER + r"|[A-Za-z_][A-Za-z0-9_]*|\.\.\.|\.\.|==|~=|<=|>=|\n|[^\s]")
# 繫結的來源等級：靜態、表格成員含動態值、本身就是動態值。
_STATIC, _HOLDS_DYNAMIC, _DYNAMIC = 0, 1, 2
_LUA_MEMBER = (".", "[", ":")
_LUA_OPENERS = frozenset({"do", "then", "repeat", "function"})
_LUA_CLOSERS = frozenset({"end", "until"})
_LUA_STATEMENT_KEYWORDS = frozenset({"local", "return", "if", "for", "while", "function", "do", "end", "else",
                                     "elseif", "until", "repeat", "break", "goto"})
_LUA_TAINT_CALLS = frozenset({"io_dofile", "require", "dofile"})
_LUA_KEYWORDS = frozenset({"and", "break", "do", "else", "elseif", "end", "false", "for", "function", "goto", "if",
                           "in", "local", "nil", "not", "or", "repeat", "return", "then", "true", "until", "while"})
# 賦值敘述可以直接接在這些 token 之後開始（同一行的區塊關鍵字或前一個呼叫敘述）。
_LUA_STATEMENT_BOUNDARY = frozenset({";", "\n", "then", "do", "else", "repeat", "end", ")"})


# 換行前是這些 token，或換行後以這些 token 開頭時，運算式延續到下一行。
_LUA_OPEN_TAIL = frozenset({"=", ",", "..", "+", "-", "*", "/", "%", "^", "==", "~=", "<", ">", "<=", ">=",
                            "and", "or", "not", "#"})
_LUA_CONTINUED_HEAD = frozenset({".", ":", "(", "[", "{", "..", "+", "-", "*", "/", "%", "^", "==", "~=", "<",
                                 ">", "<=", ">=", "and", "or"})


def _neighbour(tokens, index, step):
    index += step
    while 0 <= index < len(tokens) and tokens[index] == "\n":
        index += step
    return tokens[index] if 0 <= index < len(tokens) else None


def _ends_operand(token):
    """這個 token 可以結束一個完整的運算元（名稱、數字、字串、右括號、true／false／nil、`...`）。"""
    if token is None:
        return False
    if token in (")", "]", "}", '"', "'", "...", "true", "false", "nil"):
        return True
    return bool(re.fullmatch(_LUA_NUMBER, token)) or (bool(re.fullmatch(_LUA_NAME, token)) and token not in _LUA_KEYWORDS)


def _starts_statement(tokens, index):
    """名稱直接接在完整運算元之後：Lua 不需要分號，這是新敘述的開頭（Codex 4934120274）。"""
    token = tokens[index]
    return (bool(re.fullmatch(_LUA_NAME, token)) and token not in _LUA_KEYWORDS
            and _ends_operand(_neighbour(tokens, index, -1)))


def _expression_end(tokens, index):
    """右側運算式結束的位置：`;`、括號外且運算式已完整的換行或下一個敘述，或括號外的下一個敘述關鍵字。"""
    depth, first = 0, index
    while index < len(tokens):
        token = tokens[index]
        if depth <= 0 and index > first and _starts_statement(tokens, index):
            return index
        if token in ("(", "[", "{"):
            depth += 1
        elif token in (")", "]", "}"):
            depth -= 1
            if depth < 0:
                return index  # 離開外層括號：運算式已結束。
        elif depth <= 0 and token == "\n":
            if (_neighbour(tokens, index, -1) not in _LUA_OPEN_TAIL
                    and _neighbour(tokens, index, 1) not in _LUA_CONTINUED_HEAD):
                return index
        elif depth <= 0 and (token == ";" or token in _LUA_STATEMENT_KEYWORDS):
            return index
        index += 1
    return index


def dynamic_length_sites(source):
    """列出 `#name`，name 解析到的繫結是未宣告的全域，或由 io_dofile／require／dofile 取得（SYP-737）。

    LuaJIT 對 table 不呼叫 __len，沙盒 proxy 取長度一律為 0，由它驅動的迴圈會靜默產生零列。
    這是語法層的保守判斷：依區塊作用域解析名稱，只看直接作用在名稱上的 `#`。
    """
    code = _blank_lua_literals(source.removeprefix(b"\xef\xbb\xbf"))
    tokens, line = [], 1
    for match in _LUA_TOKEN.finditer(code):
        tokens.append((match.group(), line))
        if match.group() == "\n":
            line += 1  # 逐 token 累計行號；字串內容已清空但保留換行。
    words = [token for token, _ in tokens]
    scopes, assigned_globals, pending, sites = [{}], {}, [], []

    def resolve(name):
        for scope in reversed(scopes):
            if name in scope:
                return scope[name]
        if name in assigned_globals:
            return assigned_globals[name]
        return _STATIC if name in _LENGTH_SAFE_GLOBALS else _DYNAMIC

    def shadowed(name):
        """名稱已有區域繫結或全域賦值。"""
        return name in assigned_globals or any(name in scope for scope in scopes)

    def next_word(cursor, last):
        """`cursor` 起第一個不是換行的 token 位置。"""
        while cursor < last and words[cursor] == "\n":
            cursor += 1
        return cursor

    def is_member_name(i):
        """`.`／`:` 之後的名稱是成員名稱，兩者之間可以換行（Codex 4934548527）。"""
        previous = i - 1
        while previous >= 0 and words[previous] == "\n":
            previous -= 1
        return previous >= 0 and words[previous] in (".", ":")

    def is_call_suffix(i, last):
        """名稱之後是呼叫：`(`、字串、表格建構式或長字串。"""
        following = next_word(i + 1, last)
        if following >= last:
            return False
        if words[following] in ("(", "{", '"', "'"):
            return True
        return words[following] == "[" and following + 1 < last and words[following + 1] in ("[", "=")

    def is_field_key(i, last):
        """表格建構式內 `name =`（可跨行）是欄位鍵，不是引用（Codex 4932616206）；`==` 是比較。"""
        following = next_word(i + 1, last)
        return following < last and words[following] == "="

    def after_grouping(i, last):
        """名稱之後略過包住它的分組括號，回傳下一個 token 位置（Codex 4932616192）。

        只有左括號前不是函式呼叫（名稱、`)`、`]`、`}`、字串）時才算分組；`f(api).x` 的 `.x` 屬於呼叫結果。
        """
        opening, cursor = 0, i - 1
        while cursor >= 0 and words[cursor] in ("\n", "("):
            if words[cursor] == "(":
                before = cursor - 1
                while before >= 0 and words[before] == "\n":
                    before -= 1
                previous = words[before] if before >= 0 else ""
                if (re.fullmatch(_LUA_NAME, previous) and previous not in _LUA_KEYWORDS) \
                        or previous in (")", "]", "}", "'", '"'):
                    break
                opening += 1
            cursor -= 1
        following = next_word(i + 1, last)
        while opening and following < last and words[following] == ")":
            opening -= 1
            following = next_word(following + 1, last)
        return following

    def function_end(cursor, last):
        """`function` 起到對應 `end` 之後的位置。函式本體有自己的作用域，不是外層初始式的值（Codex 4932863196）。"""
        depth = 0
        while cursor < last:
            word = words[cursor]
            if word in ("function", "if", "do"):
                depth += 1
            elif word == "end":
                depth -= 1
                if depth == 0:
                    return cursor + 1
            cursor += 1
        return last

    def tainted(first, last):
        """初始式的來源等級。大括號外的 loader 是動態值；大括號內的只讓表格成員含動態值。"""
        level, braces, i = _STATIC, 0, first - 1
        while i + 1 < last:
            i += 1
            word = words[i]
            if word == "function":
                i = function_end(i, last) - 1
                continue
            if word == "{":
                braces += 1
            elif word == "}":
                braces -= 1
            elif (word in _LUA_TAINT_CALLS and not (braces > 0 and is_field_key(i, last))
                  and not ((is_member_name(i) or shadowed(word)) and not is_call_suffix(i, last))):
                # 讀取叫 require 的成員不是 loader 呼叫；`mod:io_dofile(...)` 仍是（Codex 4933746907、4933929817）。
                # 被區域或已賦值全域遮蔽的 loader 名稱只在讀取時沿用繫結來源；呼叫仍視為動態（Codex 4935367790）。
                # 欄位鍵剛好叫 require／dofile 不是 loader 呼叫（Codex 4933746907）。
                level = max(level, _DYNAMIC if braces <= 0 else _HOLDS_DYNAMIC)
            elif (re.fullmatch(_LUA_NAME, word) and word not in _LUA_KEYWORDS
                  and not is_member_name(i)
                  and not (braces > 0 and is_field_key(i, last))):
                # 別名與成員存取沿用來源繫結（Codex 4930226048、4930400207）；表格建構式的欄位鍵不是引用。
                source = resolve(word)
                if source == _STATIC:
                    continue
                # 成員後綴可以在下一行（Codex 4932161961）或分組括號之後（Codex 4932616192）。
                following = after_grouping(i, last)
                member = following < last and words[following] in _LUA_MEMBER
                if braces > 0:
                    level = max(level, _HOLDS_DYNAMIC)
                else:
                    level = max(level, _DYNAMIC if member else source)
            if level == _DYNAMIC:
                return level
        return level

    def initializer_parts(first, stop):
        parts, depth, start = [], 0, first
        for i in range(first, stop):
            if words[i] in ("(", "[", "{"):
                depth += 1
            elif words[i] in (")", "]", "}"):
                depth -= 1
            elif depth == 0 and words[i] == ",":
                parts.append((start, i))
                start = i + 1
        parts.append((start, stop))
        return parts

    def expands(begin, end):
        """初始式可能產生多個值：以函式呼叫或 `...` 結尾。表格建構式、分組括號與單一值運算式不會
        （Codex 4938112547）。無法判斷時視為會展開，維持保守。"""
        while end > begin and words[end - 1] == "\n":
            end -= 1
        while begin < end and words[begin] == "\n":
            begin += 1
        if end <= begin:
            return False
        depth = 0
        for word in words[begin:end]:
            depth += {"(": 1, "[": 1, "{": 1, ")": -1, "]": -1, "}": -1}.get(word, 0)
            if depth == 0 and word in _LUA_OPERATORS:
                # 頂層有運算子的運算式只有一個值（Codex 4938464891）。
                return False
        last = words[end - 1]
        if last == "...":
            return True
        pairs = {")": "(", "}": "{", "]": "[", '"': '"', "'": "'"}
        if last not in pairs:
            return False
        depth, cursor = 0, end - 1
        if last in ('"', "'"):
            cursor -= 1
            while cursor >= begin and words[cursor] != last:
                cursor -= 1
        else:
            while cursor >= begin:
                depth += {last: 1, pairs[last]: -1}.get(words[cursor], 0)
                if depth == 0:
                    break
                cursor -= 1
        if last == "]" and cursor >= begin and not (cursor + 1 < end and words[cursor + 1] in ("[", "=", "==")):
            # `a[k]` 是索引，只有一個值；`f[[...]]`／`f[=[...]=]` 才是以長字串呼叫（Codex 4938311069）。
            return False
        # 開頭的配對符號就是整個初始式：建構式、分組括號或字串字面值，只有一個值。
        return cursor != begin

    def result_operands(begin, end):
        """運算式可能的結果片段：依頂層 or 分開，每段取最後一個 and 運算元；沒有 and／or 時是整段。
        整段被分組括號包住時先拆開，每個運算元也一樣（Codex 4938613667）。"""
        while end > begin and words[end - 1] == "\n":
            end -= 1
        while begin < end and words[begin] == "\n":
            begin += 1
        if end - begin >= 2 and words[begin] == "(" and words[end - 1] == ")":
            depth = 0
            for i in range(begin, end):
                depth += {"(": 1, "[": 1, "{": 1, ")": -1, "]": -1, "}": -1}.get(words[i], 0)
                if depth == 0:
                    break
            if i == end - 1:
                return result_operands(begin + 1, end - 1)
        operands, depth, start = [], 0, begin
        for i in range(begin, end):
            word = words[i]
            if word in ("(", "[", "{"):
                depth += 1
            elif word in (")", "]", "}"):
                depth -= 1
            elif depth == 0 and word == "and":
                start = i + 1
            elif depth == 0 and word == "or":
                operands.append((start, i))
                start = i + 1
        operands.append((start, end))
        if len(operands) == 1 and operands[0] == (begin, end):
            return operands
        return [part for b, e in operands if b < e for part in result_operands(b, e)] or [(begin, end)]

    def initializer_taints(first, stop, count):
        """多重賦值依位置對應各自的初始式；多出來的名稱在最後一個初始式會展開時沿用它（多回傳值），
        否則是 nil（Codex 4938112547）。"""
        parts = initializer_parts(first, stop)
        # `a and b or c` 的值是每個 or 分支裡最後一個 and 運算元，條件本身不是值（Codex 4938464904）。
        taints = [max(tainted(b, e) for b, e in result_operands(begin, end)) for begin, end in parts]
        excess = taints[-1] if expands(*parts[-1]) else _STATIC
        return [taints[position] if position < len(taints) else excess for position in range(count)]

    def member_chain(cursor):
        """名稱之後的 `.name`／`[k]` 成員鏈結束位置，以及是否至少有一段成員。"""
        member = False
        while cursor < len(words):
            # 成員鏈中間可以換行（Codex 4932161983）。
            peek = skip_newlines(cursor)
            if peek < len(words) and words[peek] in (".", "["):
                cursor = peek
            after_dot = skip_newlines(cursor + 1)  # `.` 與成員名稱之間也可以換行（Codex 4932401028）。
            if cursor < len(words) and words[cursor] == "." and after_dot < len(words) \
                    and re.fullmatch(_LUA_NAME, words[after_dot]):
                cursor, member = after_dot + 1, True
            elif cursor < len(words) and words[cursor] == "[":
                depth = 0
                while cursor < len(words):
                    depth += {"[": 1, "]": -1}.get(words[cursor], 0)
                    cursor += 1
                    if depth == 0:
                        break
                member = True
            else:
                break
        return cursor, member

    def assignment_targets(cursor):
        """`a, t.x, b[k] = ...` 的目標清單（名稱, 是否為成員）與 `=` 位置；不是賦值時回傳 None。

        混合的名稱與成員目標各自對應自己的初始式（Codex 4930585143、4931223703）。
        """
        targets = []
        while cursor < len(words):
            # 分組括號可以包住成員賦值的基底：`(root).items`、`(root.items).rows`（Codex 4933929788、4934120300）。
            grouped = 0
            while cursor < len(words) and words[cursor] == "(":
                grouped, cursor = grouped + 1, skip_newlines(cursor + 1)
            if cursor >= len(words) or not re.fullmatch(_LUA_NAME, words[cursor]) or words[cursor] in _LUA_KEYWORDS:
                return None
            name = words[cursor]
            cursor, inner_member = member_chain(cursor + 1) if grouped else (cursor + 1, False)
            for _ in range(grouped):
                cursor = skip_newlines(cursor)
                if cursor >= len(words) or words[cursor] != ")":
                    return None
                cursor += 1
            cursor, outer_member = member_chain(cursor)
            if grouped and not outer_member:
                return None  # `(x) = 1`、`(t.x) = 1` 不是合法的賦值目標。
            targets.append((name, inner_member or outer_member))
            # 目標、逗號與 `=` 之間可以換行（Codex 4931446271）。
            cursor = skip_newlines(cursor)
            if cursor < len(words) and words[cursor] == ",":
                cursor = skip_newlines(cursor + 1)
            elif cursor < len(words) and words[cursor] == "=":
                return targets, cursor
            else:
                return None
        return None

    # 別名群組以「繫結」為單位（作用域 + 名稱），遮蔽不會把更新轉到別的變數（Codex 4931223693）。
    aliases, scope_refs = {}, {}

    # 同一區塊重新宣告同名 local 是新的繫結；以版本號區分，既有別名仍指向舊繫結（Codex 4932161994）。
    versions = {}

    def binding_of(name):
        for scope in reversed(scopes):
            if name in scope:
                scope_refs[id(scope)] = scope
                return id(scope), name, versions.get((id(scope), name), 0)
        return "global", name, versions.get(("global", name), 0)

    def rebind(binding):
        """無條件重新賦值得到新的繫結身分；既有別名仍指向舊身分（Codex 4934333677、4934773092）。"""
        scope_id, name, _ = binding
        version = versions.get((scope_id, name), 0) + 1
        versions[(scope_id, name)] = version
        return scope_id, name, version

    def declare(scope, name):
        scope_refs[id(scope)] = scope
        version = versions.get((id(scope), name), 0) + 1
        versions[(id(scope), name)] = version
        return id(scope), name, version

    def link_alias(binding, other):
        group = aliases.get(binding, {binding}) | aliases.get(other, {other})
        for member_binding in group:
            aliases[member_binding] = group

    def mark_holds_dynamic(start):
        """把繫結身分 `start`（含其別名群組）標成成員含動態。"""
        for scope_id, alias, version in aliases.get(start, {start}):
            if versions.get((scope_id, alias), 0) != version:
                continue  # 舊身分：這個名稱已經改指向別的表格。
            if scope_id == "global":
                # 尚未賦值的全域本身就是 proxy，寫入成員不能把它降成成員含動態。
                assigned_globals[alias] = max(assigned_globals.get(alias, resolve(alias)), _HOLDS_DYNAMIC)
            else:
                scope = scope_refs[scope_id]
                scope[alias] = max(scope.get(alias, _STATIC), _HOLDS_DYNAMIC)

    def single_name(first, stop):
        """初始式只是一個名稱或其成員路徑（可跨換行）時回傳根名稱。

        `local alias = root.items` 與 root 共用可變的子表，保守地視為同一群組（Codex 4931702537）。
        """
        tokens_in = [words[i] for i in range(first, stop) if words[i] != "\n"]
        # 分組括號不改變表格身分：`(rows)` 與 `rows` 相同（Codex 4932401041）。
        while len(tokens_in) >= 2 and tokens_in[0] == "(" and tokens_in[-1] == ")":
            tokens_in = tokens_in[1:-1]
        # 分組括號只包住成員路徑的基底：`(root).items` 的根仍是 root（Codex 4933746919）。
        opening = 0
        while opening < len(tokens_in) and tokens_in[opening] == "(":
            opening += 1
        if opening and opening + 1 + opening <= len(tokens_in) \
                and all(token == ")" for token in tokens_in[opening + 1:opening + 1 + opening]):
            tokens_in = [tokens_in[opening]] + tokens_in[opening + 1 + opening:]
        if not tokens_in or not re.fullmatch(_LUA_NAME, tokens_in[0]) or tokens_in[0] in _LUA_KEYWORDS:
            return None
        position = 1
        while position < len(tokens_in):
            if (tokens_in[position] == "." and position + 1 < len(tokens_in)
                    and re.fullmatch(_LUA_NAME, tokens_in[position + 1])):
                position += 2
            elif tokens_in[position] == "[":
                depth = 0
                while position < len(tokens_in):
                    depth += {"[": 1, "]": -1}.get(tokens_in[position], 0)
                    position += 1
                    if depth == 0:
                        break
            else:
                return None
        return tokens_in[0]

    def contained_names(first, stop):
        """表格建構式內以值引用的名稱（不含欄位鍵、成員名與關鍵字）。"""
        names, braces_in, i = [], 0, first - 1
        while i + 1 < stop:
            i += 1
            word = words[i]
            if word == "function":
                i = function_end(i, stop) - 1
            elif word == "{":
                braces_in += 1
            elif word == "}":
                braces_in -= 1
            elif (braces_in > 0 and re.fullmatch(_LUA_NAME, word) and word not in _LUA_KEYWORDS
                  and not is_member_name(i)
                  and not is_field_key(i, stop)
                  and not is_length_operand(i, first)):
                names.append(word)
        return names

    def is_length_operand(i, first):
        """名稱是 `#` 的運算元（可隔著左括號與換行）：存入的是數字，不是表格參照（Codex 4938892485）。"""
        j = i - 1
        while j >= first and words[j] in ("(", "\n"):
            j -= 1
        return j >= first and words[j] == "#"

    def initializer_links(first, stop):
        """初始式指向的既有繫結：單一名稱或成員路徑的根，以及建構式內以值引用的表格
        （Codex 4931702537、4931936643）。須在宣告新繫結之前取得。"""
        links = []
        if (source := single_name(first, stop)) is not None:
            links.append(binding_of(source))
        links.extend(binding_of(name) for name in contained_names(first, stop))
        return links

    def length_operand(cursor):
        """`#` 之後的名稱與其後一個 token 的位置；略過換行與左括號。"""
        while cursor < len(words) and words[cursor] in ("\n", "("):
            cursor += 1
        if cursor < len(words) and re.fullmatch(_LUA_NAME, words[cursor]):
            after = skip_newlines(cursor + 1)
            while after < len(words) and words[after] == ")":
                after = skip_newlines(after + 1)
            return words[cursor], after
        return None

    def grouped_length_parts(cursor):
        """`#( ... )` 的括號內是複合運算式時，回傳可能成為長度運算元的片段與右括號後的位置。

        `a and b or c` 的結果是每個 or 分支裡最後一個 and 運算元（偽值沒有長度）；
        只有單一名稱或成員路徑時回傳 None，沿用原本的判定（Codex 4935786458）。
        """
        opening = skip_newlines(cursor)
        if opening >= len(words) or words[opening] != "(":
            return None
        depth, close = 0, opening
        while close < len(words):
            depth += {"(": 1, "[": 1, "{": 1, ")": -1, "]": -1, "}": -1}.get(words[close], 0)
            if depth == 0:
                break
            close += 1
        if close >= len(words) or single_name(opening, close + 1) is not None:
            return None
        # 與初始式相同的結果判定，多層分組括號也遞迴拆開（Codex 4938759782）。
        return result_operands(opening + 1, close), skip_newlines(close + 1)

    def skip_newlines(cursor):
        while cursor < len(words) and words[cursor] == "\n":
            cursor += 1
        return cursor

    def assign_targets(targets, links, taints, target_bindings, scopes):
        """一般賦值的目標更新；scopes 是賦值敘述開始時的作用域鏈。"""
        for (name, member), sources, dynamic, binding in zip(targets, links, taints, target_bindings):
            if member:
                # 成員目標存入表格參照時，所屬表格與被存入的表格同群組；動態值讓所屬表格成員含動態。
                for source in sources:
                    link_alias(binding, source)
                if dynamic != _STATIC:
                    mark_holds_dynamic(binding)
                continue
            unconditional = binding[0] == (id(scopes[-1]) if binding[0] != "global" or len(scopes) > 1 else "global")
            if unconditional:
                # 同一區塊內無條件改指向新的值：新身分、新等級（Codex 4934333677、4934773079）。
                binding = rebind(binding)
            for source in sources:
                link_alias(binding, source)
            # 可能沒執行的巢狀區塊內重新賦值只能把繫結標得更動態（Codex 4930226061）。
            for scope in reversed(scopes):
                if name in scope:
                    scope[name] = dynamic if unconditional else max(scope[name], dynamic)
                    break
            else:
                # 條件路徑上的第一次賦值可能沒執行，未賦值的全域仍是沙盒 proxy（Codex 4932863177）。
                prior = assigned_globals.get(name, _STATIC if len(scopes) == 1 else resolve(name))
                assigned_globals[name] = dynamic if unconditional else max(prior, dynamic)

    # 函式本體內的敘述不屬於外層表格建構式：進入函式時保存並歸零大括號深度（Codex 4930909275）。
    function_braces = {}
    index, repeat_ends, braces, installs = 0, [], 0, []
    while index < len(words):
        if installs and any(stop <= index for stop, *_ in installs):
            # 依初始式結束位置生效；巢狀函式內的宣告可能比外層宣告先結束（Codex 4930585114）。
            ready = sorted((entry for entry in installs if entry[0] <= index), key=lambda entry: entry[0])
            installs = [entry for entry in installs if entry[0] > index]
            for entry in ready:
                if len(entry) == 2:
                    entry[1]()
                else:
                    _, scope, names, taints = entry
                    scope.update(zip(names, taints))
        # repeat 區塊的 local 在 until 條件內仍可見，條件掃完才關閉作用域。
        while repeat_ends and index >= repeat_ends[-1]:
            repeat_ends.pop()
            if len(scopes) > 1:
                scopes.pop()
        word = words[index]
        if word == "{":
            braces += 1
        elif word == "}":
            braces -= 1
        if word == "local" and index + 1 < len(words) and words[index + 1] == "function":
            if index + 2 < len(words):
                scopes[-1][words[index + 2]] = _STATIC
            index += 1  # 交給 function 分支處理參數與作用域。
            continue
        if word == "local":
            # 名稱、逗號與 `=` 之間可以換行（Codex 4930909249）。
            names, cursor = [], skip_newlines(index + 1)
            while cursor < len(words) and re.fullmatch(_LUA_NAME, words[cursor]):
                names.append(words[cursor])
                cursor = skip_newlines(cursor + 1)
                if cursor < len(words) and words[cursor] == ",":
                    cursor = skip_newlines(cursor + 1)
                else:
                    break
            taints, stop = [_STATIC] * len(names), cursor
            if cursor < len(words) and words[cursor] == "=":
                stop = _expression_end(words, cursor + 1)
                taints = initializer_taints(cursor + 1, stop, len(names))
                # 每個位置的單一名稱初始式都建立別名（Codex 4931446252）。
                links = [initializer_links(begin, end) for begin, end in initializer_parts(cursor + 1, stop)]
            else:
                links = []
            bindings = [declare(scopes[-1], name) for name in names]
            for binding, sources in zip(bindings, links):
                for source in sources:
                    link_alias(binding, source)
            # 新 local 在初始式結束後才生效；初始式內的同名引用仍指外層繫結（Codex 4930400226）。
            installs.append((stop, scopes[-1], names, taints))
            index = cursor
            continue
        if word == "function":
            scopes.append({})
            function_braces[id(scopes[-1])] = braces
            braces = 0
            cursor = index + 1
            while cursor < len(words) and words[cursor] != "(":
                if words[cursor] == ":":
                    scopes[-1]["self"] = _STATIC  # 冒號方法的隱含參數（Codex 4933929804）。
                cursor += 1
            cursor += 1
            while cursor < len(words) and words[cursor] != ")":
                if re.fullmatch(_LUA_NAME, words[cursor]):
                    scopes[-1][words[cursor]] = _STATIC
                cursor += 1
            index = cursor + 1
            continue
        if word == "for":
            cursor = index + 1
            while cursor < len(words) and words[cursor] not in ("=", "in"):
                if re.fullmatch(_LUA_NAME, words[cursor]):
                    pending.append(words[cursor])
                cursor += 1
            index = cursor
            continue
        if word in ("do", "then", "repeat"):
            scopes.append({name: _STATIC for name in pending})
            pending = []
        elif word in ("else", "elseif") and len(scopes) > 1:
            scopes.pop()
            if word == "else":
                scopes.append({})
        elif word == "until" and len(scopes) > 1:
            repeat_ends.append(_expression_end(words, index + 1))
        elif word in _LUA_CLOSERS and len(scopes) > 1:
            closed = scopes.pop()
            if id(closed) in function_braces:
                braces = function_braces.pop(id(closed))
        elif word == "#" and (grouped := grouped_length_parts(index + 1)) is not None:
            parts, after = grouped
            member = after < len(words) and words[after] in _LUA_MEMBER
            for begin, end in parts:
                root = single_name(begin, end)
                if root is not None:
                    path = [w for w in words[begin:end] if w not in ("\n", "(", ")")]
                    source = resolve(root) if root not in _LUA_KEYWORDS else _STATIC
                    dynamic = source == _DYNAMIC or ((member or len(path) > 1) and source == _HOLDS_DYNAMIC)
                else:
                    root = next((w for w in words[begin:end] if re.fullmatch(_LUA_NAME, w)
                                 and w not in _LUA_KEYWORDS), "#")
                    dynamic = tainted(begin, end) == _DYNAMIC
                if dynamic:
                    sites.append((tokens[index][1], root))
                    break
        elif word == "#" and (operand := length_operand(index + 1)) is not None:
            # 運算元可以在下一行或包在括號內（Codex 4931702520）。
            name, after = operand
            member = after < len(words) and words[after] in _LUA_MEMBER
            source = resolve(name) if name not in _LUA_KEYWORDS else _STATIC
            if source == _DYNAMIC or (member and source == _HOLDS_DYNAMIC):
                sites.append((tokens[index][1], name))
        elif (braces <= 0 and (word == "(" or (re.fullmatch(_LUA_NAME, word) and word not in _LUA_KEYWORDS))
              and (index == 0 or words[index - 1] in _LUA_STATEMENT_BOUNDARY or _starts_statement(words, index))
              and (targets := assignment_targets(index)) is not None):
            targets, equals = targets
            stop = _expression_end(words, equals + 1)
            # 右側先求值：別名來源與等級都在更新任何目標之前取得（Codex 4934773092）。
            links = [initializer_links(begin, end) for begin, end in initializer_parts(equals + 1, stop)]
            # 目標比初始式多時，多出來的目標也要更新（nil 或多回傳值），沿用最後一個初始式（Codex 4935607121）。
            # 最後一個初始式不會展開時，多出來的目標是 nil，不連到任何來源（Codex 4938112547）。
            links += [links[-1] if expands(*initializer_parts(equals + 1, stop)[-1]) else []] * (len(targets) - len(links))
            taints = initializer_taints(equals + 1, stop, len(targets))
            # 左側目標也先取得身分：成員目標寫進的是更新前的表格（Codex 4934969773）。
            target_bindings = [binding_of(name) for name, _ in targets]
            # 右側掃完才更新目標：右側的長度運算仍看到賦值前的繫結（Codex 4938892496）。
            installs.append((stop, functools.partial(assign_targets, targets, links, taints, target_bindings,
                                                     list(scopes))))
        index += 1
    return sites


def compare_localizations(old, new, *, old_source=b"", new_source=b""):
    for label, entries in (("OLD", old), ("NEW", new)):
        for item in dynamic_diagnostics(entries):
            warnings.warn(f"{label} {item.subject}：{item.reason}", DynamicLocalizationWarning, stacklevel=2)
    errors, deleted = compare_survival(old, new, old_source=old_source, new_source=new_source)
    if errors:
        raise LocalizationValidationError("OLD 繁中存續檢查失敗：\n" + "\n".join(errors))
    return deleted


def compare_survival(old, new, *, old_source=b"", new_source=b"", verified=None):
    """英文改變可重新翻譯；靜態 key 刪除回報，仍存在的衍生資料不可漏譯。"""
    verified = verified if verified is not None else set()
    errors, deleted = [], []
    # 相同動態產生式仍在時，漏掉其中一個實例不是上游刪除整個 key。
    prefix_pattern = rb'\[\s*[\"\']([^\"\']+)[\"\']\s*\.\.'
    # 註解內的寫法不會產生 key，只掃程式碼（SYP-739 lint-comment-dynamic-prefix-false-block）。
    prefixes = (set(re.findall(prefix_pattern, strip_lua_comments(old_source)))
                & set(re.findall(prefix_pattern, strip_lua_comments(new_source))))
    old_moods, new_moods = getattr(old, "mood_types", None), getattr(new, "mood_types", None)
    if prefixes and old_moods is not None and new_moods is not None and old_moods != new_moods:
        errors.append(f"MoodSettings.mood_types 清單改變：移除 {sorted(old_moods - new_moods)}；"
                      f"新增 {sorted(new_moods - old_moods)}")
    for prefix in sorted(prefixes):
        start = 'return["' + prefix.decode("utf-8")
        old_keys = {key for key in old if key.startswith(start)}
        new_keys = {key for key in new if key.startswith(start)}
        # 只新增 key 不會讓 OLD 繁中消失；新 key 的翻譯由缺繁中檢查負責。
        if old_keys - new_keys:
            errors.append(f"動態 key 清單改變（來源前綴 {prefix.decode('utf-8')}）："
                          f"移除 {sorted(old_keys - new_keys)}；新增 {sorted(new_keys - old_keys)}")
    for key, fields in sorted(old.items()):
        positions = _protected(fields, key)
        if key not in new:
            if key.startswith("return"):
                deleted.append(key)
            generated = any(key.startswith('return["' + prefix.decode("utf-8")) for prefix in prefixes)
            # 語系映射被移除時，輸出可能整個消失，但來源位置式資料依然存在。
            retained_tuple = any(
                name.startswith("local") and value.get("[1]") == fields.get(EN)
                and value.get("[1]") is not None and any(value.get(p) == fields.get(TW) for p in _protected(value))
                and name in new and new[name].get("[1]") == value.get("[1]")
                for name, value in old.items()
            ) if TW in fields else False
            mapping_loss = key.startswith("mapping") and any(
                name.startswith("return") and name.endswith(fields[EN][1] + '"]')
                and fields[TW][1] in value.get(TW, ("", ""))[1]
                and name in new and new[name].get(EN) == value.get(EN)
                and fields[TW][1] not in new[name].get(TW, ("", ""))[1]
                for name, value in old.items()
            )
            if positions and (generated or retained_tuple or mapping_loss):
                errors.append(f"{key} 欄位 {', '.join(positions)}：動態繁中消失")
            continue
        current = new[key]
        english = EN if EN in fields else "[1]"
        english_changed = (english in current and current[english][0] != "proxy"
                           and fields.get(english, (None,))[0] != "proxy"
                           and current[english] != fields.get(english))
        # 英文更新可調整其他欄位，但不能跳過原有繁中欄位的有效性檢查。
        if not english_changed and positions and len(current) < len(fields):
            removed = sorted(fields.keys() - current.keys())
            errors.append(f"{key} 欄位 {', '.join(removed)}：欄位數由 {len(fields)} 減少為 {len(current)}")
        for position in positions:
            if position in current and current[position][0] == "proxy":
                continue
            if (position not in current or current[position][0] != "string"
                    or not current[position][1].strip()):
                errors.append(f"{key} 欄位 {position}：繁中遺失／欄位數減少")
            elif fields[position][0] != "proxy":
                verified.add((key, position))
    return errors, deleted


def validate_survival(before, after, *, mood_types=None, old_mood_types=None, new_mood_types=None):
    moods = resolve_mood_types(mood_types)
    old = load_localization(before, mood_types=moods if old_mood_types is None else old_mood_types)
    new = load_localization(after, mood_types=moods if new_mood_types is None else new_mood_types)
    return compare_localizations(old, new, old_source=before, new_source=after)
