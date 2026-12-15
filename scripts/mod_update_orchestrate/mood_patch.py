"""SYP-832 R5：VFX Swapper 678 的 mood 名稱繁中是私人 zh-TW patch。

上游的 mood 迴圈只有 en 與 zh-cn。更新時，把 OLD 既有的 `mood_names_zh_tw` 名稱表與
迴圈內的 zh-tw 欄位原樣重套到上游 NEW，再由 Skill 以 mood 清單證據驗證整份檔案。
任何形狀不符都不重套，交由 Skill 阻擋。
"""

import json
import re

from scripts.localization_lint.runtime import resolve_mood_types

# 上游迴圈，逐行比對；縮排與換行由 NEW 決定。
_UPSTREAM_LOOP = re.compile(
    rb"(?P<indent>[ \t]*)for mood_type, _ in pairs\(MoodSettings\.mood_types\) do(?P<nl>\r?\n)"
    rb"[ \t]*local label = string\.gsub\(mood_type, \"_\", \" \"\)\r?\n"
    rb"[ \t]*localizations\[\"hide_mood_vfx_\" \.\. mood_type\] = \{\r?\n"
    rb"[ \t]*en = \"Disable \" \.\. label,\r?\n"
    rb"(?P<zh_cn>(?P<field_indent>[ \t]*)\[\"zh-cn\"\] = \"\xe7\xa6\x81\xe7\x94\xa8\" \.\. label,\r?\n)"
    rb"[ \t]*\}\r?\n"
    rb"[ \t]*end"
)
_ZH_TW_FIELD = '["zh-tw"] = "停用 " .. (mood_names_zh_tw[mood_type] or label),'.encode("utf-8")
_OLD_ZH_TW_LINE = re.compile(rb"^[ \t]*" + re.escape(_ZH_TW_FIELD) + rb"\r?$", re.MULTILINE)
# 名稱表：頂層 local 宣告到第一個行首的 `}`。內容只接受字面名稱與字串值，交給 Skill 再證明。
_OLD_NAME_TABLE = re.compile(rb"^local mood_names_zh_tw = \{\r?\n(?:[^\n]*\n)*?\}\r?$", re.MULTILINE)
_NAME_ENTRY = re.compile(r'^\s*(?:([A-Za-z_][A-Za-z0-9_]*)|\["([A-Za-z_][A-Za-z0-9_]*)"\])\s*=\s*"([^"\\\r\n]*)",?\s*$')
_MOOD_LOOP = re.compile(rb"pairs\(MoodSettings\.mood_types\)")


def reapply_mood_name_patch(old, new):
    """Return NEW with OLD's private mood-name patch, or NEW unchanged when any shape differs."""
    if not isinstance(old, bytes) or not isinstance(new, bytes) or b"mood_names_zh_tw" in new:
        return new
    loops = list(_UPSTREAM_LOOP.finditer(new))
    tables = list(_OLD_NAME_TABLE.finditer(old))
    if len(loops) != 1 or len(tables) != 1 or len(_OLD_ZH_TW_LINE.findall(old)) != 1:
        return new
    loop = loops[0]
    newline = loop.group("nl")
    if loop.group("indent") or (b"\r\n" in new) != (newline == b"\r\n"):
        return new
    table = re.sub(rb"\r?\n", newline, tables[0].group(0).rstrip(b"\r"))
    zh_tw = loop.group("field_indent") + _ZH_TW_FIELD + newline
    zh_cn_end = loop.end("zh_cn")
    return (new[:loop.start()] + table + newline + newline + new[loop.start():zh_cn_end]
            + zh_tw + new[zh_cn_end:])


def mood_name_entries(source):
    """Read the literal `mood_names_zh_tw` table; None when it is absent or not plain literals."""
    tables = list(_OLD_NAME_TABLE.finditer(source)) if isinstance(source, bytes) else []
    if len(tables) != 1:
        return None
    try:
        lines = tables[0].group(0).decode("utf-8").splitlines()[1:-1]
    except UnicodeDecodeError:
        return None
    entries = {}
    for line in lines:
        if not line.strip():
            continue
        match = _NAME_ENTRY.match(line)
        if match is None:
            return None
        name = match.group(1) or match.group(2)
        if name in entries:
            return None
        entries[name] = match.group(3)
    return entries


def write_mood_list_evidence(directory, source, mood_types=None):
    """Write the reviewed mood list and name map the Skill reads; None when NEW has no mood loop."""
    if not isinstance(source, bytes) or not _MOOD_LOOP.search(source):
        return None
    moods = resolve_mood_types(mood_types)
    names = mood_name_entries(source) or {}
    directory.mkdir(parents=True)
    fields = ", ".join(f"{name} = {index}" for index, name in enumerate(moods, 1))
    (directory / "mood_settings.lua").write_bytes(f"return {{ mood_types = {{ {fields} }} }}\n".encode("utf-8"))
    # 缺名稱就不列入，讓 Skill 以 dynamic_list_mapping_incomplete 阻擋。
    mapping = {
        "schemaVersion": 1,
        "sourcePath": "mood_settings.lua",
        "entries": {name: names[name] for name in moods if name in names},
    }
    path = directory / "map.json"
    path.write_text(json.dumps(mapping, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return path
