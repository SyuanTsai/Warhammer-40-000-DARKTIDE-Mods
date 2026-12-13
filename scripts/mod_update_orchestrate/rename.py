"""Fail-closed admission and byte-preserving records for upstream directory renames."""

import json
import re
from dataclasses import replace
from html import escape

from scripts.localization_lint import runtime
from scripts.mod_update_watch.registry import README_MOD, _load_overrides, _normalized_name, _read_hash, load_registry
from scripts.mod_update_watch.safe_extract import WINDOWS_DEVICE

from .loc_layout import _TOKEN, decode_lua_string
from .records import README_FIELDS, _readme_values
from .tree import MODS, TreeError, is_localization, locate_mod, read_repo_tree, read_tree

BLOCK = "BLOCKED：壓縮檔須有唯一 .mod 入口，且其父目錄須符合登錄"


def reject(detail):
    return TreeError(f"{BLOCK}（rename：{detail}）")


def localization(tree):
    paths = [path for path in tree if is_localization(path)]
    if len(paths) != 1:
        raise reject("R3-5 須有唯一靜態本地化檔")
    entries = runtime.load_localization(tree[paths[0]])
    if getattr(entries, "unverified_sites", ()) or getattr(entries, "unverified_keys", ()):
        raise reject("R3-5 無法驗證靜態本地化")
    return paths[0], entries


def mod_id(source, directory=None):
    # Ignore comments, retaining complete string tokens; never execute an upstream .mod.
    tokens = [token.group() for token in _TOKEN.finditer(source.decode("utf-8-sig"))
              if token.lastgroup != "trivia"]
    calls = [i for i, token in enumerate(tokens) if token == "new_mod" and tokens[i + 1:i + 2] == ["("]]
    if len(calls) != 1:
        raise reject("R3-4 須有唯一 new_mod")
    start = calls[0]
    identifier = decode_lua_string(tokens[start + 2])
    if directory is None:
        if not identifier:
            raise reject("R3-1 OLD mod id 須為靜態字串")
        return identifier
    if (tokens[start + 3:start + 5] != [",", "{"]
            or identifier != directory):
        raise reject("R3-4 mod id 不符合目錄")
    # Parse the options as a table of expressions, rejecting computed/duplicate fields.
    index, depth, options = start + 5, 1, {}
    while index < len(tokens) and depth:
        token = tokens[index]
        if depth == 1 and token in ("mod_script", "mod_data", "mod_localization"):
            if token in options or tokens[index + 1:index + 2] != ["="]:
                raise reject("R3-4 重複或非靜態路徑")
            value = decode_lua_string(tokens[index + 2])
            if tokens[index + 3:index + 4] not in ([","], ["}"]):
                raise reject("R3-4 路徑須為單一靜態字串")
            options[token] = value
        depth += (token == "{") - (token == "}")
        index += 1
    prefix = f"{directory}/scripts/mods/{directory}/"
    if (len(options) != 3 or any(not value or not value.startswith(prefix)
                               or any(part in (".", "..", "") for part in value.split("/"))
                               or "\\" in value for value in options.values())):
        raise reject("R3-4 三個路徑須位於新目錄")
    return directory


def admit(root, git, base_oid, mod, extracted):
    mods, errors = load_registry(root)
    errors = [item for item in errors if item.nexus_id == mod.nexus_id
              or item.nexus_id is None and item.name in ("overrides.json", "README.md", "mods")]
    if (errors or len([item for item in mods if item.nexus_id == mod.nexus_id]) != 1
            or not (root / MODS / mod.directory).is_dir()):
        raise reject("R3-1 登錄須唯一且 OLD 存在")
    target = locate_mod(extracted)
    directory = target.name
    if (directory == mod.directory or not re.fullmatch(r"[\w.-](?:[\w. -]*[\w-])?", directory)
            or directory.startswith(".") or WINDOWS_DEVICE.fullmatch(directory.partition(".")[0].rstrip())):
        raise reject("R3-2 目錄不安全或未改名")
    folded, normalized = directory.casefold(), _normalized_name(directory)
    if any(path.name.casefold() == folded for path in (root / MODS).iterdir()):
        raise reject("R3-3 mods 已占用目錄")
    for path in (root / ".hash").glob("*"):
        if path.is_file():
            fields = _read_hash(path)
            # The renamed MOD's own record names O, or may already use the new display name.
            if fields.get("nexus_id") == str(mod.nexus_id):
                continue
            if (path.stem.casefold() == folded or fields.get("repo_directory", "").casefold() == folded
                    or any(_normalized_name(value) == normalized for value in
                           (fields.get("mod", ""), re.split(r"[\s-]", fields.get("filename", ""))[0]))):
                raise reject("R3-3 .hash 已占用目錄")
    errors = []
    # Include malformed overrides, and all owners (also the current Nexus ID).
    overrides, _ = _load_overrides(root, errors)
    if errors or any(value.casefold() == folded for value in overrides.values()):
        raise reject("R3-3 overrides 已占用或無效")
    if any((match := README_MOD.match(line)) and int(match[2]) != mod.nexus_id
           and _normalized_name(match[1]) == normalized
           for line in (root / "README.md").read_text(encoding="utf-8-sig").splitlines()):
        raise reject("R3-3 README 已占用目錄")
    new = read_tree(target, include_localization=True)
    entry = next(path for path in new if path.casefold().endswith(".mod"))
    new_id = mod_id(new[entry], directory)
    # The committed tree alone cannot reveal a checkout junction at its root.
    # Validate the on-disk source before it can be recursively removed.
    read_tree(root / MODS / mod.directory, include_localization=True)
    old = read_repo_tree(git, base_oid, (MODS / mod.directory).as_posix())
    old_path, _ = localization(old)
    new_path, _ = localization(new)
    old_entries = [path for path in old if path.casefold().endswith(".mod")]
    if len(old_entries) != 1:
        raise reject("R3-1 OLD 須有唯一 .mod")
    old_id = mod_id(old[old_entries[0]])
    proof = {"from": mod.directory, "to": directory, "modIdFrom": old_id, "modIdTo": new_id, "droppedKeys": []}
    return target, replace(mod, directory=directory), (proof, old, old_path, new_path)


def receipt_line(proof):
    return "renameRoute: " + json.dumps(proof, ensure_ascii=True)


def protect(old, new, proof, emit):
    before, after = runtime.load_localization(old), runtime.load_localization(new)
    proof["droppedKeys"] = sorted(key for key, fields in before.items() if runtime._protected(fields, key) and key not in after)
    if proof["droppedKeys"]:
        emit(receipt_line(proof))
        raise reject("R3-11 droppedKeys 非空")
    for key, fields in before.items():
        for field in runtime._protected(fields, key):
            if after.get(key, {}).get(field) != fields[field]:
                raise reject(f"R3-6 OLD zh-TW 遺失或變更：{key}")


def check_dropped(old, new, proof, emit):
    before, after = runtime.load_localization(old), runtime.load_localization(new)
    proof["droppedKeys"] = sorted(key for key, fields in before.items() if runtime._protected(fields, key) and key not in after)
    if proof["droppedKeys"]:
        emit(receipt_line(proof))
        raise reject("R3-11 droppedKeys 非空")


def order(before, old, new):
    if before is None:
        raise reject("R3-7 load order 不存在")
    token = re.compile(rb"^(?:\xef\xbb\xbf)?[ \t]*(?:--[ \t]*)?(?P<name>" + re.escape(old.encode())
                       + rb")(?=[ \t]*(?:--[^\r\n]*)?(?:\r?\n|$))", re.MULTILINE)
    matches = list(token.finditer(before))
    if len(matches) != 1:
        raise reject("R3-7 load order token 必須恰好一次")
    match = matches[0]
    return before[:match.start("name")] + new.encode() + before[match.end("name"):]


def readme(before, nexus_id, values, name):
    if not name or any(ord(char) < 32 for char in name):
        raise reject("Q2 缺少官方 mod_name")
    safe = escape(name, quote=False).replace("[", "&#91;").replace("]", "&#93;")
    lines = before.decode("utf-8-sig").splitlines(keepends=True)
    active, found, seen = False, 0, set()
    fields = _readme_values(values)
    for index, line in enumerate(lines):
        bare = line.rstrip("\r\n")
        if line.startswith("#"):
            match = README_MOD.match(bare)
            active = bool(match and int(match[2]) == nexus_id)
            if active:
                found += 1
                lines[index] = line[:match.start(1)] + safe + line[match.end(1):]
        if active and (field := re.match(r"^- ([^：]+)：", bare)) and field[1] in README_FIELDS:
            if field[1] in seen:
                raise reject("R3-7 README 欄位重複")
            seen.add(field[1])
            value = fields[README_FIELDS[field[1]]]
            if field[1] == "MOD 版本" and bare[field.end():].lstrip().startswith("Version "):
                value = "Version " + value
            lines[index] = line[:field.end()] + value + line[len(bare):]
    if found != 1 or seen != README_FIELDS.keys():
        raise reject("R3-7 README 須有唯一條目及四欄")
    return "".join(lines).encode("utf-8-sig" if before.startswith(b"\xef\xbb\xbf") else "utf-8")
