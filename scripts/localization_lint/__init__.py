"""檢查 localization 的 LuaJIT 語法、受控載入、繁中存續與新詞條覆蓋。

PR 與索引比對要求新增詞條及英文有變動的詞條提供非空繁中。英文字串含
ASCII 字母且與繁中逐字相同時視為缺譯。純數字、符號及不含 ASCII 字母的
格式佔位符（例如 {0}）可共用原文。具名繁中可搭配 [1] 英文，純位置式資料
缺乏固定的語系順序，沿用既有的存續檢查。動態 proxy 會在 stderr 標示
NOT VERIFIED，該標記本身不會使檢查失敗。
"""

import subprocess
import sys
from pathlib import Path

from scripts.test_env import resolve_luajit
from .runtime import (LocalizationValidationError, compare_localizations, dynamic_diagnostics,
                      load_localization, resolve_mood_types, translation_coverage)

SUFFIX = "_localization.lua"
MOD_PATHSPEC = f":(top,glob)Warhammer 40,000 DARKTIDE/mods/**/*{SUFFIX}"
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


def _lint_paths(paths, *, read, mood_types, read_baseline=None):
    errors = []
    luajit = None
    moods = None
    status = "NOT VERIFIED：" if read_baseline is not None else ""
    for path in paths:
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
            for diagnostic in dynamic_diagnostics(entries):
                print(f"{path}: {status}{diagnostic}", file=sys.stderr)
            if read_baseline is None:
                continue
            before = read_baseline(path)
            old = load_localization(before, mood_types=moods) if before is not None else {}
            coverage_errors, unverified = translation_coverage(old, entries)
            errors.extend(f"{path}: {error}" for error in coverage_errors)
            for diagnostic in unverified:
                print(f"{path}: {status}{diagnostic}", file=sys.stderr)
            if before is not None:
                deleted = compare_localizations(old, entries, old_source=before, new_source=source)
                for key in deleted:
                    print(f"{path}: 已刪除本地化 key：{key}")
        except LocalizationValidationError as error:
            errors.append(f"{path}: {error}")
    if errors:
        raise LocalizationSyntaxError("\n".join(errors))


def lint_changes(git, base, head=None, *, mood_types=None):
    """比對 PR 的 base...head，或比對 base 與待發布的 index。"""
    revisions = (f"{base}...{head}",) if head else ("--cached", base)
    names = git("diff", "--name-only", "--no-renames", "--diff-filter=d", "-z",
                *revisions, "--", MOD_PATHSPEC)
    paths = list(filter(None, names.split("\0")))
    if not paths:
        return
    # 與三點 diff 使用同一基準；index 模式沿用呼叫端傳入的 tree/commit。
    baseline = git("merge-base", base, head).strip() if head else base
    existing = set(filter(None, git("ls-tree", "-r", "--name-only", "-z", baseline,
                                   "--", "Warhammer 40,000 DARKTIDE/mods/").split("\0")))

    def read(path):
        return git("cat-file", "blob", f"{head or ''}:{path}", raw=True)

    def read_baseline(path):
        if path in existing:
            return git("cat-file", "blob", f"{baseline}:{path}", raw=True)

    _lint_paths(paths, read=read, mood_types=mood_types, read_baseline=read_baseline)
