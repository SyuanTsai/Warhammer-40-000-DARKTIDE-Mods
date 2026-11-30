"""檢查 localization 的 LuaJIT 語法、受控載入、繁中存續與新詞條覆蓋。

PR 與索引比對要求新增詞條及英文有變動的詞條提供可見的繁中。
詞條格式、英文原文例外清單和已知限制請見同目錄的 README.md。
"""

import json
import subprocess
import sys
from pathlib import Path

from scripts.test_env import resolve_luajit
from .runtime import (LocalizationValidationError, compare_localizations, dynamic_diagnostics,
                      load_localization, resolve_mood_types, translation_coverage)

SUFFIX = "_localization.lua"
MOD_ROOT = "Warhammer 40,000 DARKTIDE/mods/"
ENGLISH_OK_PATH = "scripts/localization_lint/english_ok.json"
COMPILE_LUA = """\
local source = assert(io.stdin:read('*a'))
local chunk, diagnostic = load(source, '=stdin', 't')
if not chunk then
    io.stderr:write(diagnostic, '\\n')
    os.exit(1)
end
"""


class LocalizationSyntaxError(RuntimeError):
    pass


def lint_paths(paths, *, read=lambda path: Path(path).read_bytes(), mood_types=None):
    _lint_paths(paths, read=read, mood_types=mood_types)


def _lint_paths(paths, *, read, mood_types, read_baseline=None, english_ok=None):
    errors = []
    luajit = None
    moods = None
    status = "NOT VERIFIED：" if read_baseline is not None else ""
    english_ok = english_ok or {}
    paths = tuple(paths)
    changed = set(paths)
    for path in (*paths, *sorted(english_ok.keys() - changed)):
        if not path.endswith(SUFFIX):
            continue
        if luajit is None:
            luajit = resolve_luajit()
            if luajit is None:
                raise LocalizationSyntaxError(
                    "找不到 LuaJIT，請執行 python -m scripts.test_env 檢查"
                )
        source = read(path)
        try:
            result = subprocess.run([luajit, "-E", "-e", COMPILE_LUA], input=source,
                                    capture_output=True, timeout=10)
        except (OSError, subprocess.TimeoutExpired) as error:
            raise LocalizationSyntaxError(f"無法執行 LuaJIT：{error}") from error
        if result.returncode:
            diagnostic = result.stderr.decode("utf-8", errors="replace").strip()
            _, separator, detail = diagnostic.partition("stdin:")
            errors.append(f"{path}:{detail}" if separator else f"{path}: {diagnostic}")
            continue
        try:
            if moods is None:
                moods = resolve_mood_types(mood_types)
            entries = load_localization(source, mood_types=moods, allow_invalid_tw=read_baseline is not None)
            allowed_keys = english_ok.get(path, frozenset())
            for key in sorted(allowed_keys - entries.keys()):
                errors.append(f"{ENGLISH_OK_PATH}: {path} 找不到詞條 {key}")
            if path not in changed:
                continue
            for diagnostic in dynamic_diagnostics(entries):
                print(f"{path}: {status}{diagnostic}", file=sys.stderr)
            if read_baseline is None:
                continue
            before = read_baseline(path)
            old = load_localization(before, mood_types=moods) if before is not None else {}
            coverage_errors, diagnostics = translation_coverage(old, entries, english_ok=allowed_keys)
            errors.extend(f"{path}: {error}" for error in coverage_errors)
            for diagnostic in diagnostics:
                print(f"{path}: {diagnostic}", file=sys.stderr)
            if before is not None:
                deleted = compare_localizations(old, entries, old_source=before, new_source=source)
                for key in deleted:
                    print(f"{path}: 已刪除本地化 key：{key}")
        except LocalizationValidationError as error:
            errors.append(f"{path}: {error}")
    if errors:
        raise LocalizationSyntaxError("\n".join(errors))


def _is_mod_localization(path):
    return path.startswith(MOD_ROOT) and path.endswith(SUFFIX)


def _baseline_paths(names):
    paths = {}
    records = iter(names.split("\0")[:-1])
    for status in records:
        path = source = next(records)
        if status.startswith(("R", "C")):
            path = next(records)
        if _is_mod_localization(path):
            paths[path] = source if status[0] not in "AC" and source.endswith(SUFFIX) else None
    return paths


def _read_english_ok(read, tracked):
    if ENGLISH_OK_PATH not in tracked:
        return {}
    try:
        data = json.loads(read(ENGLISH_OK_PATH))
    except ValueError as error:
        raise LocalizationSyntaxError(f"{ENGLISH_OK_PATH}: JSON 無效：{error}") from error
    if not isinstance(data, dict) or type(data.get("schemaVersion")) is not int or data["schemaVersion"] != 1:
        raise LocalizationSyntaxError(f"{ENGLISH_OK_PATH}: schemaVersion 必須為 1")
    entries = data.get("entries")
    if not isinstance(entries, dict):
        raise LocalizationSyntaxError(f"{ENGLISH_OK_PATH}: entries 必須為路徑對應詞條清單的物件")
    for path, keys in entries.items():
        if path not in tracked or not _is_mod_localization(path):
            raise LocalizationSyntaxError(f"{ENGLISH_OK_PATH}: 找不到 localization 檔案 {path}")
        if not isinstance(keys, list) or any(not isinstance(key, str) or not key for key in keys):
            raise LocalizationSyntaxError(f"{ENGLISH_OK_PATH}: {path} 的詞條清單必須由非空字串組成")
    return {path: frozenset(keys) for path, keys in entries.items()}


def lint_changes(git, base, head=None, *, mood_types=None):
    """比對 PR 的 base...head，或比對 base 與待發布的 index。"""
    revisions = (f"{base}...{head}",) if head else ("--cached", base)
    # 先讓 Git 配對改名，以涵蓋從 MOD 目錄外移入的 localization。
    paths = _baseline_paths(git("diff", "--name-status", "-M", "--diff-filter=d", "-z", *revisions, "--"))
    snapshot = ("ls-tree", "-r", "--name-only", "-z", head) if head else ("ls-files", "--cached", "-z")
    tracked = set(git(*snapshot, "--", MOD_ROOT, ENGLISH_OK_PATH).split("\0"))

    def read(path):
        return git("cat-file", "blob", f"{head or ''}:{path}", raw=True)

    english_ok = _read_english_ok(read, tracked)
    if not paths and not english_ok:
        return
    # 與三點 diff 使用同一基準；index 模式沿用呼叫端傳入的 tree/commit。
    baseline = git("merge-base", base, head).strip() if head and paths else base

    def read_baseline(path):
        source = paths[path]
        if source is not None:
            return git("cat-file", "blob", f"{baseline}:{source}", raw=True)

    _lint_paths(paths, read=read, mood_types=mood_types, read_baseline=read_baseline, english_ok=english_ok)
