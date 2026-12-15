"""檢查 localization 的 LuaJIT 語法、受控載入、繁中存續與新詞條覆蓋。

PR 與索引比對要求新增詞條及英文有變動的詞條提供可見的繁中。
詞條格式、英文原文例外清單和已知限制請見同目錄的 README.md。
"""

import json
from collections import Counter
import subprocess
import sys
from functools import cache
from pathlib import Path, PurePosixPath

from scripts.test_env import resolve_luajit
from .report import Unverified, identity, lint_reporting
from .runtime import (EN, TW, LocalizationValidationError, compare_survival, dynamic_diagnostics,
                      load_localization, resolve_mood_types, returned_entries, translation_coverage)

SUFFIX = "_localization.lua"
MOD_ROOT = "Warhammer 40,000 DARKTIDE/mods/"
ENGLISH_OK_PATH = "scripts/localization_lint/english_ok.json"
MOD_ROOT_BYTES = MOD_ROOT.encode("ascii")
SUFFIX_BYTES = SUFFIX.encode("ascii")
ENGLISH_OK_BYTES = ENGLISH_OK_PATH.encode("ascii")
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


def lint_paths(paths, *, read=lambda path: Path(path).read_bytes(), mood_types=None, report=None):
    with lint_reporting(report) as report:
        _lint_paths(paths, read=read, mood_types=mood_types, report=report)


def _lint_paths(paths, *, read, mood_types, report, read_baseline=None, english_ok=None, unchanged_renames=(),
                localized_source_keys_by_path=None, missing_translation_requests=None,
                defer_missing_translation_errors=False):
    errors = []
    luajit = None
    moods = None
    english_ok = english_ok or {}
    localized_source_keys_by_path = localized_source_keys_by_path or {}
    paths = tuple(dict.fromkeys(paths))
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
        try:
            source = read(path)
        except (OSError, subprocess.CalledProcessError) as error:
            errors.append(f"{path}: {error}")
            continue
        try:
            result = subprocess.run([luajit, "-E", "-e", COMPILE_LUA], input=source,
                                    capture_output=True, timeout=10)
        except (OSError, subprocess.TimeoutExpired) as error:
            errors.append(f"{path}: 無法執行 LuaJIT：{error}")
            break
        if result.returncode:
            diagnostic = result.stderr.decode("utf-8", errors="replace").strip()
            _, separator, detail = diagnostic.partition("stdin:")
            errors.append(f"{path}:{detail}" if separator else f"{path}: {diagnostic}")
            continue
        check_dynamic = path in changed and path not in unchanged_renames
        first_record = len(report.unverified)
        localized_source_keys = localized_source_keys_by_path.get(path, ())
        try:
            if moods is None:
                moods = resolve_mood_types(mood_types)
            entries = load_localization(source, mood_types=moods, allow_invalid_tw=read_baseline is not None,
                                        localized_source_keys=localized_source_keys)
            if check_dynamic:
                for item in dynamic_diagnostics(entries, localized_source_keys=localized_source_keys):
                    report.record_unverified(path, item)
            returned = returned_entries(entries)
            allowed_keys = english_ok.get(path, frozenset())
            for key in sorted(allowed_keys - returned.keys()):
                errors.append(f"{ENGLISH_OK_PATH}: {path} 找不到詞條 {key}")
            compare = read_baseline is not None and path in changed
            before, old = None, {}
            if compare:
                try:
                    before = read_baseline(path)
                    if before is None and check_dynamic:
                        report.record_baseline(path, [])  # 新檔：base 沒有任何項目，全部算新增。
                    if before is not None:
                        # 基準的畸形 zh-tw 不擋修復它的候選；候選仍畸形時由 translation_coverage
                        # 的型別檢查擋下（SYP-739 lint-invalid-baseline-blocks-repair）。
                        old = load_localization(before, mood_types=moods, allow_invalid_tw=True)
                        if check_dynamic:
                            unchanged_localized_source_keys = {
                                key for key in localized_source_keys
                                if key in old and key in entries
                                and EN in old[key] and EN in entries[key]
                                and old[key][EN] == entries[key][EN]
                            }
                            for item in dynamic_diagnostics(
                                    old, localized_source_keys=unchanged_localized_source_keys):
                                report.record_unverified(path, item, revision="OLD")
                        if check_dynamic and report.strict_new_only:
                            report.record_baseline(path, _baseline_items(
                                old, english_ok=allowed_keys, localized_source_keys=localized_source_keys))
                except (LocalizationValidationError, OSError, subprocess.CalledProcessError) as error:
                    errors.append(f"{path}: {error}")
                    if check_dynamic:
                        report.record_baseline(path, None)  # base 算不出來：fail closed。
                    if check_dynamic and isinstance(error, LocalizationValidationError):
                        for item in error.unverified:
                            report.record_unverified(path, item, revision="OLD")
                    old = None
            if not compare:
                if path in changed:
                    report.verified += sum(fields.get(TW, (None,))[0] == "string" for fields in entries.values())
                continue
            if old is None:
                continue
            verified = set()
            survival_errors, deleted = [], []
            if before is not None:
                survival_errors, deleted = compare_survival(old, entries, old_source=before, new_source=source,
                                                            verified=verified)
            missing_translation_keys = []
            coverage_errors, diagnostics = translation_coverage(
                old, returned, english_ok=allowed_keys, verified=verified,
                localized_source_keys=localized_source_keys_by_path.get(path, ()),
                missing_translation_keys=missing_translation_keys,
                defer_missing_translation_errors=defer_missing_translation_errors)
            report.verified += len(verified)
            errors.extend(f"{path}: {error}" for error in coverage_errors)
            for key in missing_translation_keys:
                if missing_translation_requests is None:
                    continue
                relative = path[len(MOD_ROOT):] if path.startswith(MOD_ROOT) else ""
                mod_name, separator, _ = relative.partition("/")
                if not separator or not mod_name:
                    errors.append(f"{path}: unable to bind missing translation request to a MOD path")
                    continue
                missing_translation_requests.append({
                    "path": path,
                    "modRelativePath": MOD_ROOT + mod_name,
                    "key": key,
                })
            for diagnostic in diagnostics:
                if isinstance(diagnostic, Unverified):
                    if check_dynamic:
                        report.record_unverified(path, diagnostic)
                else:
                    print(f"{path}: {diagnostic}", file=sys.stderr)
            if check_dynamic and report.strict_new_only:
                _record_touched(report, path, old, entries, report.unverified[first_record:])
            if survival_errors:
                first, *remaining = survival_errors
                errors.extend([f"{path}: OLD 繁中存續檢查失敗：\n{first}", *remaining])
            else:
                for key in deleted:
                    print(f"{path}: 已刪除本地化 key：{key}")
        except LocalizationValidationError as error:
            errors.append(f"{path}: {error}")
            if check_dynamic:
                for item in error.unverified:
                    report.record_unverified(path, item)
    report.failed += len(errors)
    errors.extend(report.strict_errors())
    if errors:
        raise LocalizationSyntaxError("\n".join(errors))


def _baseline_items(old, *, english_ok, localized_source_keys):
    """base 自身會產生的 NOT VERIFIED 項目：把 base 當成候選與自己比對（SYP-736 增量 strict）。"""
    items = list(dynamic_diagnostics(old, localized_source_keys=localized_source_keys))
    _, diagnostics = translation_coverage(
        old, returned_entries(old), english_ok=english_ok, verified=set(),
        localized_source_keys=localized_source_keys, missing_translation_keys=[],
        defer_missing_translation_errors=True)
    items.extend(item for item in diagnostics if isinstance(item, Unverified))
    return items


def _record_touched(report, path, old, entries, records):
    """既有項目所屬的 key 在本 PR 有改動時，列入「需人工核對」；不判失敗。"""
    baseline = report.baselines.get(path)
    if not baseline:
        return
    remaining = Counter(baseline)
    for location, item in records:
        if location != path or not item.strict_failure:
            continue
        key = identity(path, item)
        if remaining[key] <= 0:
            continue
        remaining[key] -= 1
        name = item.subject.split(" 舊版欄位 ")[0].split(" 欄位 ")[0]
        if (name in old or name in entries) and old.get(name) != entries.get(name):
            report.record_touched(path, item)


def _is_mod_localization(path):
    return path.startswith(MOD_ROOT) and path.endswith(SUFFIX)


def _git_path_records(git, *args):
    try:
        records = git(*args, raw=True)
    except TypeError as error:
        if not str(error).endswith("unexpected keyword argument 'raw'"):
            raise
        # 既有的文字清單介面仍可供呼叫端使用。
        records = git(*args)
    return records.encode("utf-8", errors="surrogateescape") if isinstance(records, str) else records


def _changed_localizations(names):
    paths = {}
    added, deleted = [], []
    full_similarity_renames = set()
    records = iter(names.split(b"\0")[:-1])
    for status in records:
        path = source = next(records)
        if status.startswith((b"R", b"C")):
            path = next(records)
        if status == b"D":
            if path.endswith(SUFFIX_BYTES):
                deleted.append(path.decode("utf-8", errors="surrogateescape"))
            continue
        if path.startswith(MOD_ROOT_BYTES) and path.endswith(SUFFIX_BYTES):
            name = path.decode("utf-8", errors="surrogateescape")
            if status == b"A":
                added.append(name)
            if status == b"R100" and source.startswith(MOD_ROOT_BYTES) and source.endswith(SUFFIX_BYTES):
                full_similarity_renames.add(name)
            paths[name] = (
                source.decode("utf-8", errors="surrogateescape")
                if not status.startswith((b"A", b"C")) and source.endswith(SUFFIX_BYTES)
                else None
            )
    return paths, added, deleted, full_similarity_renames


def _pair_renames(added, deleted, *, read, read_old, mood_types):
    if not added or not deleted:
        return {}

    @cache
    def keys(reader, path):
        try:
            entries = load_localization(reader(path), mood_types=mood_types, allow_invalid_tw=True)
        except LocalizationValidationError:
            # 載入失敗時沒有 key 可用於配對，候選檔仍會走一般 lint。
            return set()
        return returned_entries(entries).keys() - {"return"}

    sources = {path: PurePosixPath(path) for path in deleted}
    matches = {}
    destinations = {}
    for path in added:
        target = PurePosixPath(path)
        for source, original in sources.items():
            # 前三段為 Warhammer 40,000 DARKTIDE / mods / <ModName>。
            if target.parent != original.parent and target.parent.parts[:3] != original.parent.parts[:3]:
                continue
            old_keys, new_keys = keys(read_old, source), keys(read, path)
            shared = len(old_keys & new_keys)
            if shared and shared * 2 >= max(len(old_keys), len(new_keys)):
                matches.setdefault(path, []).append(source)
                destinations.setdefault(source, []).append(path)

    ambiguous = sorted(
        (source, path)
        for path, originals in matches.items()
        for source in originals
        if len(originals) > 1 or len(destinations[source]) > 1
    )
    if ambiguous:
        pairs = "\n".join(f"{source} → {path}" for source, path in ambiguous)
        raise LocalizationSyntaxError(f"localization 改名配對不明確：\n{pairs}")
    return {path: originals[0] for path, originals in matches.items()}


def _unique_json_members(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"重複的物件成員 {key}")
        result[key] = value
    return result


def _read_english_ok(read, tracked):
    if ENGLISH_OK_PATH not in tracked:
        return {}
    try:
        data = json.loads(read(ENGLISH_OK_PATH), object_pairs_hook=_unique_json_members)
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


def lint_changes(git, base, head=None, *, mood_types=None, report=None, localized_source_keys_by_path=None,
                 missing_translation_requests=None, defer_missing_translation_errors=False):
    """比對 PR 的 base...head，或比對 base 與待發布的 index。"""
    if defer_missing_translation_errors and missing_translation_requests is None:
        raise ValueError("defer_missing_translation_errors requires missing_translation_requests")
    with lint_reporting(report) as report:
        _lint_changes(git, base, head, mood_types=mood_types, report=report,
                      localized_source_keys_by_path=localized_source_keys_by_path,
                      missing_translation_requests=missing_translation_requests,
                      defer_missing_translation_errors=defer_missing_translation_errors)


def _lint_changes(git, base, head, *, mood_types, report, localized_source_keys_by_path=None,
                  missing_translation_requests=None, defer_missing_translation_errors=False):
    revisions = (f"{base}...{head}",) if head else ("--cached", base)
    # 先讓 Git 配對改名，以涵蓋從 MOD 目錄外移入的 localization。
    changes = _git_path_records(git, "diff", "--no-relative", "--name-status", "-M20%", "-z", *revisions,
                                "--", f":(top,glob)**/*{SUFFIX}", f":(top,literal){ENGLISH_OK_PATH}")
    paths, added, deleted, full_similarity_renames = _changed_localizations(changes)
    snapshot = ("ls-tree", "-r", "--full-tree", "--name-only", "-z", head) if head else (
        "ls-files", "--cached", "--full-name", "-z"
    )
    tracked = {
        path.decode("utf-8", errors="surrogateescape")
        for path in _git_path_records(git, *snapshot, "--", f":(top){MOD_ROOT}",
                                     f":(top){ENGLISH_OK_PATH}").split(b"\0")
        if path == ENGLISH_OK_BYTES or (path.startswith(MOD_ROOT_BYTES) and path.endswith(SUFFIX_BYTES))
    }

    def read_blob(revision, path):
        # cat-file 的 REV:path 與 :path 預設從根目錄查找，並將 path 視為字面值。
        return git("cat-file", "blob", f"{revision}:{path}", raw=True)

    def read(path):
        return read_blob(head or "", path)

    english_ok = _read_english_ok(read, tracked)
    if not paths and not english_ok:
        return
    # 與三點 diff 使用同一基準；index 模式沿用呼叫端傳入的 tree/commit。
    baseline = git("merge-base", base, head).strip() if head and paths else base

    def read_old(path):
        return read_blob(baseline, path)

    paths.update(_pair_renames(added, deleted, read=read, read_old=read_old, mood_types=mood_types))

    def read_baseline(path):
        source = paths[path]
        if source is not None:
            return read_old(source)

    # Git 也可能把行序變動標成 R100，純改名須比對 blob 內容。
    unchanged_renames = {path for path in full_similarity_renames if read(path) == read_baseline(path)}
    _lint_paths(paths, read=read, mood_types=mood_types, read_baseline=read_baseline, english_ok=english_ok,
                report=report, unchanged_renames=unchanged_renames,
                localized_source_keys_by_path=localized_source_keys_by_path,
                missing_translation_requests=missing_translation_requests,
                defer_missing_translation_errors=defer_missing_translation_errors)
