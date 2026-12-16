"""下載、重建並驗證單一 MOD 的更新候選。"""

import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
from dataclasses import replace
from datetime import datetime
from html import unescape
from pathlib import Path

from scripts.localization_lint import LocalizationSyntaxError, lint_changes
from scripts.localization_lint.runtime import LocalizationValidationError, _protected, load_localization
from scripts.mod_update_watch.drive import DriveError, validate_id
from scripts.mod_update_watch.registry import (
    README_MOD, TAIPEI, TrackedMod, _load_overrides, _normalized_name, _read_hash, load_registry,
)
from scripts.mod_update_watch.safe_extract import ArchiveError, DEFAULT_LIMITS, WINDOWS_DEVICE, extract

from .base import digest, find_base, folder_id
from .blocking import headline, issue_markdown, summary_lines, workflow_command_text
from .discover import block_fingerprint, blocked_unchanged, already_recorded, latest_receipt, matches_issue, receipt_key, recorded_version, unresolved_external_label
from .eol import FORMAT_ONLY, MIXED_EOL, default_format, matches_except_uniform_eol, normalize, repo_bytes
from .gameplay_context import gameplay_translation_args
from .gate import validate_git, validate_paths, validate_upstream
from .localization import (
    Localization, LocalizationBlocked, LocalizationError, enemy_registry_path, log_stage, read_json,
    zh_tw_masked_paths,
)
from .loc_layout import FALLBACK_NOTE, preserve_layout
from .merge import change_summary, mask_zh_tw_lines, merge_tree, private_changes
from .pr import (
    branch_for, current_pr, publish, require_reviewed_input, resolve_update, stage_raw, sync_term_review, upstream_commit,
)
from .records import (PENDING, insert_readme, mark_private_readme, readme_blob, readme_sections, removed_entry,
                      removed_readme_entry, update_hash, update_readme, updates, validate_staged_readme,
                      validate_staged_removed_readme)
from .report import (
    blocked_units, cell, plain, pr_body, prepare_term_reviews, skipped_git_note, sync_term_review_translations,
    term_review_log, term_review_title, unquoted_note,
)
from .reviewed import (
    TERMINOLOGY_CORRECTION, PendingSkillEvidence, apply_review, pending_skill_evidence, review_run, review_template,
    verify_resume,
)
from .section import DEFAULT_SECTION, choose_section, describe
from .tree import MODS, TreeError, is_localization, locate_mod, read_repo_tree, read_tree
from .zh_tw_backfill import verify_backfilled
from . import rename


class NeedsHuman(ValueError):
    def __init__(self, reason, message, *, fingerprint=False):
        self.reason = reason
        self.fingerprint = fingerprint
        super().__init__(message)


def registry_mod(root, nexus_id):
    mods, unmapped = load_registry(root)
    mod = next((item for item in mods if item.nexus_id == nexus_id), None)
    overrides, _ = _load_overrides(root, [])
    choices = [item for item in unmapped if item.nexus_id == nexus_id
               or item.nexus_id is None and item.name in ("overrides.json", "README.md", "mods")]
    if choices:
        raise NeedsHuman("registry", "登錄無法唯一對應：" + "、".join(item.reason for item in choices))
    if mod:
        override = overrides.get(str(nexus_id))
        shared = any(item.nexus_id != nexus_id and item.directory
                     and item.directory.casefold() == (mod.directory or "").casefold() for item in mods)
        if not mod.directory or shared or override and override != mod.directory:
            raise NeedsHuman("registry", "MOD 目錄或 overrides 登錄衝突")
    return mod


def new_mod(root, issue, receipt, directory, tree):
    if (not re.fullmatch(r"[\w.-](?:[\w. -]*[\w-])?", directory) or directory.startswith(".")
            or WINDOWS_DEVICE.fullmatch(directory.partition(".")[0].rstrip())):
        raise TreeError("BLOCKED：新增 MOD 目錄名稱含不安全字元")
    for parent, name in ((root / MODS, directory), (root / ".hash", directory + ".hash")):
        if parent.exists() and any(entry.name.casefold() == name.casefold() for entry in parent.iterdir()):
            raise TreeError("BLOCKED：新增 MOD 目錄或 .hash 與 repo 既有名稱衝突")
    if any((match := README_MOD.match(line)) and int(match[2]) == receipt.nexus_id
           for line in (root / "README.md").read_text(encoding="utf-8-sig").splitlines()):
        raise TreeError("BLOCKED：README 已有相同 Nexus ID")
    if sum(is_localization(path) for path in tree) != 1:
        raise TreeError("unsupported-localization-layout：須有唯一靜態本地化檔")
    name = re.search(r"^- MOD：([^\r\n]+)", issue.get("body") or "", re.MULTILINE)
    name = receipt.mod_name or (unescape(name[1]) if name else f"Nexus MOD {receipt.nexus_id}（待補）")
    return TrackedMod(receipt.nexus_id, plain(name), directory, "hash", None, None, None, None, None)


def removed_block(condition, detail):
    return TreeError(f"BLOCKED：README 已有相同 Nexus ID（{condition}：{detail}）")


def removed_baseline(git, base_oid, directory):
    """Resolve exactly one deletion reachable from this frozen base."""
    try:
        if git("rev-parse", "--is-shallow-repository") == "true":
            git("fetch", "--no-tags", "--unshallow", "origin", "refs/heads/main")
            if git("rev-parse", "--is-shallow-repository") != "false":
                raise ValueError("repository is still shallow")
    except (ValueError, subprocess.SubprocessError) as error:
        raise removed_block("C3", "刪除歷史不可得") from error
    path = (MODS / directory).as_posix()
    if git("--literal-pathspecs", "ls-tree", "-z", base_oid, "--", path):
        raise removed_block("C3", "base 仍有同名目錄")
    commits = git("--literal-pathspecs", "log", base_oid, "--format=%H", "--diff-filter=D", "--",
                  f"{path}/{directory}.mod").splitlines()
    if len(commits) != 1:
        raise removed_block("C3", f"刪除 commit 須為一筆，實際 {len(commits)} 筆")
    deletion = commits[0]
    try:
        baseline = git("rev-parse", "--verify", deletion + "^")
        tree = read_repo_tree(git, baseline, path)
        locations = [name for name in tree if is_localization(name)]
        if f"{directory}.mod" not in tree or len(locations) != 1:
            raise ValueError("缺少 .mod 或唯一靜態本地化檔")
        entries = load_localization(tree[locations[0]])
        if getattr(entries, "unverified_sites", ()) or getattr(entries, "unverified_keys", ()):
            raise ValueError("OLD 本地化無法靜態驗證")
    except (ValueError, subprocess.SubprocessError) as error:
        raise removed_block("C4", str(error)) from error
    return directory, deletion, baseline, tree


def removed_mod(root, git, base_oid, nexus_id, directory):
    text = (root / "README.md").read_text(encoding="utf-8-sig")
    name = removed_entry(text, nexus_id)
    if (not re.fullmatch(r"[\w.-](?:[\w. -]*[\w-])?", directory) or directory.startswith(".")
            or WINDOWS_DEVICE.fullmatch(directory.partition(".")[0].rstrip())):
        raise removed_block("C2", "目錄名稱含不安全字元")
    # Resolve ownership before registry mapping, which intentionally excludes removed README entries.
    folded = directory.casefold()
    normalized = _normalized_name(directory)

    def same_name(value):
        return value.casefold() == folded or bool(normalized and _normalized_name(value) == normalized)

    for line in text.splitlines():
        if (entry := README_MOD.match(line)) and int(entry[2]) != nexus_id and same_name(entry[1]):
            raise removed_block("C5", "其他 README 條目指到同名目錄")
    errors = []
    overrides, _ = _load_overrides(root, errors)
    if errors or any(value.casefold() == folded for value in overrides.values()):
        raise removed_block("C5", "overrides 佔用目錄或格式無效")
    for path in (root / ".hash").glob("*"):
        if not path.is_file():
            continue
        fields = _read_hash(path)
        filename = fields.get("filename")
        names = (fields.get("mod"), path.stem, re.split(r"[\s-]", filename, maxsplit=1)[0] if filename else None)
        if (path.name.casefold() == (directory + ".hash").casefold()
                or fields.get("repo_directory", "").casefold() == folded
                or any(same_name(value) for value in names if value)):
            raise removed_block("C5", ".hash 已佔用目錄")
    result = removed_baseline(git, base_oid, directory)
    # Windows name collisions must also be rejected when Git has a different casing.
    parent = root / MODS
    if parent.exists() and any(item.name.casefold() == directory.casefold() for item in parent.iterdir()):
        raise removed_block("C3", "base 仍有同名目錄")
    return TrackedMod(nexus_id, name, directory, "readme", None, None, None, None, None), result


def protect_removed_old(ours, merged):
    try:
        for path, source in ours.items():
            if not is_localization(path):
                continue
            old = load_localization(source)
            new = load_localization(merged.get(path, b"return {}"))
            for key, fields in old.items():
                for field in _protected(fields, key):
                    if new.get(key, {}).get(field) != fields[field]:
                        raise ValueError(f"OLD zh-TW 被覆蓋或遺失：{key} {field}")
    except ValueError as error:
        raise removed_block("C6", str(error)) from error


def load_order_blob(git, revision):
    try:
        return git("cat-file", "blob", f"{revision}:{(MODS / 'mod_load_order.txt').as_posix()}", raw=True)
    except ValueError:
        return None


def load_order_bytes(root):
    path = root / MODS / "mod_load_order.txt"
    return path.read_bytes() if path.exists() else None


def download(drive, receipt, workspace, *, skipped_paths=None):
    path = workspace / "new-archive"
    with log_stage("下載"):
        drive.download(receipt.drive_file_id, path, DEFAULT_LIMITS.max_archive_bytes)
        if not receipt.source and digest(path, "md5") != receipt.md5:
            raise NeedsHuman("archive", "下載檔案 MD5 與收件標記不符")
        if receipt.sha256 and digest(path) != receipt.sha256:
            raise NeedsHuman("archive", "下載檔案 SHA-256 與收件標記不符")
    with log_stage("解壓"):
        try:
            extract(path, workspace / "new", skipped_paths=skipped_paths)
        except ArchiveError as error:
            raise NeedsHuman("archive", f"解壓拒絕（{type(error).__name__}）：{error}") from None
    return path


def install_tree(mod_root, ours, candidate, *, baseline=None):
    baseline = ours if baseline is None else baseline
    fallback = default_format(baseline)
    written = []
    for name in sorted(ours.keys() - candidate.keys()):
        path = mod_root / name
        path.unlink()
        parent = path.parent
        while parent != mod_root and not any(parent.iterdir()):
            parent.rmdir()
            parent = parent.parent
    for name, data in candidate.items():
        target = repo_bytes(data, baseline.get(name), fallback)
        if name in ours and target == baseline.get(name):
            continue
        path = mod_root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(target)
        written.append(name)
    return written


def latest(git):
    git("fetch", "--no-tags", "origin", "refs/heads/main")
    return git("rev-parse", "FETCH_HEAD")


def _budget(github, number, nexus_id, receipt, mod, summary):
    count = summary["apiItemCount"]
    estimate = summary["estimate"]["estimatedUsd"]
    title = f"[MOD 翻譯超額] {plain(mod.name)}（{count} 項）"[:256]
    message = (f"待翻譯 {count} 項，單次上限 {summary['maxItems']}。估算 USD {estimate:.6f}。\n\n"
               f"放行方式：workflow_dispatch nexus_id={nexus_id} max_items={count}。")
    github.budget_issue(number, nexus_id, receipt_key(receipt), title, message)


def active_receipt(github, number, receipt, route):
    issue = github.issue(number)
    comments = github.comments(number)
    return (matches_issue(issue, receipt, route) and latest_receipt(comments, receipt.nexus_id) == receipt
            and not unresolved_external_label(issue, comments))


def require_current_terminology_target(git, github, number, receipt, route, base_oid):
    if latest(git) != base_oid or not active_receipt(github, number, receipt, route):
        raise ValueError("terminology correction base or active receipt changed")


def candidate(root, git, github, drive, processed, issue, number, receipt, mod, paths, archive,
              new_tree, workspace, cache, skill, base_oid, *, max_items, dry_run, emit,
              route="update", upstream_oid=None, skipped_paths=(), review=None, review_template_only=False,
              terminology_key=None, terminology_request=None, localized_source_keys_by_path=None,
              removed_route=None, rename_route=None):
    nexus_id = receipt.nexus_id
    mod_path, _, hash_path = paths[:3]
    rename_from = (MODS / rename_route[0]["from"]).as_posix() if rename_route else None
    # Like README, the rename edit starts from the committed blob so a CRLF checkout cannot rewrite line endings.
    original_rename_order = load_order_blob(git, base_oid) if rename_route else None
    expected_order = rename.order(original_rename_order, rename_route[0]["from"], mod.directory) if rename_route else None
    original_order = load_order_bytes(root) if removed_route else None
    hash_fields = _read_hash(root / hash_path) if (root / hash_path).exists() else {}
    base_archive = None
    if route != "new":
        with log_stage("下載封存基準"):
            base_archive = find_base(
                drive, processed, nexus_id, hash_fields.get("sha256"), workspace,
                exclude=receipt.drive_file_id, preferred_md5=hash_fields.get("drive_intake_md5"))
    base = None
    if base_archive:
        try:
            base_root = workspace / "base"
            with log_stage("解壓封存基準"):
                extract(base_archive, base_root)
                base = read_tree(locate_mod(base_root, rename_route[0]["from"] if rename_route else mod.directory))
        except (ArchiveError, ValueError):
            emit("封存基準無法安全解壓或定位，使用無基準路線")
    repo_mod = root / mod_path
    checkout = read_tree(repo_mod, include_localization=True)
    old_oid = removed_route[2] if removed_route else upstream_oid or base_oid
    ours = read_repo_tree(git, old_oid, rename_from or mod_path)
    if rename_route:
        proof, _, old_loc, new_loc = rename_route
        # Workset OLD is addressed by its original committed path. NEW uses the
        # same relative localization path only while invoking the existing Skill.
        workset_tree = dict(new_tree)
        rename.check_dropped(ours[old_loc], new_tree[new_loc], proof, emit)
        workset_tree[old_loc] = workset_tree.pop(new_loc)
        ours = dict(ours)
        ours[new_loc] = ours.pop(old_loc)
    # SYP-868: the allow-listed enemy registry is published only from Skill Apply output.
    masked_registry = enemy_registry_path(rename_from or mod_path, f"nexus-{nexus_id}")
    registry = masked_registry if masked_registry in new_tree else None
    if registry is not None and rename_route:
        raise LocalizationError("enemy registry: the rename route cannot publish the enemy registry")
    non_local = {path: value for path, value in new_tree.items() if not is_localization(path) and path != registry}
    ours_non_local = {path: value for path, value in ours.items() if not is_localization(path)}
    zh_tw_masked = zh_tw_masked_paths(rename_from or mod_path, nexus_id)
    private_files = private_changes(base, ours_non_local, zh_tw_masked=zh_tw_masked) if base is not None else []
    private_recorded = hash_fields.get("private_fix") == "true"
    if registry is None:
        merged, conflicts = (non_local, []) if route == "new" else merge_tree(
            ours_non_local, base, non_local, workspace, repo=ours)
    else:
        # The registry never enters the 3-way merge or its conflict list.
        merged, conflicts = (non_local, []) if route == "new" else merge_tree(
            {path: value for path, value in ours_non_local.items() if path != registry},
            None if base is None else {path: value for path, value in base.items() if path != registry},
            non_local, workspace, repo=ours)
    with log_stage("Gate 路徑預檢"):
        validate_paths([*(f"{mod_path}/{path}" for path in merged),
                        *(f"{mod_path}/{path}" for path in new_tree if is_localization(path)),
                        *((f"{mod_path}/{registry}",) if registry is not None else ()),
                        *paths[1:3]], mod_path, hash_path)
    formal = terminology_request is not None
    reviewing = review is not None or review_template_only or formal
    evidence = None
    run = review_run(root) if reviewing else tempfile.TemporaryDirectory(prefix=".p3-localization-", dir=root)
    with run as temporary:
        loc = Localization(root, Path(temporary), workspace, skill, rename_from or mod_path, old_oid,
                           f"nexus-{nexus_id}", cache)
        with log_stage("工作集"):
            document = loc.generate(workset_tree if rename_route else new_tree)
        preblocked = [unit for unit in document["units"] if unit["action"] == "BLOCKED"]
        if preblocked:
            details = blocked_units(document, {})
            raise NeedsHuman("localization", "有 BLOCKED 工作集項目。\n\n" + "\n".join(details), fingerprint=True)
        fixed_ids = set()
        if reviewing:
            file_id = receipt_key(receipt)
            originals = {k: v for k, v in ours.items() if is_localization(k)}
            if len(originals) != 1:
                raise ValueError("review requires one original localization")
            old = originals.get(loc.relative) if formal else next(iter(originals.values()))
            frozen_new = new_tree[loc.relative]
            binding = (nexus_id, file_id, old, frozen_new)
            if review_template_only:
                template = review_template(document, *binding, terminology_key=terminology_key)
                emit(json.dumps(template, ensure_ascii=True))
                return None
            if review is not None and TERMINOLOGY_CORRECTION in review:
                return pending_skill_evidence(document, review, *binding)
            if formal:
                bound = pending_skill_evidence(document, terminology_request.review, *binding)
                if bound.request[TERMINOLOGY_CORRECTION]["sourceId"] != loc.source_id:
                    raise ValueError("terminology locator belongs to a different source")
            if review is not None:
                document = apply_review(document, review, *binding)
                fixed_ids = {u["unitId"] for u in document["units"] if u["reviewStatus"] == "approved"}
            if formal:
                if pending := blocked_units(document, {}):
                    raise ValueError("terminology correction requires all ordinary decisions to be resolved.\n"
                                     + "\n".join(pending))
                require_current_terminology_target(git, github, number, receipt, route, base_oid)
            if review is not None:
                loc.workset.write_text(json.dumps(document, ensure_ascii=False), encoding="utf-8")
        with log_stage("翻譯"):
            if formal or review is not None and not blocked_units(document, {}):
                status, summary, translated = 0, {}, document
            else:
                with gameplay_translation_args(loc, document, git, new_tree, merged, ours, conflicts) as args:
                    status, summary, translated = loc.translate(document, max_items=max_items, dry_run=dry_run, **args)
        prepared, summary, reviews = prepare_term_reviews(translated, summary)
        if review is not None:
            verify_resume(document, prepared)
        document = prepared
        pending = blocked_units(document, summary)
        if dry_run and reviews:
            issue_title = term_review_title(mod.name, nexus_id)
            emit(f"預計建立或更新 Issue：{issue_title}\n- 版本：{plain(receipt.version)}\n\n"
                 f"{term_review_log(reviews)}\n\n- PR：待發布")
        elif reviews and (status or pending):
            emit(term_review_log(reviews))
        if dry_run and summary:
            count, limit = summary.get("apiItemCount"), summary.get("maxItems")
            estimated = (summary.get("estimate") or {}).get("estimatedUsd")
            preview = (f"待送 {count} 項，上限 {limit}，估算 USD {estimated:.6f}。"
                       if None not in (count, limit, estimated) else "")
            if summary.get("blocked"):
                emit("\n".join(blocked_units(document, summary)))
            emit(f"翻譯預覽：{preview}路徑預檢通過。 Apply、Receipt、Gate 未執行。")
            if route == "new":
                emit(f"README 預覽分區：{DEFAULT_SECTION}。摘要：{PENDING}。")
            return None
        if status == 2:
            _budget(github, number, nexus_id, receipt, mod, summary)
            github.resolve(number, set(), {"technical-localization", "update-pr"})
            emit(f"翻譯超額：{summary['apiItemCount']} 項")
            return None
        if status == 3:
            if failure_dir := os.environ.get("MOD_UPDATE_FAILURE_DIR"):
                failure = Path(failure_dir).resolve()
                if not failure.is_relative_to(root) and not failure.is_relative_to(skill):
                    failure.mkdir(parents=True, exist_ok=True)
                    for name in ("state.json", "summary.json"):
                        if (workspace / name).is_file():
                            shutil.copyfile(workspace / name, failure / name)
            if output := os.environ.get("GITHUB_OUTPUT"):
                with Path(output).open("a", encoding="utf-8", newline="\n") as stream:
                    stream.write("api_failed=true\n")
            github.note(number, "api", "翻譯 API 失敗，稍後重跑可沿用已核准項目。")
            github.resolve(number, set(), {"technical-localization", "update-pr"})
            raise RuntimeError("翻譯 API 失敗，請檢查 7 天保留的狀態與快取")
        if status == 5:
            raise NeedsHuman("localization", "缺少 ANTHROPIC_API_KEY。\n\n"
                             + "\n".join(blocked_units(document, summary)))
        if status:
            raise NeedsHuman("localization", f"翻譯轉接層失敗（回傳碼 {status}）")
        if pending:
            raise NeedsHuman("localization", "有未核准或 BLOCKED 項目。\n\n" + "\n".join(pending), fingerprint=True)
        with log_stage("Apply 與 Receipt"):
            options = {"reviewed_ids": fixed_ids} if fixed_ids else {}
            if formal:
                options["terminology"] = (terminology_request, nexus_id, file_id, frozen_new)
            result = loc.apply(document, summary, rewrite_workset=document is not translated, **options)
            if formal:
                applied, unquoted_keys, evidence = result
            else:
                applied, unquoted_keys = result
            if registry is not None:
                registry_output = loc.enemy_registry_output
                if not isinstance(registry_output, bytes):
                    raise LocalizationError("enemy registry: Apply produced no verified enemy registry output")
                # Never the merge_tree result: only the Receipt-verified Apply bytes are published.
                merged[registry] = registry_output
        if unquoted_keys and reviews:
            sync_term_review_translations(reviews, read_json(loc.workset), set(unquoted_keys))
        if reviews:
            emit(term_review_log(reviews))
        if rename_route:
            loc.relative = new_loc
            rename.protect(ours[new_loc], applied, proof, emit)
        layout_base = None if route == "new" else ours.get(loc.relative)
        try:
            merged[loc.relative], layout_note = preserve_layout(layout_base, applied)
        except LocalizationValidationError as error:
            if removed_route:
                raise removed_block("C6", str(error)) from error
            raise NeedsHuman("localization", f"{loc.relative}：{error}") from error
        if formal:
            if merged[loc.relative] != applied:
                merged[loc.relative], layout_note = applied, FALLBACK_NOTE
            repo_format = repo_bytes(applied, layout_base, default_format(ours))
            if not matches_except_uniform_eol(applied, repo_format):
                raise LocalizationError("repository formatting would change more than uniform LF/CRLF")
            evidence = replace(evidence, repo_format_sha256=hashlib.sha256(repo_format).hexdigest())

    private_paths = {path.strip() for path in hash_fields.get("private_fix_paths", "").split(",") if path.strip()}

    def private_bytes(path, data):
        # SYP-868: the registry's pure zh-tw lines are translation output; every other line still counts.
        return mask_zh_tw_lines(normalize(data)) if path in zh_tw_masked else normalize(data)

    # A registered deletion stays preserved when neither the repository nor the candidate has the file.
    changed_private_paths = [path for path in sorted(private_paths)
                             if (path in ours or path in merged)
                             and (path not in ours
                                  or private_bytes(path, ours[path]) != private_bytes(path, merged.get(path)))]
    if changed_private_paths:
        raise NeedsHuman("private-fix", "更新候選變更已登記的私人修正檔，請確認修正仍有效。\n\n"
                         + "\n".join(f"- {cell(path)}" for path in changed_private_paths))

    backfill = None
    if registry is not None:
        # SYP-942: before anything is written, the candidate must still carry main's backfilled line once.
        backfill = loc.zh_tw_backfill
        try:
            verify_backfilled(backfill, merged.get(loc.relative), f"{loc.relative} candidate")
        except ValueError as error:
            raise LocalizationError(str(error)) from None

    if removed_route:
        protect_removed_old(ours, merged)

    with log_stage("Gate 候選路徑"):
        validate_paths((f"{mod_path}/{path}" for path in merged), mod_path, hash_path)
    endings = sorted(merged)
    folded = {name.casefold() for name in endings}
    if len(endings) != len(folded) or any(
            parent.as_posix().casefold() in folded
            for name in endings for parent in Path(name).parents if parent != Path(".")):
        raise NeedsHuman("layout", "BLOCKED：本地化輸出與合併後的檔案樹碰撞")
    filename = receipt.filename
    if not filename and route == "update":
        folder = folder_id(drive, processed, str(nexus_id))
        filename = next((item.get("name") for item in drive.list_children(folder)
                         if item.get("id") == receipt.drive_file_id), "") if folder else ""
    received_at = datetime.fromisoformat(receipt.received_at).astimezone(TAIPEI) if receipt.received_at else datetime.now(TAIPEI)
    readme = root / "README.md"
    values = updates(receipt, issue, mod, filename, archive, received_at.date().isoformat(),
                     route=route, previous=hash_fields, readme=readme)
    if formal:
        require_current_terminology_target(git, github, number, receipt, route, base_oid)
    section, classification = None, {}
    # Start from the committed blob so a CRLF working tree (core.autocrlf) cannot rewrite line endings.
    readme_base = readme_blob(git, base_oid)
    if rename_route:
        expected_readme = rename.readme(readme_base, nexus_id, values, receipt.mod_name)
        readme.write_bytes(expected_readme)
        values.update(repo_directory=mod.directory, mod=mod.directory)
    elif route == "new":
        section, abstract, classification = choose_section(
            skill, readme_sections(readme), mod.name, "" if values["filename"] == PENDING else values["filename"],
            describe(new_tree), dry_run=dry_run)
        expected_readme = insert_readme(readme, section, mod.name, abstract, values, raw=readme_base)
    else:
        try:
            expected_readme = update_readme(readme, nexus_id, values, raw=readme_base)
        except ValueError as error:
            if removed_route:
                raise removed_block("C7", str(error)) from error
            raise
        if private_files:
            values["private_fix"] = "true"
            expected_readme = mark_private_readme(readme, nexus_id, raw=expected_readme)
    if not removed_route:
        try:
            git("-c", "core.autocrlf=false", "add", "--", "README.md")
            validate_staged_readme(git, expected_readme)
        except ValueError:
            git("restore", "--source", base_oid, "--staged", "--worktree", "--", "README.md")
            raise
    update_hash(root / hash_path, values, mod.directory)
    if rename_route:
        # The source is a fully validated ordinary tree, inside this checkout.
        source = (root / rename_from).resolve()
        if not source.is_relative_to((root / MODS).resolve()):
            raise rename.reject("R3-10 OLD 不在 mods 下")
        shutil.rmtree(source)
        git("update-index", "--force-remove", "--", *(f"{rename_from}/{path}" for path in rename_route[1]))
        (root / MODS / "mod_load_order.txt").write_bytes(expected_order)
    written = install_tree(repo_mod, checkout, merged, baseline=ours)
    if rename_route:
        if (root / rename_from).exists():
            raise rename.reject("R3-10 不可同時留下 OLD 與 NEW")
        if readme.read_bytes() != expected_readme:
            raise rename.reject("R3-7/Q2 README 超出允許變更")
        if load_order_bytes(root) != expected_order:
            raise rename.reject("Q3 load order 只可替換 token")
    if removed_route:
        git("-c", "core.autocrlf=false", "add", "--", "README.md")
        validate_staged_removed_readme(git, base_oid, nexus_id)
        if load_order_bytes(root) != original_order:
            raise removed_block("C8", "mod_load_order.txt 不可變更")
    deleted = sorted(checkout.keys() - merged.keys())
    if deleted:
        git("update-index", "--force-remove", "--", *(f"{mod_path}/{path}" for path in deleted))
    stage_raw(git, (f"{mod_path}/{path}" for path in written), preserve_mode=True)
    with log_stage("Gate Git 異動"):
        validate_git(git, upstream_oid or base_oid, mod_path, hash_path,
                     **({"rename_from": rename_from} if rename_route else {}))
    code_changes = [(path, delta) for path, delta in change_summary({} if route == "new" else ours, merged, workspace)
                    if path != registry and (not is_localization(path) or delta == FORMAT_ONLY or MIXED_EOL in delta)]
    if layout_note:
        code_changes.append((loc.relative, layout_note))
    if backfill is not None:
        code_changes.append((loc.relative, backfill.note()))
    if unquoted_keys:
        code_changes.append((loc.relative, unquoted_note(unquoted_keys)))
    if skipped_paths:
        code_changes.append(("上游封存", skipped_git_note(skipped_paths)))
    body = pr_body(number, base is not None, document, summary, conflicts, code_changes,
                   nexus_id, receipt_key(receipt), route=route, section=section, classification=classification,
                   private_files=private_files, private_recorded=private_recorded, term_reviews=reviews,
                   term_review_name=mod.name, term_review_version=receipt.version)
    if removed_route:
        _, deletion, baseline, baseline_tree = removed_route
        proof = {"readmeSection": "移除的MOD", "deletionCommit": deletion,
                 "baselineCommit": baseline, "baselineFiles": {
                     path: hashlib.sha256(data).hexdigest() for path, data in sorted(baseline_tree.items())}}
        receipt_line = "removedRoute: " + json.dumps(proof, ensure_ascii=True)
        body += "\n\n- 路線：removed-update\n\n" + receipt_line + "\n"
        emit(receipt_line)
    if rename_route:
        receipt_line = rename.receipt_line(proof)
        body += "\n\n" + receipt_line + "\n"
        emit(receipt_line)
    action = {"update": "更新", "new": "新增", "hotfix": "hotfix"}[route]
    version = plain(receipt.version)
    if route != "new":
        version = f"{plain(mod.baseline_version or '未知')} → {version}"
    title = f"[MOD {action}] {plain(mod.name)} {version}"[:256]
    if dry_run:
        if review is not None or formal:
            try:
                lint_changes(git, base_oid, localized_source_keys_by_path={
                    f"{mod_path}/{loc.relative}": loc.localized_source_lint_keys,
                })
            finally:
                restore(git, base_oid, paths)
        emit(f"{title}\n\nApply、Receipt、Gate 通過。\n\n{body}")
        if route != "new" and not removed_route and review is None and not formal:
            restore(git, base_oid, paths)
        return None
    if latest(git) != base_oid:
        return False
    if not active_receipt(github, number, receipt, "new" if removed_route else route):
        if formal:
            restore(git, base_oid, paths)
            raise ValueError("terminology correction active receipt changed before publication")
        emit("Issue 目標或收件標記已變更，略過")
        if route != "new" and not removed_route:
            restore(git, base_oid, paths)
        return None
    if localized_source_keys_by_path is not None and loc.localized_source_lint_keys:
        localized_source_keys_by_path[f"{mod_path}/{loc.relative}"] = loc.localized_source_lint_keys
    publication = (title, body, conflicts, None if removed_route else expected_readme)
    return (*publication, evidence) if formal else publication


def restore(git, base_oid, paths):
    if len(paths) > 3:
        return restore_rename(git, base_oid, paths)
    tracked = [path for path in paths if git("ls-files", "--", path)]
    git("restore", "--source", base_oid, "--staged", "--worktree", "--", *tracked)
    git("clean", "-fd", "--", *paths)


def restore_new(git, base_oid, paths):
    mod_path, readme, hash_path = paths
    git("reset", base_oid, "--", *paths)
    git("restore", "--source", base_oid, "--worktree", "--", readme)
    git("clean", "-fdx", "--", mod_path, hash_path)


def restore_rename(git, base_oid, paths):
    git("reset", base_oid, "--", *paths)
    tracked = [path for path in paths if git("ls-tree", "-z", base_oid, "--", path)]
    git("restore", "--source", base_oid, "--worktree", "--", *tracked)
    git("clean", "-fd", "--", *paths)


def process(root, git, github, drive, processed, number, nexus_id, file_id, skill, scratch, cache,
            *, max_items=None, mode="manual", dry_run=False, emit=print, route="update", regenerate=False,
            review=None, review_template_only=False, terminology_key=None, terminology_request=None):
    formal = terminology_request is not None
    reviewing = review is not None or review_template_only or formal
    if reviewing and (not regenerate or route != "update" or mode != "manual" or review_template_only and not dry_run):
        raise ValueError("review requires explicit manual update regeneration")
    if terminology_key is not None and (not review_template_only or review is not None):
        raise ValueError("terminology key belongs to review template generation")
    preview_replay = review is not None and TERMINOLOGY_CORRECTION in review
    if formal and (review_template_only or preview_replay):
        raise ValueError("formal terminology correction can only accompany an ordinary reviewed input")
    terminology = formal or terminology_key is not None or preview_replay
    if git("status", "--porcelain", "--untracked-files=all"):
        raise ValueError("編排需要乾淨的 checkout")
    for attempt in range(2):
        issue = github.issue(number)
        comments = github.comments(number)
        if unresolved_external_label(issue, comments):
            if terminology:
                raise ValueError(f"terminology correction blocked by an unresolved external issue label on issue {number}")
            emit("Issue 另有人工待辦，略過")
            return
        receipt = latest_receipt(comments, nexus_id)
        if not receipt or not matches_issue(issue, receipt, route) or receipt_key(receipt) != file_id:
            if terminology:
                raise ValueError("terminology correction requires a matching active receipt")
            emit("Issue 已關閉、收件不完整或目標已變更，略過")
            return
        read_current_head = dry_run or terminology
        base_oid = git("rev-parse", "HEAD") if read_current_head else latest(git)
        if not read_current_head and git("rev-parse", "HEAD") != base_oid:
            git("switch", "--detach", base_oid)
        try:
            skill_root = subprocess.run(["git", "rev-parse", "--show-toplevel"], cwd=skill, check=True,
                                        capture_output=True, text=True).stdout.strip()
            skill_sha = (subprocess.run(["git", "rev-parse", "HEAD"], cwd=skill, check=True,
                                        capture_output=True, text=True).stdout.strip()
                         if Path(skill_root).resolve() == Path(skill).resolve() else "")
        except (OSError, subprocess.SubprocessError):
            skill_sha = ""
        cleanup = None
        upstream_oid = None
        removed_route = None
        rename_route = None
        removed_name = None
        try:
            try:
                mod = registry_mod(root, nexus_id)
            except NeedsHuman:
                # Preserve the C1 diagnostic when a duplicate also breaks registry mapping.
                removed_readme_entry(root, nexus_id)
                raise
            if (mod is None) != (route == "new"):
                if terminology:
                    raise ValueError(f"terminology correction requires a MOD registry entry for the update route "
                                     f"(Nexus {nexus_id})")
                emit("MOD 登錄已變更，略過並等候重新探索")
                return
            name = removed_readme_entry(root, nexus_id)
            if route == "new":
                removed_name = name
            if already_recorded(root, mod, receipt):
                if terminology:
                    raise ValueError(f"terminology correction blocked because the target archive is already recorded "
                                     f"(Nexus {nexus_id}, file {file_id})")
                version = recorded_version(mod, receipt)
                emit(f"repo 紀錄已是版本 {version}，跳過。" if version else "main 已收錄相同主檔，略過")
                return
            if route == "update" or removed_name:
                try:
                    branch, previous = resolve_update(github.pulls, nexus_id, file_id,
                                                      removed_name or mod.name, receipt.version)
                except ValueError as error:
                    raise NeedsHuman("publication", str(error)) from error
            else:
                branch = branch_for(nexus_id)
                pulls = github.pulls(branch)
                if len(pulls) > 1:
                    raise NeedsHuman("publication", "固定分支出現多個開啟中的 PR")
                previous = pulls[0] if pulls else None
            reuse = previous and not regenerate and current_pr([previous], nexus_id, file_id)
            if not (reuse or review_template_only or preview_replay):
                require_reviewed_input(previous, review=review, terminology_request=terminology_request)
            if reuse:
                if not dry_run:
                    sync_term_review(github, previous, previous.get("body") or "", nexus_id, file_id, emit=emit)
                emit("同主檔已有開啟中的 PR，略過")
                return
            if (route != "new" and not regenerate and not reviewing
                    and blocked_unchanged(root, issue, comments, receipt, mod,
                                          base=base_oid, skill_sha=skill_sha)):
                emit("BLOCKED 待人工，指紋未變，略過")
                return
            with tempfile.TemporaryDirectory(dir=scratch, prefix=f"mod-{nexus_id}-") as work:
                workspace = Path(work)
                skipped_paths = []
                archive = download(drive, receipt, workspace, skipped_paths=skipped_paths)
                try:
                    extracted = locate_mod(workspace / "new", mod.directory if mod else None)
                except TreeError as error:
                    if removed_name:
                        raise removed_block("C2", str(error)) from error
                    if mod and route == "update":
                        try:
                            extracted, mod, rename_route = rename.admit(root, git, base_oid, mod, workspace / "new")
                        except (ValueError, IndexError, UnicodeError) as admission_error:
                            raise TreeError(str(error)) from admission_error
                    else:
                        raise
                new_tree = read_tree(extracted, include_localization=True)
                if removed_name:
                    mod, removed_route = removed_mod(root, git, base_oid, nexus_id, extracted.name)
                elif route == "new":
                    mod = new_mod(root, issue, receipt, extracted.name, new_tree)
                mod_path = (MODS / mod.directory).as_posix()
                hash_path = f".hash/{mod.hash_file or mod.directory + '.hash'}"
                paths = (mod_path, "README.md", hash_path)
                if rename_route:
                    paths += ((MODS / rename_route[0]["from"]).as_posix(), (MODS / "mod_load_order.txt").as_posix())
                    cleanup = paths
                elif removed_route:
                    cleanup = paths
                elif route == "new":
                    with log_stage("Gate 上游路徑預檢"):
                        validate_upstream([f"{mod_path}/{path}" for path in new_tree], mod_path)
                    cleanup = paths
                    install_tree(root / mod_path, {}, new_tree)
                    upstream_oid = upstream_commit(git, base_oid, mod_path, new_tree, nexus_id)
                localized_source_keys_by_path = {}
                outcome = candidate(root, git, github, drive, processed, issue, number, receipt, mod,
                                    paths, archive, new_tree, workspace, cache, skill, base_oid,
                                    max_items=max_items, dry_run=dry_run, emit=emit,
                                    route="update" if removed_route else route,
                                    upstream_oid=upstream_oid, skipped_paths=skipped_paths,
                                    **({"removed_route": removed_route} if removed_route else {}),
                                    **({"rename_route": rename_route} if rename_route else {}),
                                    review=review, review_template_only=review_template_only,
                                    localized_source_keys_by_path=localized_source_keys_by_path,
                                    **({"terminology_key": terminology_key} if terminology_key is not None else {}),
                                    **({"terminology_request": terminology_request} if formal else {}))
            if isinstance(outcome, PendingSkillEvidence):
                return outcome
            if outcome is False:
                if route != "new":
                    restore(git, base_oid, paths)
                if formal:
                    raise ValueError("terminology correction base changed before publication")
                if attempt:
                    raise NeedsHuman("main", "main 在重建後再次更新，請重新執行")
                emit("main 已更新，從最新基準重建一次")
                continue
            if outcome is None:
                return
            # 使用 main 基準，涵蓋新增 MOD 的上游提交與最終候選。
            try:
                with log_stage("Gate 本地化語法"):
                    lint_changes(git, base_oid, localized_source_keys_by_path=localized_source_keys_by_path)
            except (LocalizationSyntaxError, ValueError):
                if route != "new":
                    restore(git, base_oid, paths)
                raise
            publication = {}
            if formal:
                title, body, conflicts, expected_readme, evidence = outcome
                if evidence is None:
                    raise ValueError("terminology publication requires independently verified proof")
                publication["terminology_evidence"] = evidence
            else:
                title, body, conflicts, expected_readme = outcome
            resolved = {"archive", "layout", "registry", "budget", "localization", "localization-decision",
                        "main", "publication", "private-fix"}
            if conflicts:
                github.needs_human(number, "merge", "\n".join(f"- merge-conflict：{cell(item)}" for item in conflicts))
            else:
                resolved.add("merge")
            with log_stage("PR"):
                pr_number = publish(git, github, previous, nexus_id, title, body,
                                    mode, conflicts, upstream_oid or base_oid, paths,
                                    route="update" if removed_route else route,
                                    mod_staged=True, emit=emit, branch=branch, expected_readme=expected_readme,
                                    **({"rename_from": paths[3]} if rename_route else {}),
                                    **({"keep_checkout": True} if removed_route else {}),
                                    **({"removed_review": True} if name is not None else {}),
                                    **({"review": review} if review is not None else {}), **publication)
                github.resolve(number, resolved, {"technical-localization"})
                result = f"結果：已建 PR #{pr_number}（{github.pull_url(pr_number)}）"
                github.note(number, "update-pr", result)
            emit(result)
            return
        except LocalizationBlocked as error:
            if reviewing:
                raise
            block = error.block
            lines = summary_lines(block)
            block_headline = headline(block)
            if not dry_run:
                if block.kind == "human":
                    github.needs_human(number, "localization-decision", issue_markdown(block))
                    github.resolve(number, {"localization"}, {"technical-localization", "update-pr"})
                else:
                    github.note(number, "technical-localization", issue_markdown(block))
                    github.resolve(number, {"localization", "localization-decision"}, {"update-pr"})
            if block.kind == "human":
                emit(f"結果：{block_headline}")
                for line in lines[1:]:
                    emit(line)
            else:
                annotation = workflow_command_text(f"Nexus {nexus_id} {block_headline}")
                print(f"::warning title=P3 技術驗證阻擋::{annotation}")
                emit("結果：技術驗證阻擋")
                for line in lines:
                    emit(line)
            return
        except NeedsHuman as error:
            if reviewing:
                raise
            if not dry_run:
                message = str(error)
                if error.fingerprint and route != "new":
                    fingerprint = block_fingerprint(root, receipt, mod, base=base_oid, skill_sha=skill_sha)
                    if fingerprint:
                        message += "\n" + fingerprint
                github.needs_human(number, error.reason, message)
                github.resolve(number, set(), {"technical-localization", "update-pr"})
            emit(f"結果：待人判斷：{plain(error)}")
            emit(str(error))
            return
        except TreeError as error:
            if reviewing:
                raise
            if not dry_run:
                github.needs_human(number, "layout", str(error))
                github.resolve(number, set(), {"technical-localization", "update-pr"})
            emit(f"結果：待人判斷：{plain(error)}")
            emit(str(error))
            return
        except (ArchiveError, LocalizationError, DriveError) as error:
            if reviewing:
                raise
            note = str(error) if isinstance(error, (LocalizationError, DriveError)) else "壓縮檔無法處理"
            if not dry_run:
                github.needs_human(number, "localization" if isinstance(error, LocalizationError)
                                   else "archive", note)
                github.resolve(number, set(), {"technical-localization", "update-pr"})
            emit(f"結果：待人判斷：{plain(note)}")
            emit(note)
            return
        finally:
            if cleanup:
                (restore_rename if rename_route else restore_new)(git, base_oid, cleanup)
