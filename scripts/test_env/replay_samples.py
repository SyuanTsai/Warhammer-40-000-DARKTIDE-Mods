"""Replay the SYP-743 localization-workset samples without publishing anything."""

import argparse
import hashlib
import json
import locale
import os
import re
import signal
import shutil
import stat
import subprocess
import sys
import tempfile
import time
from collections import Counter
from datetime import datetime
from pathlib import Path

from scripts.mod_update_orchestrate.base import digest
from scripts.mod_update_orchestrate.blocking import (
    classify_workset_result, headline, is_blocked_workset_result, is_ready_workset_result,
    summary_lines,
)
from scripts.mod_update_orchestrate.localization import Localization, read_json
from scripts.mod_update_orchestrate.tree import MODS, is_localization, locate_mod, read_tree
from scripts.mod_update_watch.registry import load_registry, parse_hash
from scripts.mod_update_watch.safe_extract import (
    ArchiveEntry, CorruptArchive, DEFAULT_LIMITS, UnsupportedArchive, UnsafeArchive,
    _path_parts, _reparse, _validate, extract,
)
from scripts.skill_pin import load_skill_pin


ROOT = Path(__file__).resolve().parents[2]
SAMPLE_SLUGS = ("loadout-monitor", "numeric-ui", "markers-improved-aio", "uptime")
AFFECTED_ACTIONS = {"AI_REQUIRED", "BLOCKED", "RESTORE_OLD_ZH_TW", "ACCEPT_REMOVAL"}
RUN_PREFIX = ".p3-localization-"
IS_WINDOWS = os.name == "nt"
CREATE_NEW_PROCESS_GROUP = getattr(subprocess, "CREATE_NEW_PROCESS_GROUP", 0x00000200)
SIGKILL = getattr(signal, "SIGKILL", 9)
TASKKILL_TIMEOUT_SECONDS = 10
OLD_BEHAVIOR_SOURCE = "GitHub Actions run 46635016378"
OLD_BEHAVIOR = {
    "loadout-monitor": {"status": "blocked", "reason": "unsupported-localization-layout",
                        "classification": "needs-human", "blocked_count": 3, "item_total": None},
    "numeric-ui": {"status": "blocked", "reason": "unsupported-localization-layout",
                   "classification": "needs-human", "blocked_count": 2, "item_total": None},
    "markers-improved-aio": {"status": "blocked", "reason": "unsupported-localization-layout",
                             "classification": "needs-human", "blocked_count": 27, "item_total": 716},
    "uptime": {"status": "blocked", "reason": "unsupported-localization-layout",
               "classification": "needs-human", "blocked_count": 30, "item_total": 74},
}


def _skill_pin_value(name):
    if name in globals():
        return globals()[name]
    return load_skill_pin()[{"SKILL_SHA": "sha", "SKILL_REPOSITORY": "repository"}[name]]


def __getattr__(name):
    if name in ("SKILL_SHA", "SKILL_REPOSITORY"):
        return _skill_pin_value(name)
    raise AttributeError(f"module {__name__!r} has no attribute {name!r}")


def _default_samples_root():
    local = os.environ.get("LOCALAPPDATA")
    return Path(local, "Temp", "syp743-samples") if local else Path(tempfile.gettempdir(), "syp743-samples")


def _cache_root():
    local = os.environ.get("LOCALAPPDATA")
    return Path(local, "Temp", "syp743-skill") if local else Path(tempfile.gettempdir(), "syp743-skill")


def parse_args(argv=None):
    parser = argparse.ArgumentParser(description="重跑 SYP-743 四筆 P3 本地化工作集樣本")
    parser.add_argument("--samples-root", type=Path, default=_default_samples_root())
    parser.add_argument("--only", action="append", choices=SAMPLE_SLUGS)
    skill = parser.add_mutually_exclusive_group()
    skill.add_argument("--skill-ref", help="Skill 的完整 40 碼 commit SHA")
    skill.add_argument("--skill-path", type=Path, help="既有本機 Skill checkout/worktree")
    parser.add_argument("--out", type=Path)
    parser.add_argument("--timeout-minutes", type=float, default=60)
    parser.add_argument("--compare", type=Path, help="另一份 results.json，加入 A/B 對照")
    parser.add_argument("--worker-request", type=Path, help=argparse.SUPPRESS)
    parser.add_argument("--worker-result", type=Path, help=argparse.SUPPRESS)
    args = parser.parse_args(argv)
    if args.timeout_minutes <= 0:
        parser.error("--timeout-minutes 必須大於 0")
    if bool(args.worker_request) != bool(args.worker_result):
        parser.error("worker request/result 必須成對")
    return args


def _git(*args, cwd=None):
    completed = subprocess.run(
        ["git", *map(str, args)], cwd=cwd, capture_output=True, text=True, encoding="utf-8",
        errors="replace", check=False,
    )
    if completed.returncode:
        raise RuntimeError((completed.stderr or completed.stdout or "git 執行失敗").strip())
    return completed.stdout.strip()


def _git_bytes(*args, cwd=None):
    completed = subprocess.run(
        ["git", *map(str, args)], cwd=cwd, capture_output=True, check=False,
    )
    if completed.returncode:
        message = (completed.stderr or completed.stdout or b"git failed").decode(
            "utf-8", errors="replace"
        )
        raise RuntimeError(message.strip())
    return completed.stdout


def _dirty_content_hash(path):
    """Hash tracked diffs plus the names and bytes of every untracked file."""
    hasher = hashlib.sha256()
    diff = _git_bytes("diff", "--binary", "HEAD", "--", cwd=path)
    hasher.update(b"tracked-diff\0")
    hasher.update(len(diff).to_bytes(8, "big"))
    hasher.update(diff)
    untracked = _git_bytes("ls-files", "--others", "--exclude-standard", "-z", cwd=path)
    for raw_name in sorted(name for name in untracked.split(b"\0") if name):
        file_path = path / os.fsdecode(raw_name)
        content_hash = digest(file_path) if file_path.is_file() else "non-file"
        hasher.update(b"untracked\0")
        hasher.update(len(raw_name).to_bytes(8, "big"))
        hasher.update(raw_name)
        hasher.update(b"\0")
        hasher.update(content_hash.encode("ascii"))
    return hasher.hexdigest()


def resolve_skill(skill_ref=None, skill_path=None):
    if skill_path is not None:
        path = skill_path.expanduser().resolve()
        if not path.is_dir():
            raise ValueError(f"Skill 路徑不存在：{path}")
        head = _git("rev-parse", "HEAD", cwd=path).lower()
        dirty = bool(_git("status", "--porcelain", cwd=path))
        content_hash = _dirty_content_hash(path) if dirty else None
        display = f"{head}+dirty({content_hash[:12]})" if dirty else head
        return path, {
            "kind": "path", "path": str(path), "head_sha": head, "dirty": dirty,
            "dirty_content_sha256": content_hash, "display": display,
        }

    reference = (skill_ref or _skill_pin_value("SKILL_SHA")).lower()
    if not re.fullmatch(r"[0-9a-f]{40}", reference):
        raise ValueError("--skill-ref 必須是完整 40 碼 commit SHA")
    cache = (_cache_root() / reference).resolve()
    if not cache.exists():
        cache.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix=f"{reference[:12]}-", dir=cache.parent) as temporary:
            checkout = Path(temporary, "checkout")
            repository = _skill_pin_value("SKILL_REPOSITORY")
            _git("clone", "--filter=blob:none", "--no-checkout", f"https://github.com/{repository}.git", checkout)
            _git("fetch", "--depth", "1", "origin", reference, cwd=checkout)
            _git("checkout", "--detach", reference, cwd=checkout)
            checkout.rename(cache)
    head = _git("rev-parse", "HEAD", cwd=cache).lower()
    if head != reference:
        raise ValueError(f"Skill 快取 HEAD 不符：預期 {reference}，實際 {head}")
    if _git("status", "--porcelain", cwd=cache):
        raise ValueError(f"Skill 快取含未提交異動：{cache}")
    return cache, {"kind": "ref", "ref": reference, "head_sha": head, "display": reference}


def _manifest_field(manifest, group, field):
    value = manifest.get(group)
    if isinstance(value, dict) and field in value:
        return value[field]
    return manifest.get(f"{group}.{field}")


def _archive_path(sample, manifest, group):
    folder = (sample / group).resolve()
    name = _manifest_field(manifest, group, "file")
    if not isinstance(name, str) or not name:
        raise ValueError(f"manifest 缺少 {group}.file")
    relative = Path(name)
    path = ((sample / relative) if relative.parent != Path(".") else (folder / relative)).resolve()
    if not path.is_relative_to(folder) or not path.is_file():
        raise ValueError(f"{group}.file 不存在或超出樣本目錄：{name}")
    return path


def _verify_archive(path, manifest, group):
    expected = _manifest_field(manifest, group, "sha256")
    if not isinstance(expected, str) or not re.fullmatch(r"[0-9a-fA-F]{64}", expected):
        raise ValueError(f"manifest 的 {group}.sha256 無效")
    actual = digest(path)
    if actual != expected.lower():
        raise ValueError(f"{group.upper()} SHA256 不符：預期 {expected.lower()}，實際 {actual}")
    return path


def _copy_verified_archive(sample, manifest, group, work):
    source = _archive_path(sample, manifest, group)
    copied = work / "archives" / group / source.name
    copied.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, copied)
    return _verify_archive(copied, manifest, group)


def _windows_tar():
    system_root = os.environ.get("SystemRoot") or os.environ.get("SYSTEMROOT")
    if not system_root:
        return None
    candidate = Path(system_root, "System32", "tar.exe").resolve()
    return candidate if candidate.is_file() else None


def _tar_run(tar, args, archive, destination=None):
    environment = {
        key: os.environ[key] for key in ("SystemRoot", "SYSTEMROOT", "WINDIR")
        if key in os.environ
    }
    scratch = destination.parent if destination is not None else archive.parent
    environment.update(dict.fromkeys(("TMP", "TEMP", "TMPDIR"), str(scratch)))
    try:
        completed = subprocess.run(
            [str(tar), *args], shell=False, cwd=archive.parent, env=environment,
            stdin=subprocess.DEVNULL, capture_output=True, timeout=120, check=False,
        )
    except (OSError, subprocess.SubprocessError):
        raise CorruptArchive("Windows tar 無法執行或已逾時") from None
    if completed.returncode:
        raise CorruptArchive("Windows tar 無法列出或解壓封存，檔案可能已損壞或加密")
    return completed.stdout


def _decode_tar_listing(stdout):
    if not isinstance(stdout, bytes):
        raise CorruptArchive("Windows tar 清單輸出型別無效")
    encoding = locale.getencoding() if hasattr(locale, "getencoding") else locale.getpreferredencoding(False)
    try:
        return stdout.decode(encoding, errors="strict")
    except UnicodeError:
        raise CorruptArchive("Windows tar 清單輸出編碼無效") from None


_TAR_VERBOSE_ENTRY = re.compile(
    rb"^([-dhlcbps?][rwxstST-]{9}[+@.]?)\s+\d+\s+\S+\s+\S+\s+(\d+)\s+"
)


def _tar_listing(stdout, verbose_stdout, root, archive_size, limits=DEFAULT_LIMITS):
    names = []
    for line in _decode_tar_listing(stdout).splitlines():
        if not line.strip():
            continue
        name = line
        _path_parts(name)
        names.append(name)
        if len(names) > limits.max_entries:
            raise UnsafeArchive("項目數超過上限")
    if not isinstance(verbose_stdout, bytes):
        raise UnsafeArchive("Windows tar 詳細清單輸出型別無效")
    verbose_lines = [line for line in verbose_stdout.splitlines() if line.strip()]
    if len(verbose_lines) != len(names):
        raise UnsafeArchive("Windows tar 清單項目數不一致")
    entries = []
    for name, line in zip(names, verbose_lines):
        match = _TAR_VERBOSE_ENTRY.match(line)
        if match is None:
            raise UnsafeArchive("Windows tar 詳細清單格式無法安全解析")
        kind = match.group(1)[:1]
        if kind not in (b"-", b"d"):
            raise UnsafeArchive("Windows tar 封存含連結或裝置檔")
        entries.append(ArchiveEntry(
            name, int(match.group(2)), max(1, archive_size), kind == b"d",
        ))
    info = _validate("rar", entries, limits, root)
    if info.total_size > limits.max_ratio * max(1, archive_size):
        raise UnsafeArchive("封存檔整體壓縮比超過上限")
    return info


def _scan_tar_output(root, listing, archive_size, limits=DEFAULT_LIMITS):
    metadata = root.lstat()
    if not stat.S_ISDIR(metadata.st_mode) or _reparse(root):
        raise UnsafeArchive("解壓目錄已被替換")

    expected_names = {entry.name.removesuffix("/") for entry in listing.entries}
    allowed_dirs = set(expected_names)
    for entry in listing.entries:
        parts = _path_parts(entry.name)
        allowed_dirs.update("/".join(parts[:depth]) for depth in range(1, len(parts)))

    found_names = set()
    actual_entries = []
    pending = [root]
    while pending:
        for path in pending.pop().iterdir():
            metadata = path.lstat()
            mode = metadata.st_mode
            if (stat.S_ISLNK(mode) or _reparse(path)
                    or not path.resolve().is_relative_to(root)):
                raise UnsafeArchive("解壓結果含連結或超出解壓目錄")
            name = path.relative_to(root).as_posix()
            if stat.S_ISDIR(mode):
                if name not in allowed_dirs:
                    raise UnsafeArchive("解壓結果含未宣告的資料夾")
                found_names.add(name)
                pending.append(path)
                actual_entries.append(ArchiveEntry(name + "/", 0, max(1, archive_size), True))
                continue
            if (not stat.S_ISREG(mode) or metadata.st_nlink > 1
                    or name not in expected_names):
                raise UnsafeArchive("解壓結果含未宣告的項目、連結或裝置檔")
            found_names.add(name)
            actual_entries.append(ArchiveEntry(
                name, metadata.st_size, max(1, archive_size), False,
            ))

    if not expected_names.issubset(found_names):
        raise CorruptArchive("解壓結果與 Windows tar 清單不符")
    info = _validate("rar", actual_entries, limits, root)
    if info.total_size > limits.max_ratio * max(1, archive_size):
        raise UnsafeArchive("封存檔整體壓縮比超過上限")
    return sorted(root.joinpath(*_path_parts(entry.name)) for entry in info.entries if not entry.is_dir)


def _extract_with_windows_tar(path, destination, *, limits=DEFAULT_LIMITS):
    path, destination = Path(path).resolve(), Path(destination)
    if path.stat().st_size > limits.max_archive_bytes:
        raise UnsafeArchive("壓縮檔大小超過上限")
    if _reparse(destination):
        raise UnsafeArchive("解壓目錄是連結")
    destination = destination.resolve()
    if destination.is_relative_to(ROOT.resolve()):
        raise UnsafeArchive("Windows tar 解壓目錄不得位於 repo 內")
    destination.mkdir(parents=True, exist_ok=True)
    if any(destination.iterdir()):
        raise UnsafeArchive("解壓目錄必須為空")
    tar = _windows_tar()
    if tar is None:
        raise UnsupportedArchive("缺 7-Zip，無法解壓 rar")
    archive_size = path.stat().st_size
    listing = _tar_run(tar, ["-tf", str(path)], path)
    verbose_listing = _tar_run(tar, ["-tvf", str(path)], path)
    info = _tar_listing(listing, verbose_listing, destination, archive_size, limits)
    complete = False
    try:
        _tar_run(tar, ["-xf", str(path), "-C", str(destination)], path, destination)
        files = _scan_tar_output(destination, info, archive_size, limits)
        complete = True
        return files
    finally:
        if not complete:
            if destination.is_symlink() or destination.is_file():
                destination.unlink()
            elif _reparse(destination):
                destination.rmdir()
            elif destination.is_dir():
                shutil.rmtree(destination)
            destination.mkdir()


def _extract_archive(path, destination):
    with path.open("rb") as stream:
        magic = stream.read(7)
    is_rar = magic.startswith(b"Rar!\x1a\x07")
    is_7z = magic.startswith(b"7z\xbc\xaf\x27\x1c")
    try:
        extract(path, destination)
        return "7z" if is_rar or is_7z else "zip"
    except UnsupportedArchive as error:
        if is_rar and "找不到 7-Zip" in str(error):
            if IS_WINDOWS and _windows_tar() is not None:
                _extract_with_windows_tar(path, destination)
                return "tar"
            raise UnsupportedArchive("缺 7-Zip，無法解壓 rar") from error
        raise


def _validate_run_directory(run, root):
    run, root = Path(run).resolve(), Path(root).resolve()
    if (run.parent != root or not run.name.startswith(RUN_PREFIX)
            or len(run.name) == len(RUN_PREFIX)):
        raise ValueError(f"run 目錄必須位於 repo root 且名稱以 {RUN_PREFIX} 開頭")
    return run


def _preserve_run_artifacts(run, output):
    """Copy replay evidence while excluding the third-party NEW Lua payload."""
    run, output = Path(run), Path(output)
    facts = {}
    workset = run / "review-artifacts" / "localization-workset.json"
    new_lua = run / "review-artifacts" / "new.lua"
    if workset.is_file():
        output.mkdir(parents=True, exist_ok=True)
        retained = output / "localization-workset.json"
        shutil.copy2(workset, retained)
        facts["workset"] = str(retained)
    if new_lua.is_file():
        facts["new_lua_sha256"] = digest(new_lua)
    return facts


def _cleanup_run_directory(run, result, *, artifact_output=None):
    if run is None:
        return
    run = Path(run)
    warnings = result.setdefault("warnings", [])
    if artifact_output is not None:
        try:
            facts = _preserve_run_artifacts(run, artifact_output)
            if facts:
                result.setdefault("artifacts", {}).update(facts)
        except OSError as error:
            warnings.append(f"保留 run 衍生產出失敗：{type(error).__name__}: {error}")
    try:
        if run.exists():
            shutil.rmtree(run)
    except OSError as error:
        warnings.append(f"清理 run 目錄失敗：{type(error).__name__}: {error}")
    if run.exists():
        warnings.append(f"本輪 run 目錄仍殘留：{run}")


def _workset_facts(response, document, block=None):
    units = document.get("units") if isinstance(document, dict) else None
    units = units if isinstance(units, list) else []
    if block is None and is_blocked_workset_result(response):
        block = classify_workset_result(response)
    coverages = []
    if isinstance(document, dict):
        for side in ("old", "new"):
            side_document = document.get(side)
            coverage = side_document.get("coverage") if isinstance(side_document, dict) else None
            coverages.append(coverage if isinstance(coverage, dict) else {})
    affected = []
    blocked_units = []
    for unit in units:
        if not isinstance(unit, dict):
            continue
        action = unit.get("action")
        if action in AFFECTED_ACTIONS:
            key = unit.get("key") or unit.get("unitId")
            if key is not None:
                label = str(key)
                if unit.get("blockedReason"):
                    label += f"（{unit['blockedReason']}）"
                affected.append(label)
        if action == "BLOCKED":
            blocked_units.append(unit)
    if block is not None:
        blocked_count = block.blocked_count
        if blocked_count is None:
            blocked_count = len(blocked_units)
            blockers = response.get("blockers")
            if not blocked_count and isinstance(blockers, list):
                blocked_count = len(blockers)
        total = block.unit_count if block.unit_count is not None else len(units)
        codes = [
            f"{reason.code}/{reason.detail_code}"
            if reason.detail_code else (reason.code or "未分類")
            for reason in block.reasons
        ]
    else:
        blocked_count = len(blocked_units)
        total = len(units)
        codes = []
    if not total:
        for coverage in reversed(coverages):
            for key in ("itemCount", "total", "totalItems", "entryCount"):
                value = coverage.get(key)
                if isinstance(value, int) and not isinstance(value, bool):
                    total = value
                    break
            if total:
                break
    pending_ai_count = sum(
        1 for unit in units
        if isinstance(unit, dict) and unit.get("action") == "AI_REQUIRED"
        and unit.get("reviewStatus") != "approved"
    )
    return total, blocked_count, pending_ai_count, codes, list(dict.fromkeys(affected))


def _blocking_details(block):
    return {
        "kind": block.kind,
        "outcome": block.outcome,
        "headline": headline(block),
        "raw_reason": block.raw_reason,
        "decision": block.decision,
        "required_decision": block.decision,
        "blocked_count": block.blocked_count,
        "unit_count": block.unit_count,
        "reason_summary": summary_lines(block)[1:],
        "reasons": [{
            "code": reason.code,
            "detail_code": reason.detail_code,
            "subject": reason.subject,
            "stage": reason.stage,
            "missing_evidence": reason.missing_evidence,
            "scope": reason.scope,
            "side": reason.side,
            "key": reason.key,
            "expression": reason.expression,
            "text": reason.text,
        } for reason in block.reasons],
    }


def determine_pr_path(response, pending_ai_count=0, error=None, preblocked_count=0):
    """Describe the next P3 path without claiming that this replay publishes a PR."""
    if error:
        return "error"
    if is_blocked_workset_result(response):
        return "needs-human" if classify_workset_result(response).kind == "human" else "technical-block"
    if is_ready_workset_result(response):
        if preblocked_count:
            return "needs-human"
        return "needs-translation" if pending_ai_count else "pr-ready"
    return "error"


def can_reach_pr(response, error=None, pending_ai_count=0, preblocked_count=0):
    """Return true only when no translation or other work remains before the PR-capable path."""
    return determine_pr_path(response, pending_ai_count, error, preblocked_count) == "pr-ready"


def _invoke_workset(loc, new_tree):
    locations = [path for path in new_tree if is_localization(path)]
    if len(locations) != 1:
        raise ValueError("unsupported-localization-layout：須有唯一靜態本地化檔")
    loc.relative = locations[0]
    staged = loc.stage / loc.relative
    staged.parent.mkdir(parents=True)
    loc.artifacts.mkdir(parents=True)
    staged.write_bytes(new_tree[loc.relative])
    (loc.artifacts / "new.lua").write_bytes(new_tree[loc.relative])
    response = loc.powershell(
        "New-LocalizationWorkset", "-RepositoryRoot", loc.root, "-BaseOid", loc.base_oid,
        "-ModRelativePath", loc.mod_path, "-StagingModPath", loc.stage,
        "-OutputPath", loc.workset, "-SourceId", loc.source_id, "-TranslationMode", "update",
    )
    document = read_json(loc.workset) if loc.workset.is_file() else {}
    return response, document


def _validate_workset(response, document):
    """Return the effective status after enforcing P3's workset admission contract."""
    response_status = response.get("status")
    document_status = document.get("status")
    outcome = response.get("outcome")
    contract_result = (
        response.get("blockingContract") == "localization-blockers-v1"
        and isinstance(outcome, str) and bool(outcome)
    )
    if not contract_result and response_status and document_status and response_status != document_status:
        raise ValueError(
            f"Skill response/document status 不一致：{response_status} / {document_status}"
        )
    if is_ready_workset_result(response):
        status = "ready"
        if not document:
            raise ValueError("ready 工作集缺少 localization-workset.json")
        if not isinstance(document.get("units"), list):
            raise ValueError("ready 工作集缺少 units 陣列")
        binding = document.get("translationBinding")
        if not isinstance(binding, dict) or not binding.get("rulesSha256") or not binding.get("glossarySha256"):
            raise ValueError("ready 工作集缺少規則與詞彙表 SHA")
        return status
    if is_blocked_workset_result(response):
        return "blocked"
    if contract_result:
        raise ValueError("contract-v1 工作集 outcome 既非 ready 亦非 blocked")
    raise ValueError("Skill 工作集結果既非 ready 亦非 blocked")


def replay_sample(sample, root, skill, skill_version, *, workspace=None, workset_runner=None,
                  run_directory=None, artifact_output=None):
    started = time.monotonic()
    sample, root, skill = Path(sample).resolve(), Path(root).resolve(), Path(skill).resolve()
    manifest = {}
    result = {
        "slug": sample.name, "mod": sample.name, "version": None, "skill_version": skill_version,
        "status": "error", "reason": None, "item_total": 0, "blocked_count": 0,
        "pending_ai_required_count": 0,
        "reason_counts": {}, "affected_keys": {"items": [], "total": 0},
        "pr_path": "error", "would_create_pr": False, "classification": "error",
        "classification_basis": "scripts/mod_update_orchestrate/blocking.py",
        "duration_seconds": 0, "error": None,
        "gaps": [],
        "old_behavior": {**OLD_BEHAVIOR.get(sample.name, {}), "source": OLD_BEHAVIOR_SOURCE},
    }
    run_owner = None
    run = None
    requested_artifact_output = artifact_output
    artifact_output = None
    try:
        manifest = json.loads((sample / "manifest.json").read_text(encoding="utf-8-sig"))
        result.update(slug=manifest.get("slug") or sample.name, mod=manifest.get("mod") or sample.name,
                      version=manifest.get("version"), gaps=manifest.get("gaps") or [])
        result["old_behavior"] = {
            **OLD_BEHAVIOR.get(result["slug"], {}), "source": OLD_BEHAVIOR_SOURCE,
        }
        work = Path(workspace).resolve() if workspace else Path(tempfile.mkdtemp(prefix="syp743-replay-"))
        if sample.is_relative_to(root) or work.is_relative_to(root):
            raise ValueError("樣本、解壓與工作目錄不得位於 repo 內")
        work.mkdir(parents=True, exist_ok=True)
        new_archive = _copy_verified_archive(sample, manifest, "new", work)
        old_archive = _copy_verified_archive(sample, manifest, "old", work)
        nexus_id = manifest.get("nexus_mod_id")
        mods, unmapped = load_registry(root)
        mod = next((item for item in mods if item.nexus_id == nexus_id), None)
        if mod is None or not mod.directory:
            details = "; ".join(item.reason for item in unmapped if item.nexus_id == nexus_id)
            raise ValueError(f"repo 找不到 Nexus {nexus_id} 的唯一 MOD 目錄{f'：{details}' if details else ''}")

        old_sha256 = _manifest_field(manifest, "old", "sha256").lower()
        hash_path = root / ".hash" / (mod.hash_file or "")
        baseline = parse_hash(hash_path.read_text(encoding="utf-8-sig")) if hash_path.is_file() else {}
        repo_baseline_sha256 = (baseline.get("sha256") or "").lower()
        new_root, old_root = work / "new", work / "old"
        new_extractor = _extract_archive(new_archive, new_root)
        old_extractor = _extract_archive(old_archive, old_root)
        new_mod = locate_mod(new_root, mod.directory)
        old_mod = locate_mod(old_root, mod.directory)
        new_tree = read_tree(new_mod, include_localization=True)
        old_tree = read_tree(old_mod, include_localization=True)
        repo_mod = root / MODS / mod.directory
        repo_tree = read_tree(repo_mod, include_localization=True)
        repo_localizations = [path for path in repo_tree if is_localization(path)]
        if len(repo_localizations) != 1:
            raise ValueError("repo OLD 譯文須有唯一靜態本地化檔")
        result["inputs"] = {
            "new_sha256": digest(new_archive), "old_sha256": digest(old_archive),
            "repo_baseline_sha256": repo_baseline_sha256,
            "old_matches_repo_baseline": old_sha256 == repo_baseline_sha256,
            "old_version": _manifest_field(manifest, "old", "version"),
            "old_archive_items": len(old_tree), "repo_localization": repo_localizations[0],
            "extraction_methods": {"new": new_extractor, "old": old_extractor},
        }
        result.update(
            old_matches_repo_baseline=old_sha256 == repo_baseline_sha256,
            repo_baseline_version=mod.baseline_version,
            repo_baseline_sha256=repo_baseline_sha256,
        )
        base_oid = _git("rev-parse", "HEAD", cwd=root)
        mod_path = (MODS / mod.directory).as_posix()
        if _git("status", "--porcelain", "--", mod_path, cwd=root):
            raise ValueError(f"repo OLD 譯文路徑含未提交異動：{mod_path}")
        if run_directory is None:
            run_owner = tempfile.TemporaryDirectory(prefix=RUN_PREFIX, dir=root)
            run_candidate = Path(run_owner.name).resolve()
        else:
            run_candidate = Path(run_directory).resolve()
        run = _validate_run_directory(run_candidate, root)
        if not run.is_dir():
            raise ValueError("run 目錄不存在")
        candidate_artifact_output = (
            Path(requested_artifact_output).resolve() if requested_artifact_output
            else (work / "output").resolve()
        )
        if candidate_artifact_output.is_relative_to(root):
            raise ValueError("衍生產出目錄不得位於 repo 內")
        artifact_output = candidate_artifact_output
        loc = Localization(root, run, work, skill, mod_path, base_oid, f"nexus-{nexus_id}", work / "cache")
        response, document = (workset_runner or _invoke_workset)(loc, new_tree)
        if not isinstance(response, dict) or not isinstance(document, dict):
            raise ValueError("Skill 工作集回傳不是 JSON object")
        status = _validate_workset(response, document)
        block = classify_workset_result(response) if is_blocked_workset_result(response) else None
        total, blocked_count, pending_ai_count, reasons, affected = _workset_facts(
            response, document, block
        )
        reason = response.get("reason") or document.get("reason")
        units = document.get("units") if isinstance(document.get("units"), list) else []
        preblocked_count = sum(
            1 for unit in units
            if isinstance(unit, dict) and unit.get("action") == "BLOCKED"
        )
        error = None if status in {"ready", "blocked"} else f"未知工作集狀態：{status}"
        result.update(
            status=status, reason=reason, item_total=total, blocked_count=blocked_count,
            pending_ai_required_count=pending_ai_count,
            reason_counts=dict(sorted(Counter(reasons).items())),
            affected_keys={"items": affected[:20], "total": len(affected)}, error=error,
        )
        if block is not None:
            result["blocking"] = _blocking_details(block)
            result["required_decisions"] = [block.decision] if block.decision else []
        pr_path = determine_pr_path(response, pending_ai_count, error, preblocked_count)
        result["pr_path"] = pr_path
        result["would_create_pr"] = True if pr_path == "pr-ready" else (None if pr_path == "needs-translation" else False)
        result["classification"] = pr_path
    except Exception as error:  # One bad official sample must not hide the other three results.
        result["error"] = f"{type(error).__name__}: {error}"
        result["classification"] = "error"
        result["pr_path"] = "error"
        result["would_create_pr"] = False
    finally:
        _cleanup_run_directory(run, result, artifact_output=artifact_output)
        if run_owner is not None:
            try:
                run_owner.cleanup()
            except OSError as error:
                result.setdefault("warnings", []).append(
                    f"TemporaryDirectory 清理失敗：{type(error).__name__}: {error}"
                )
            if Path(run_owner.name).exists():
                result.setdefault("warnings", []).append(
                    f"本輪 run 目錄仍殘留：{run_owner.name}"
                )
        result["duration_seconds"] = round(time.monotonic() - started, 3)
    return result


def _cell(value):
    return str(value if value not in (None, "") else "—").replace("|", "\\|").replace("\n", " ")


def _result_by_slug(report):
    return {item.get("slug"): item for item in report.get("results", []) if isinstance(item, dict)}


def _format_would_create_pr(item):
    if item is None:
        return "—"
    if item.get("would_create_pr") is None or item.get("pr_path") == "needs-translation":
        return "待翻譯"
    return str(bool(item.get("would_create_pr"))).lower()


def _format_comparison_result(item):
    if item is None:
        return "—"
    return f"{item.get('status')} / {item.get('blocked_count')} / {item.get('classification')}"


def render_markdown(report, *, compare=None):
    lines = [
        "# SYP-743 樣本重跑結果", "",
        "本工具只建立工作集，不執行翻譯、Apply、Receipt、Git 寫入或 GitHub 發布；PR 路徑會明確區分待翻譯與已可進入 PR 流程。",
        "分類依據為 `scripts/mod_update_orchestrate/blocking.py`；阻擋結果直接呈現其 headline、reason 結構與必要決策。",
        "", "| MOD／版本 | Skill 版本 | repo OLD 基準 | status | 項目／阻擋／待翻譯 | 原因代碼 | 受影響鍵與理由 | 缺證／範圍 | 解壓方式 | PR 路徑 | would create PR | 分類 | B headline | 決策事項 | B reasons | 耗時 | 錯誤 |",
        "|---|---|---|---:|---:|---|---|---|---|---|---:|---|---|---|---|---:|---|",
    ]
    for item in report.get("results", []):
        reasons = "、".join(f"{key} × {count}" for key, count in item.get("reason_counts", {}).items()) or "—"
        affected = item.get("affected_keys") or {}
        keys = "、".join(affected.get("items") or []) or "—"
        if affected.get("total"):
            keys += f"（共 {affected['total']}）"
        gaps = json.dumps(item.get("gaps"), ensure_ascii=False, separators=(",", ":")) if item.get("gaps") else "—"
        matches = item.get("old_matches_repo_baseline")
        baseline = f"{item.get('repo_baseline_version') or '—'} / {item.get('repo_baseline_sha256') or '—'}"
        if matches is not None:
            baseline += " / " + ("相符" if matches else "不相符")
        pr_display = "待翻譯" if item.get("pr_path") == "needs-translation" else item.get("pr_path")
        would_create_pr = _format_would_create_pr(item)
        blocking = item.get("blocking") or {}
        decisions = "、".join(item.get("required_decisions") or []) or "—"
        blocking_reasons = "<br>".join(blocking.get("reason_summary") or []) or "—"
        extraction = json.dumps(
            (item.get("inputs") or {}).get("extraction_methods"),
            ensure_ascii=False, separators=(",", ":"),
        ) if (item.get("inputs") or {}).get("extraction_methods") else "—"
        lines.append("| " + " | ".join(map(_cell, (
            f"{item.get('mod')} {item.get('version') or ''}".strip(), item.get("skill_version"),
            baseline, item.get("status"),
            f"{item.get('item_total', 0)} / {item.get('blocked_count', 0)} / {item.get('pending_ai_required_count', 0)}",
            reasons, keys, gaps, extraction, pr_display, would_create_pr, item.get("classification"),
            blocking.get("headline"), decisions, blocking_reasons,
            f"{item.get('duration_seconds', 0):.3f}s", item.get("error"),
        ))) + " |")

    lines.extend(["", f"## 已知舊行為基準（{OLD_BEHAVIOR_SOURCE}）", "",
                  "| MOD | status／原因／分類 | 阻擋／總數 |", "|---|---|---:|"])
    for item in report.get("results", []):
        old = item.get("old_behavior") or OLD_BEHAVIOR.get(item.get("slug"), {})
        lines.append(f"| {_cell(item.get('mod'))} | {_cell(f'{old.get('status')} / {old.get('reason')} / {old.get('classification')}')} | "
                     f"{_cell(f'{old.get('blocked_count')} / {old.get('item_total') or '—'}')} |")

    if compare is not None:
        before, after = _result_by_slug(compare), _result_by_slug(report)
        lines.extend(["", "## A/B 對照", "", "| MOD | A（status / 阻擋 / 分類） | B（status / 阻擋 / 分類） | PR A → B |",
                      "|---|---|---|---|"])
        for slug in sorted(set(before) | set(after)):
            a, b = before.get(slug), after.get(slug)
            lines.append(f"| {_cell((b or {}).get('mod') or (a or {}).get('mod') or slug)} | "
                         f"{_cell(_format_comparison_result(a))} | {_cell(_format_comparison_result(b))} | "
                         f"{_format_would_create_pr(a)} → {_format_would_create_pr(b)} |")
    return "\n".join(lines) + "\n"


def _worker(args):
    root = ROOT.resolve()
    worker_result = args.worker_result.expanduser().resolve()
    if worker_result.is_relative_to(root):
        raise ValueError("worker result 不得位於 repo 內")
    request = json.loads(args.worker_request.read_text(encoding="utf-8"))
    requested_root = Path(request.get("root", "")).expanduser().resolve()
    if requested_root != root:
        raise ValueError("worker request 的 repo root 與固定 ROOT 不符")
    sample = Path(request["sample"]).expanduser().resolve()
    workspace = Path(request["workspace"]).expanduser().resolve()
    artifact_output = Path(request["artifact_output"]).expanduser().resolve()
    if sample.is_relative_to(root) or workspace.is_relative_to(root):
        raise ValueError("worker 的 sample 與 workspace 不得位於 repo 內")
    if artifact_output.is_relative_to(root):
        raise ValueError("worker 的 artifact output 不得位於 repo 內")
    run = _validate_run_directory(request["run_directory"], root)
    if not run.is_dir():
        raise ValueError("worker 的 run 目錄不存在")
    result = replay_sample(
        sample, root, request["skill"], request["skill_version"], workspace=workspace,
        run_directory=run, artifact_output=artifact_output,
    )
    worker_result.write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return 0


def _terminate_worker_tree(proc):
    """Terminate a worker and all descendants, then reap the worker."""
    warning = None
    try:
        if IS_WINDOWS:
            taskkill = shutil.which("taskkill")
            if taskkill:
                try:
                    completed = subprocess.run(
                        [taskkill, "/T", "/F", "/PID", str(proc.pid)],
                        capture_output=True, text=True,
                        encoding=locale.getpreferredencoding(False), errors="replace",
                        check=False, timeout=TASKKILL_TIMEOUT_SECONDS,
                    )
                except (OSError, subprocess.TimeoutExpired) as error:
                    proc.kill()
                    warning = (
                        f"taskkill 終止 worker 程序樹失敗（{type(error).__name__}: {error}）；"
                        "已退回只終止 worker"
                    )
                else:
                    if completed.returncode:
                        if proc.poll() is None:
                            proc.kill()
                        detail = (completed.stderr or completed.stdout or "").strip()
                        detail_suffix = f": {detail}" if detail else ""
                        warning = (
                            f"taskkill 終止 worker 程序樹失敗（exit {completed.returncode}"
                            f"{detail_suffix}）；"
                            "worker 已結束或已退回只終止 worker，子孫程序可能仍在執行"
                        )
            else:
                proc.kill()
                warning = "找不到 taskkill；已退回只終止 worker，子孫程序可能仍在執行"
        else:
            try:
                os.killpg(proc.pid, SIGKILL)
            except ProcessLookupError:
                pass
            except OSError as error:
                proc.kill()
                warning = (
                    f"終止 worker 程序群組失敗（{type(error).__name__}: {error}）；"
                    "已退回只終止 worker"
                )
    finally:
        proc.wait()
    return warning


def _run_worker(command, *, cwd, timeout):
    popen_options = {"creationflags": CREATE_NEW_PROCESS_GROUP} if IS_WINDOWS else {
        "start_new_session": True,
    }
    with subprocess.Popen(command, cwd=cwd, **popen_options) as proc:
        try:
            returncode = proc.wait(timeout=timeout)
        except BaseException as error:
            termination_warning = _terminate_worker_tree(proc)
            if isinstance(error, subprocess.TimeoutExpired):
                error.termination_warning = termination_warning
            raise
        if returncode:
            raise subprocess.CalledProcessError(returncode, command)


def main(argv=None):
    args = parse_args(argv)
    if args.worker_request:
        return _worker(args)
    root = ROOT.resolve()
    samples = args.samples_root.expanduser().resolve()
    if samples.is_relative_to(root):
        raise ValueError("樣本根目錄不得位於 repo 內")
    comparison = None
    if args.compare:
        comparison = json.loads(args.compare.read_text(encoding="utf-8-sig"))
        if not isinstance(comparison, dict) or not isinstance(comparison.get("results"), list):
            raise ValueError("--compare 必須是含 results 陣列的 JSON object")
    skill, identity = resolve_skill(args.skill_ref, args.skill_path)
    timestamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    out = (args.out or (_default_samples_root().parent / "syp743-replay" /
                        f"{identity['head_sha']}-{timestamp}")).expanduser().resolve()
    if out.is_relative_to(root):
        raise ValueError("輸出與解壓工作目錄不得位於 repo 內")
    out.mkdir(parents=True, exist_ok=False)
    selected = list(dict.fromkeys(args.only)) if args.only else list(SAMPLE_SLUGS)
    results = []
    requests = out / "_requests"
    requests.mkdir()
    for slug in selected:
        request = requests / f"{slug}.json"
        response = requests / f"{slug}.result.json"
        artifact_output = out / slug
        run_owner = tempfile.TemporaryDirectory(prefix=RUN_PREFIX, dir=root)
        run = Path(run_owner.name).resolve()
        payload = {
            "sample": str(samples / slug), "root": str(root), "skill": str(skill),
            "skill_version": identity["display"], "workspace": str(out / "work" / slug),
            "run_directory": str(run), "artifact_output": str(artifact_output),
        }
        request.write_text(json.dumps(payload, ensure_ascii=False), encoding="utf-8")
        item = None
        try:
            _run_worker(
                [sys.executable, "-B", "-X", "utf8", "-m", "scripts.test_env.replay_samples",
                 "--worker-request", str(request), "--worker-result", str(response)],
                cwd=root, timeout=args.timeout_minutes * 60,
            )
            item = json.loads(response.read_text(encoding="utf-8"))
        except subprocess.TimeoutExpired as error:
            item = {
                "slug": slug, "mod": slug, "version": None, "skill_version": identity["display"],
                "status": "error", "reason": None, "item_total": 0, "blocked_count": 0, "reason_counts": {},
                "pending_ai_required_count": 0, "affected_keys": {"items": [], "total": 0},
                "pr_path": "error", "would_create_pr": False,
                "classification": "error",
                "classification_basis": "scripts/mod_update_orchestrate/blocking.py",
                "duration_seconds": args.timeout_minutes * 60,
                "gaps": [],
                "error": f"TimeoutError: 超過每 MOD {args.timeout_minutes:g} 分鐘限制",
                "old_behavior": {**OLD_BEHAVIOR.get(slug, {}), "source": OLD_BEHAVIOR_SOURCE},
            }
            if getattr(error, "termination_warning", None):
                item["warnings"] = [error.termination_warning]
        except (OSError, subprocess.CalledProcessError, ValueError) as error:
            item = {
                "slug": slug, "mod": slug, "version": None, "skill_version": identity["display"],
                "status": "error", "reason": None, "item_total": 0, "blocked_count": 0, "reason_counts": {},
                "pending_ai_required_count": 0, "affected_keys": {"items": [], "total": 0},
                "pr_path": "error", "would_create_pr": False,
                "classification": "error",
                "classification_basis": "scripts/mod_update_orchestrate/blocking.py",
                "duration_seconds": 0,
                "gaps": [],
                "error": f"{type(error).__name__}: {error}",
                "old_behavior": {**OLD_BEHAVIOR.get(slug, {}), "source": OLD_BEHAVIOR_SOURCE},
            }
        finally:
            if item is None:
                item = {
                    "slug": slug, "mod": slug, "status": "error", "classification": "error",
                    "classification_basis": "scripts/mod_update_orchestrate/blocking.py",
                    "error": "RuntimeError: worker 未產生結果",
                }
            _cleanup_run_directory(run, item, artifact_output=artifact_output)
            try:
                run_owner.cleanup()
            except OSError as error:
                item.setdefault("warnings", []).append(
                    f"TemporaryDirectory 清理失敗：{type(error).__name__}: {error}"
                )
            if run.exists():
                item.setdefault("warnings", []).append(f"本輪 run 目錄仍殘留：{run}")
            results.append(item)
    report = {"schema_version": 1, "generated_at": datetime.now().astimezone().isoformat(),
              "samples_root": str(samples), "skill": identity, "results": results}
    if comparison is not None:
        report["comparison_source"] = str(args.compare.resolve())
    (out / "results.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    (out / "results.md").write_text(render_markdown(report, compare=comparison), encoding="utf-8")
    print(out)
    return 0 if all(item["classification"] != "error" for item in results) else 1


if __name__ == "__main__":
    raise SystemExit(main())
