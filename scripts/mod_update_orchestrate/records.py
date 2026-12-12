"""維持既有 README 與 .hash 紀錄格式。"""

import json
import re
from html import escape, unescape

from scripts.mod_update_watch.nexus import GAME_DOMAIN
from scripts.mod_update_watch.registry import README_MOD, README_REMOVED, TAIPEI, _readme_entries, parse_uploaded

from .base import digest
from .tree import TreeError

README_FIELDS = {
    "MOD 網站最後更新日期": "nexus_last_updated",
    "MOD 版本": "version",
    "MOD 檔案名稱": "filename",
    "手動維護最後下載日期": "downloaded",
}
PENDING = "（待補）"
SOURCE_TYPE = "- 來源類型："
HOTFIX_FIELDS = (SOURCE_TYPE + "作者 hotfix", "- 來源網址：")
COMMUNITY_TYPE = re.compile(
    SOURCE_TYPE + r"(?:[^；]+社群公開測試版；版本號與 ZIP 內 info\.json 一致。"
    r"|[^；]+社群修正；ZIP 未提供作者發行版號，上述修正識別沿用本分支既有提交標記。)")
COMMUNITY_NOTE = re.compile(
    r"- 來源欄位說明：Nexus 欄位僅記錄上游正式版參考；本次 ZIP 來自社群 GitHub fork，"
    r"Main file ID 與 Main file uploaded at UTC 均不適用，(?:記為 not-applicable|因此記為 `not-applicable`)。")
COMMUNITY_LINKS = ("- 社群來源：", "- 社群程式來源：")
OFFICIAL_SOURCE = SOURCE_TYPE + "Nexus 正式主檔（Main file ID {file_id}，Main file uploaded at UTC {uploaded}）"
OFFICIAL_TYPE = re.compile(OFFICIAL_SOURCE.format(
    file_id=r"[1-9][0-9]*", uploaded=r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?Z"))
SECTION = re.compile(r"^# (?P<name>.+?)\s*$")
REMOVED_ENTRY_REQUIRED = "BLOCKED：README 已有相同 Nexus ID（C1：須為唯一移除區條目）"
UPDATE_BRANCH_PREFIX = "Update/"
REMOVED_MANUAL_MERGE = "移除區 PR 需人工合併"
REMOVED_REVIEW_NOTICE = "移除區還原 PR，需人工合併"
REMOVED_ROUTE_LINE = re.compile(
    r"^\s*(?:[>`*_]\s*|[-+]\s+|[0-9]+[.)]\s+)*removedRoute\s*[`*_]*\s*:\s*[`*_]*",
    re.IGNORECASE,
)
REMOVED_ROUTE_MENTION = re.compile(r"(?<![a-z0-9])removedRoute(?![a-z0-9])", re.IGNORECASE)


def removed_route_lines(body, *, include_mentions=False):
    match = REMOVED_ROUTE_MENTION.search if include_mentions else REMOVED_ROUTE_LINE.match
    return tuple(line for line in body.splitlines() if match(line))


def mentions_removed_route(body):
    return bool(REMOVED_ROUTE_MENTION.search(body))


def removed_entry(readme_text, nexus_id, *, if_listed=False):
    """Return the unique removed heading, without changing registry membership."""
    removed = False
    entries = []
    for line in readme_text.splitlines():
        if README_REMOVED.match(line):
            removed = True
        if (match := README_MOD.match(line)) and int(match[2]) == nexus_id:
            entries.append((removed, match[1]))
    if if_listed and not any(is_removed for is_removed, _ in entries):
        return None
    if len(entries) != 1 or not entries[0][0]:
        raise TreeError(REMOVED_ENTRY_REQUIRED)
    return entries[0][1]


def removed_readme_entry(root, nexus_id):
    try:
        text = (root / "README.md").read_text(encoding="utf-8-sig")
    except (OSError, UnicodeError):
        return None
    return removed_entry(text, nexus_id, if_listed=True)


def has_removed_route_receipt(body):
    """Validate the removed-update baseline receipt before publication."""
    lines = removed_route_lines(body, include_mentions=True)
    if len(lines) != 1:
        return False
    line = lines[0]
    if not (marker := REMOVED_ROUTE_LINE.match(line)):
        return False
    payload = line[marker.end():].strip()
    if any(char in marker[0] for char in "`*_"):
        payload = payload.rstrip("`*_ \t")
    try:
        receipt = json.loads(payload)
    except (ValueError, RecursionError):
        return False
    if not isinstance(receipt, dict) or receipt.get("readmeSection") != "移除的MOD":
        return False
    for field in ("deletionCommit", "baselineCommit"):
        oid = receipt.get(field)
        if not isinstance(oid, str) or not re.fullmatch(r"[a-f0-9]{40}(?:[a-f0-9]{24})?", oid):
            return False
    files = receipt.get("baselineFiles")
    return (isinstance(files, dict) and bool(files)
            and all(path and isinstance(digest, str) and re.fullmatch(r"[a-f0-9]{64}", digest)
                    for path, digest in files.items()))


def validate_removed_readme(before, after, nexus_id):
    """Only the four target value lines may differ, including their original EOL."""
    old = before.decode("utf-8-sig").splitlines(keepends=True)
    new = after.decode("utf-8-sig").splitlines(keepends=True)
    removed_entry("".join(old), nexus_id)
    active, allowed, seen = False, set(), set()
    for index, line in enumerate(old):
        if line.startswith("#"):
            match = README_MOD.match(line.rstrip("\r\n"))
            active = bool(match and int(match[2]) == nexus_id)
        if active and (field := re.match(r"^- ([^：]+)：", line)) and field[1] in README_FIELDS:
            if field[1] in seen:
                raise TreeError("BLOCKED：README 已有相同 Nexus ID（C7：更新欄位重複）")
            seen.add(field[1])
            allowed.add(index)
    valid = (before.startswith(b"\xef\xbb\xbf") == after.startswith(b"\xef\xbb\xbf")
             and len(old) == len(new) and seen == README_FIELDS.keys())
    if valid:
        for index, (left, right) in enumerate(zip(old, new)):
            if index in allowed:
                prefix = left[:left.index("：") + 1]
                valid &= (right.startswith(prefix) and left[len(left.rstrip("\r\n")):] ==
                          right[len(right.rstrip("\r\n")):])
            else:
                valid &= left == right
    if not valid:
        raise TreeError("BLOCKED：README 已有相同 Nexus ID（C7：README 僅可更新原位四欄）")


def validate_staged_removed_readme(git, base_oid, nexus_id):
    try:
        before = git("cat-file", "blob", f"{base_oid}:README.md", raw=True)
        after = git("cat-file", "blob", ":README.md", raw=True)
        validate_removed_readme(before, after, nexus_id)
    except TreeError:
        raise
    except ValueError as error:
        raise TreeError(f"BLOCKED：README 已有相同 Nexus ID（C7：無法核對 README blob：{error}）") from error


def readme_blob(git, revision):
    try:
        return git("cat-file", "blob", f"{revision}:README.md", raw=True)
    except ValueError as error:
        raise TreeError(f"BLOCKED：README（C7：無法核對 README blob：{error}）") from error


def validate_staged_readme(git, expected):
    if readme_blob(git, "") != expected:
        raise TreeError("BLOCKED：README（C7：暫存內容與基準上的預期 MOD 條目異動不符）")


def _utc(moment):
    return moment.isoformat().replace("+00:00", "Z") if moment else PENDING


def updates(receipt, issue, mod, filename, archive, downloaded, *, route="update", previous=None, readme=None):
    body = issue.get("body") or ""
    uploaded = receipt.uploaded_at
    if not uploaded:
        match = re.search(r"^- 上傳時間：([^\r\n]+) UTC / ", body, re.MULTILINE)
        uploaded = match[1] + "Z" if match else ""
    uploaded_at = parse_uploaded(uploaded)
    page_updated = parse_uploaded(receipt.page_updated_at)
    last_updated = page_updated or uploaded_at
    canonical_name = receipt.filename or filename
    if route == "new" and not canonical_name:
        match = re.search(r"^- 檔名：([^\r\n]+)", body, re.MULTILINE)
        canonical_name = unescape(match[1]) if match and match[1] != "未提供" else ""
    if any(ord(char) < 32 or char in "/\\" for char in canonical_name):
        raise ValueError("檔名含不安全字元")
    if route == "update" and (not canonical_name or not last_updated or not uploaded_at):
        raise ValueError("缺少可核對的 Nexus 主檔檔名或上傳時間")
    values = {
        "nexus_id": str(mod.nexus_id),
        "nexus_url": f"https://www.nexusmods.com/{GAME_DOMAIN}/mods/{mod.nexus_id}",
        "nexus_page_version": receipt.page_version or (receipt.version if route == "update" else PENDING),
        "nexus_last_updated": _utc(page_updated if route == "new" else last_updated),
        "main_file_id": str(receipt.file_id),
        "version": receipt.version,
        "main_file_uploaded_at_utc": _utc(uploaded_at),
        "filename": canonical_name or PENDING,
        "size_bytes": str(archive.stat().st_size),
        "sha256": digest(archive),
        "acquisition_method": "drive-intake",
        "drive_intake_md5": receipt.md5,
        "downloaded": downloaded,
    }
    if route == "new" and receipt.version in ("未知", "unknown"):
        values["version"] = PENDING
    if route == "hotfix":
        previous = previous or {}
        last_official = parse_uploaded(previous.get("nexus_last_updated"))
        if not last_official and readme:
            entry = next((entry for entry in _readme_entries(readme) if entry.nexus_id == mod.nexus_id), None)
            last_official = entry.uploaded_utc if entry else None
        values.update(
            nexus_page_version=previous.get("nexus_page_version") or PENDING,
            nexus_last_updated=_utc(last_official),
            main_file_id="not-applicable", main_file_uploaded_at_utc="not-applicable",
            acquisition_method="author-hotfix", source_url=receipt.source_url,
        )
        del values["drive_intake_md5"]
    return values


def update_hash(path, values, directory):
    raw = path.read_bytes() if path.exists() else b""
    bom = raw.startswith(b"\xef\xbb\xbf")
    lines = raw.decode("utf-8-sig").splitlines()
    was_hotfix = any(line.strip() == "acquisition_method=author-hotfix" for line in lines)
    removed = set()
    if was_hotfix and values.get("acquisition_method") == "drive-intake" and "source_url" not in values:
        removed.add("source_url")
    if values.get("acquisition_method") == "author-hotfix":
        removed.add("drive_intake_md5")
    remaining = {key: value for key, value in values.items() if key != "downloaded"}
    if directory and not any(line.partition("=")[0].strip() == "repo_directory" for line in lines):
        remaining["repo_directory"] = directory
    written = set()
    new_lines = []
    for line in lines:
        key, separator, _ = line.partition("=")
        key = key.strip()
        if separator and key in removed:
            continue
        if separator and key in remaining:
            if key not in written:
                new_lines.append(f"{key}={remaining[key]}")
                written.add(key)
        else:
            new_lines.append(line)
    new_lines.extend(f"{key}={value}" for key, value in remaining.items() if key not in written)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(("\n".join(new_lines) + "\n").encode("utf-8-sig" if bom else "utf-8"))


def _readme_values(values):
    readme_values = dict(values)
    moment = parse_uploaded(values["nexus_last_updated"])
    readme_values["nexus_last_updated"] = (
        moment.astimezone(TAIPEI).strftime("Last updated %d %B %Y, %I:%M%p") if moment else PENDING)
    if values.get("acquisition_method") != "author-hotfix" and values["filename"].lower().endswith((".zip", ".rar", ".7z")):
        readme_values["filename"] = values["filename"].rsplit(".", 1)[0]
    return readme_values


def _write_readme(path, raw, lines):
    updated = "".join(lines).encode("utf-8-sig" if raw.startswith(b"\xef\xbb\xbf") else "utf-8")
    path.write_bytes(updated)
    return updated


def _sections(lines):
    """活躍 MOD 分區從一級標題開始，且至少包含一筆 Nexus 條目。"""
    headings = [(index, match["name"]) for index, line in enumerate(lines)
                if (match := SECTION.fullmatch(line.rstrip("\r\n")))]
    for (start, name), (end, _) in zip(headings, headings[1:] + [(len(lines), "")]):
        if README_REMOVED.match(lines[start].rstrip("\r\n")):
            break
        entries = [index for index in range(start + 1, end) if README_MOD.match(lines[index].rstrip("\r\n"))]
        if entries:
            insertion = next((index for index in range(entries[-1] + 1, end)
                              if lines[index].startswith("#")), end)
            while insertion > entries[-1] and not lines[insertion - 1].strip():
                insertion -= 1
            yield name, insertion


def readme_sections(path):
    return [name for name, _ in _sections(path.read_bytes().decode("utf-8-sig").splitlines(keepends=True))]


def mark_private_readme(path, nexus_id, *, raw=None):
    raw = path.read_bytes() if raw is None else raw
    lines = raw.decode("utf-8-sig").splitlines(keepends=True)
    headings = []
    for index, line in enumerate(lines):
        if README_REMOVED.match(line.rstrip("\r\n")):
            break
        if (match := README_MOD.match(line)) and int(match[2]) == nexus_id:
            headings.append(index)
    if len(headings) != 1:
        raise ValueError("README 須有唯一的私人修正 MOD 條目")
    start = headings[0]
    end = next((index for index in range(start + 1, len(lines)) if lines[index].startswith("#")), len(lines))
    label = "- 私人修正（非官方）："
    if any(line.startswith(label) for line in lines[start + 1:end]):
        path.write_bytes(raw)
        return raw
    while end > start + 1 and not lines[end - 1].strip():
        end -= 1
    newline = "\r\n" if lines[start].endswith("\r\n") else "\n"
    if not lines[end - 1].endswith(("\r", "\n")):
        lines[end - 1] += newline
    lines.insert(end, label + "（待補說明）" + newline)
    return _write_readme(path, raw, lines)


def insert_readme(path, section, name, summary, values, *, raw=None):
    raw = path.read_bytes() if raw is None else raw
    lines = raw.decode("utf-8-sig").splitlines(keepends=True)
    positions = [position for heading, position in _sections(lines) if heading == section]
    if len(positions) != 1:
        raise ValueError("README 須有唯一的目標 MOD 分區")
    position = positions[0]
    newline = "\r\n" if lines[position - 1].endswith("\r\n") else "\n"
    readme_values = _readme_values(values)
    safe_name = escape(name, quote=False).replace("[", "&#91;").replace("]", "&#93;")
    entry = [f"### [{safe_name}]({values['nexus_url']})",
             f"    {escape(summary, quote=False)}",
             *(f"- {label}：{readme_values[key]}" for label, key in README_FIELDS.items())]
    if not lines[position - 1].endswith(("\r", "\n")):
        lines[position - 1] += newline
    lines[position:position] = [newline, *(line + newline for line in entry)]
    if position + len(entry) + 1 < len(lines) and lines[position + len(entry) + 1].strip():
        lines.insert(position + len(entry) + 1, newline)
    return _write_readme(path, raw, lines)


def _sync_readme_sources(lines, source_lines, insert_at, values):
    method = values.get("acquisition_method")
    file_id = values.get("main_file_id", "")
    uploaded = parse_uploaded(values.get("main_file_uploaded_at_utc"))
    official = (OFFICIAL_SOURCE.format(file_id=file_id, uploaded=_utc(uploaded))
                if method == "drive-intake" and re.fullmatch(r"[1-9][0-9]*", file_id) and uploaded else "")
    hotfix_url = values.get("source_url") if method == "author-hotfix" else None
    if not (official or hotfix_url):
        return
    community = any(COMMUNITY_TYPE.fullmatch(line) or COMMUNITY_NOTE.fullmatch(line)
                    for line in source_lines.values())
    for index, line in source_lines.items():
        replacement = line
        if (line == HOTFIX_FIELDS[0] or (line.startswith(HOTFIX_FIELDS[1] + "<")
                and line.endswith(">") and source_lines.get(index - 1) == HOTFIX_FIELDS[0])):
            replacement = ""
        elif community and line.startswith(COMMUNITY_LINKS):
            replacement = "- 歷史" + line.removeprefix("- ")
        elif COMMUNITY_NOTE.fullmatch(line):
            replacement = ""
        elif COMMUNITY_TYPE.fullmatch(line) or OFFICIAL_TYPE.fullmatch(line):
            replacement = official
        if replacement != line:
            lines[index] = replacement + lines[index][len(line):] if replacement else ""

    if hotfix_url:
        newline = "\r\n" if lines[insert_at - 1].endswith("\r\n") else "\n"
        if not lines[insert_at - 1].endswith(("\r", "\n")):
            lines[insert_at - 1] += newline
        lines[insert_at:insert_at] = [HOTFIX_FIELDS[0] + newline,
                                     f"{HOTFIX_FIELDS[1]}<{hotfix_url}>" + newline]


def update_readme(path, nexus_id, values, *, raw=None):
    raw = path.read_bytes() if raw is None else raw
    lines = raw.decode("utf-8-sig").splitlines(keepends=True)
    readme_values = _readme_values(values)
    in_removed = False
    try:
        removed_entry(raw.decode("utf-8-sig"), nexus_id)
        in_removed = True
    except TreeError:
        pass

    found = 0
    active = False
    seen = set()
    source_lines = {}
    insert_at = None
    for index, line in enumerate(lines):
        bare = line.rstrip("\r\n")
        if line.startswith("#"):
            if README_REMOVED.match(bare) and not in_removed:
                break
            match = README_MOD.match(bare)
            active = bool(match and int(match[2]) == nexus_id)
            found += active
        if active and (field := re.match(r"^- ([^：]+)：", bare)) and field[1] in README_FIELDS:
            if field[1] in seen:
                raise ValueError("README 的 MOD 欄位重複")
            seen.add(field[1])
            value = readme_values[README_FIELDS[field[1]]]
            if field[1] == "MOD 版本" and bare[field.end():].lstrip().startswith("Version "):
                value = "Version " + value
            lines[index] = f"- {field[1]}：{value}" + line[len(bare):]
            if field[1] == "手動維護最後下載日期":
                insert_at = index + 1
        if active and bare.startswith((SOURCE_TYPE, HOTFIX_FIELDS[1], "- 來源欄位說明：", *COMMUNITY_LINKS)):
            source_lines[index] = bare
    if found != 1 or seen != README_FIELDS.keys():
        raise ValueError("README 須有唯一的 MOD 條目及四個更新欄位")
    if not in_removed:
        _sync_readme_sources(lines, source_lines, insert_at, values)
    return _write_readme(path, raw, lines)
