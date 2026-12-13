"""以固定分支發布更新，並核對自動合併條件。"""

import hashlib
import re
import subprocess
import time
from collections import Counter

from scripts.mod_update_watch.issues import GitHubError
from scripts.mod_update_watch.registry import positive_id

from .discover import latest_receipt, matches_issue, receipt_key, target, unresolved_external_label
from .gate import validate_paths, validate_upstream
from .records import (
    REMOVED_MANUAL_MERGE, REMOVED_REVIEW_NOTICE, UPDATE_BRANCH_PREFIX, has_removed_route_receipt, mentions_removed_route,
    removed_entry, removed_route_lines, validate_staged_readme, validate_staged_removed_readme,
)
from .report import term_review_from_pr
from .reviewed import TerminologyEvidence, byte_record, review_record
from .tree import TreeError, is_localization

PR_MARKER = re.compile(r"<!-- mod-update-orchestrate:pr nexus_id=([0-9]+) file_id=([0-9]+|sha256-[a-f0-9]{64})"
                       r"(?: verified_head=([a-f0-9]{40})(?: route=(update|new|hotfix))?)? -->")
UNRESOLVED_THREADS = "暫停自動合併，PR 尚有未解決的討論串。"
TERMINOLOGY_MARKER = "<!-- reviewed-terminology-v1 "


class PullHeadError(RuntimeError):
    pass


def run_git(root, *args, input=None, raw=False):
    try:
        result = subprocess.run(["git", *args], cwd=root, check=True, capture_output=True, input=input)
    except (OSError, subprocess.CalledProcessError):
        raise ValueError(f"Git 操作失敗（{args[0]}）") from None
    return result.stdout if raw else result.stdout.decode("utf-8").strip("\r\n")


def branch_for(nexus_id):
    return f"auto/mod-update/{nexus_id}"


def _ref_component(value):
    words = re.sub(r"\s+", "-", value.strip())
    if (len(words) <= 96 and re.fullmatch(r"[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*", words)
            and not words.lower().endswith(".lock")):
        return words
    prefix = re.sub(r"[^A-Za-z0-9_-]+", "-", words).strip("-")[:72]
    digest = hashlib.sha256(value.encode("utf-8")).hexdigest()[:16]
    return f"{prefix}-{digest}" if prefix else digest


def update_branch(name, version):
    if not isinstance(name, str) or not name.strip():
        raise ValueError("缺少登錄的 MOD 名稱")
    if not isinstance(version, str) or version.strip().casefold() in {"", "unknown", "未知", "（待補）"}:
        raise ValueError("缺少已確認的 Nexus 主檔版本")
    return f"{UPDATE_BRANCH_PREFIX}{_ref_component(name)}-{_ref_component(version)}"


def _check_existing_update(pull, branch, nexus_id, file_id, *, identify_legacy=False):
    marker = pr_marker(pull.get("body") or "")
    head = pull.get("head") or {}
    if (not marker or marker.groups()[:2] != (str(nexus_id), str(file_id))
            or marker[4] not in (None, "update")):
        raise ValueError(f"更新分支 {branch} 的 PR 標記與目標不符")
    if (head.get("ref") != branch or (pull.get("base") or {}).get("ref") != "main"
            or pull.get("state") != "open" or not re.fullmatch("[a-f0-9]{40}", head.get("sha") or "")):
        raise ValueError(f"更新分支 {branch} 的 PR 來源、目標或 head SHA 不符")
    # Historical markers can identify a PR for deduplication. Replacing or merging
    # its tip still requires an independently recorded, matching verified_head.
    if identify_legacy and branch == branch_for(nexus_id) and marker[3] is None:
        return
    if marker[3] != head["sha"]:
        raise ValueError(f"更新分支 {branch} 的 PR 缺少相符的 verified_head")


def _check_unique_legacy(pulls_for, previous, nexus_id, file_id):
    # Without a target version, the alternate ref cannot be reconstructed.
    matches = [pull for pull in pulls_for(None) if current_pr([pull], nexus_id, file_id)]
    if (len(matches) != 1 or not positive_id(previous.get("number"))
            or matches[0].get("number") != previous["number"]
            or (matches[0].get("head") or {}).get("ref") != branch_for(nexus_id)
            or (matches[0].get("head") or {}).get("sha") != previous["head"]["sha"]):
        raise ValueError("無法確認相同目標只有一個開啟中的舊版 PR")


def resolve_update(pulls_for, nexus_id, file_id, name, version):
    legacy = branch_for(nexus_id)
    legacy_pulls = pulls_for(legacy)
    previous = None
    if current_pr(legacy_pulls, nexus_id, file_id):
        if len(legacy_pulls) != 1:
            raise ValueError(f"更新分支 {legacy} 有多個開啟中的 PR")
        previous = legacy_pulls[0]
        _check_existing_update(previous, legacy, nexus_id, file_id, identify_legacy=True)
    try:
        branch = update_branch(name, version)
    except ValueError:
        if previous:
            _check_unique_legacy(pulls_for, previous, nexus_id, file_id)
            return legacy, previous
        raise
    pulls = pulls_for(branch)
    if previous:
        if current_pr(pulls, nexus_id, file_id):
            raise ValueError(f"{branch} 與 {legacy} 同時存在相同目標的 PR")
        return legacy, previous
    if len(pulls) > 1:
        raise ValueError(f"更新分支 {branch} 有多個開啟中的 PR")
    if pulls:
        _check_existing_update(pulls[0], branch, nexus_id, file_id)
    return branch, pulls[0] if pulls else None


def current_pr(pulls, nexus_id, file_id):
    return any(match.groups()[:2] == (str(nexus_id), str(file_id)) for item in pulls
               if (match := pr_marker(item.get("body") or "")))


def pr_marker(body):
    markers = [line for line in body.splitlines() if line.startswith("<!-- mod-update-orchestrate:pr ")]
    return PR_MARKER.fullmatch(markers[0]) if len(markers) == 1 else None


def _has_reviewed_evidence(body):
    return "<!-- reviewed-translation-v1 " in body


def require_reviewed_input(previous, *, review=None, terminology_request=None):
    if not previous or previous.get("state") == "closed":
        return
    body = previous.get("body") or ""
    if terminology_request is None and TERMINOLOGY_MARKER in body:
        raise PullHeadError("replacing an open terminology PR requires new explicit terminology input")
    if review is None and _has_reviewed_evidence(body):
        raise PullHeadError("replacing an open reviewed PR requires new reviewed input")


def should_merge(mode, route, blocked, draft):
    return mode == "auto" and route != "new" and not blocked and not draft


def sync_term_review(github, pull, body, nexus_id, file_id, *, emit=print):
    try:
        review = term_review_from_pr(body, nexus_id)
        if review is None:
            return
        title, issue_body = review
        if not (url := pull.get("html_url")):
            raise GitHubError("PR 回應缺少連結")
        review_number = github.term_review_issue(nexus_id, str(file_id), title, f"{issue_body}\n\n- PR：{url}")
    except (GitHubError, ValueError) as error:
        raise RuntimeError(f"更新 PR #{pull['number']} 已發布，術語審查 Issue 寫入失敗，"
                           f"已略過本次自動合併（{error}）。") from error
    emit(f"術語審查 Issue #{review_number} 已同步（PR #{pull['number']}）。")


def remote_head(git, branch):
    ref = f"refs/heads/{branch}"
    response = git("ls-remote", "--heads", "origin", ref)
    if not response:
        return ""
    oid, _, actual = response.partition("\t")
    if actual != ref or not re.fullmatch(r"[a-f0-9]{40}", oid):
        raise ValueError("無法確認遠端更新分支")
    return oid


def _removed_readme_reason(read_removed_entry):
    if read_removed_entry is not None:
        try:
            if read_removed_entry() is not None:
                return REMOVED_MANUAL_MERGE
        except TreeError as error:
            return f"{REMOVED_MANUAL_MERGE}（{error}）"
    return None


def removed_merge_guard(github, nexus_id, number=None):
    """Return the skip reason and whether verified evidence warrants setting a label.

    Without a PR number, confirm an early README hint before looking up a merge target.
    """
    try:
        if number is not None:
            body, labels = github.pull_review_state(number)
            if mentions_removed_route(body):
                return REMOVED_MANUAL_MERGE, True
            if "needs-human" in labels:
                return REMOVED_MANUAL_MERGE, False
        reason = _removed_readme_reason(lambda: removed_entry(github.main_readme(), nexus_id, if_listed=True))
        return reason, bool(reason)
    except GitHubError as error:
        return f"無法確認即時資料：{error}", False


def preserve_removed_review(github, previous, body, *, recheck=False, reviewed_body=None,
                            before_write=False, confirm_label=False):
    """Keep the live baseline evidence when replacing an existing PR body."""
    if not previous:
        return body
    if not (number := positive_id(previous.get("number"))):
        raise GitHubError("無法確認重發 PR 編號")
    old_body, labels = github.pull_review_state(number)
    if reviewed_body is not None and _without_removed_mentions(old_body) != _without_removed_mentions(reviewed_body):
        raise PullHeadError("PR 內文已在人工審查後變更")
    old_lines = removed_route_lines(old_body, include_mentions=True)
    new_lines = removed_route_lines(body, include_mentions=True)
    if not old_lines and not new_lines:
        return body
    if not recheck and old_lines and new_lines and Counter(new_lines) - Counter(old_lines):
        raise ValueError("停止重發：新內文的 removedRoute 收據與現有 PR 不同")
    counts = Counter(new_lines)
    missing = []
    for line in old_lines:
        if counts[line]:
            counts[line] -= 1
        else:
            missing.append(line)
    if missing:
        body += "\n\n" + "\n".join(missing) + "\n"
    if len(body.encode("utf-8")) > 65536:
        raise ValueError("停止重發：無法在 PR 內文上限內保留原 removedRoute 收據")
    if "needs-human" not in labels:
        if confirm_label:
            raise GitHubError("停止重發：無法確認 needs-human 標籤")
        try:
            github.label(number, "needs-human", True)
        except GitHubError as error:
            raise GitHubError("停止重發：無法保留 needs-human 標籤", error.status) from error
        if before_write:
            return preserve_removed_review(github, previous, body, recheck=True,
                                           reviewed_body=reviewed_body, confirm_label=True)
    return body


def _without_removed_mentions(body):
    return "\n".join(line for line in body.splitlines() if not mentions_removed_route(line)).rstrip("\n")


def write_pr_preserving_removed_review(github, previous, branch, title, body, draft, *, reviewed_body=None):
    body = preserve_removed_review(github, previous, body, recheck=True, reviewed_body=reviewed_body, before_write=True)
    expected = Counter(removed_route_lines(body, include_mentions=True))
    pull = github.write_pr(previous, branch, title, body, draft)
    if previous or expected:
        number = pull["number"]
        if previous and number != previous["number"]:
            raise GitHubError("無法確認重發 PR 編號")
        try:
            live_body, labels = github.pull_review_state(number)
        except GitHubError:
            if expected:
                github.label(number, "needs-human", True)
            raise
        if (expected or mentions_removed_route(live_body)) and "needs-human" not in labels:
            github.label(number, "needs-human", True)
        if expected - Counter(removed_route_lines(live_body, include_mentions=True)):
            raise GitHubError("停止發布：重讀 PR 時缺少預期的 removedRoute 收據")
    return pull, body


def merge_check(git, github, number, nexus_id, file_id, *, route="update", dry_run=False, emit=print,
                mod=None, read_removed_entry=None, lookup_mod=None):
    if _removed_readme_reason(read_removed_entry):
        reason, _ = removed_merge_guard(github, nexus_id)
        if reason:
            emit(f"Issue #{number}：{reason}，略過合併檢查。")
            return
    if route == "update" and lookup_mod is not None:
        mod = lookup_mod()

    issue = github.issue(number)
    if route == "hotfix":
        comments = github.comments(number)
        receipt = latest_receipt(comments, nexus_id)
        matches = (receipt and matches_issue(issue, receipt, route) and receipt_key(receipt) == file_id
                   and not unresolved_external_label(issue, comments))
    else:
        matches = target(issue) == (nexus_id, file_id)
    if not matches:
        emit(f"Issue #{number} 已關閉或目標已變更，略過合併檢查。")
        return

    branch = branch_for(nexus_id)
    if route == "update" and mod is not None:
        receipt = latest_receipt(github.comments(number), nexus_id)
        version = receipt.version if receipt and matches_issue(issue, receipt, route) else None
        branch, previous = resolve_update(github.pulls, nexus_id, file_id, mod.name, version)
        pulls = [previous] if previous else []
    else:
        pulls = github.pulls(branch)
    if len(pulls) != 1 or not (pr_number := positive_id(pulls[0].get("number"))):
        emit(f"Issue #{number} 的固定分支找不到唯一且開啟的 PR，略過合併檢查。")
        return
    pull = github.pull(pr_number)
    head = pull.get("head") or {}
    body = pull.get("body") or ""
    marker = pr_marker(body)
    if pull.get("state") != "open":
        reason = "PR 已關閉"
    elif pull.get("draft") is not False:
        reason = "PR 為草稿或無法確認草稿狀態"
    elif any(label.get("name") == "blocked" for label in pull.get("labels", [])):
        reason = "PR 帶有 blocked 標籤"
    elif head.get("ref") != branch or (pull.get("base") or {}).get("ref") != "main":
        reason = "PR 的來源或目標分支已變更"
    elif not marker or marker.groups()[:2] != (str(nexus_id), str(file_id)):
        reason = "PR 標記無效或與 Issue 目標不符"
    elif not (verified_head := marker[3]):
        reason = "PR 標記缺少 verified_head"
    elif _has_reviewed_evidence(body) or TERMINOLOGY_MARKER in body:
        reason = "人工核准譯文須人工合併"
    elif marker[4] == "new" or route == "new":
        reason = "PR 標記為 route=new"
    elif (marker[4] == "hotfix") != (route == "hotfix"):
        reason = "PR 路線與收件類型不符"
    elif head.get("sha") != verified_head or remote_head(git, branch) != verified_head:
        reason = "PR head 或遠端固定分支 head 與 verified_head 不符"
    else:
        if route == "update" and mod is None:
            _check_unique_legacy(github.pulls, pull, nexus_id, file_id)
        if not github.discussions_resolved(pull):
            if not dry_run:
                github.note(pr_number, "auto-merge", UNRESOLVED_THREADS)
            emit(f"PR #{pr_number} 略過自動合併，{UNRESOLVED_THREADS}")
        else:
            if not dry_run:
                sync_term_review(github, pull, body, nexus_id, file_id, emit=emit)
            reason, _ = removed_merge_guard(github, nexus_id, pr_number)
            if reason:
                emit(f"PR #{pr_number} 略過自動合併，{reason}。")
            elif dry_run:
                emit(f"PR #{pr_number} 符合自動合併資格（dry-run）。")
            else:
                github.merge_pr(pr_number, verified_head)
                emit(f"PR #{pr_number} 已合併（{verified_head}）。")
        return
    emit(f"PR #{pr_number} 略過自動合併，{reason.rstrip('。')}。")


def push(git, branch, expected, head="HEAD"):
    ref = f"refs/heads/{branch}"
    git("push", f"--force-with-lease={ref}:{expected}", "origin", f"{head}:{ref}")


def stage_raw(git, paths, *, preserve_mode=False):
    # 保留已選定的位元組，略過 Git clean filters。
    names = sorted(paths)
    if not names:
        return
    modes = {}
    if preserve_mode:
        entries = git("--literal-pathspecs", "ls-files", "--stage", "-z", "--", *names)
        for entry in filter(None, entries.split("\0")):
            metadata, name = entry.split("\t", 1)
            modes[name] = metadata.split()[0]
    hashes = git("hash-object", "-w", "--no-filters", "--stdin-paths",
                 input=("\n".join(names) + "\n").encode("utf-8")).splitlines()
    if len(hashes) != len(names):
        raise ValueError("Git blob 與 MOD 檔案清單不符")
    index = "".join(f"{modes.get(name, '100644')} {oid}\t{name}\0" for name, oid in zip(names, hashes))
    git("update-index", "--add", "-z", "--index-info", input=index.encode("utf-8"))


def commit_tree(git, parent, message):
    return git("-c", "user.name=github-actions[bot]", "-c",
               "user.email=41898282+github-actions[bot]@users.noreply.github.com",
               "commit-tree", git("write-tree"), "-p", parent, "-m", message)


def upstream_commit(git, base_oid, mod_path, files, nexus_id):
    names = [f"{mod_path}/{name}" for name in files]
    validate_upstream(names, mod_path)
    stage_raw(git, names)
    diff = ("diff", "--cached", "--name-only", "--no-renames", "-z")
    changes = git(*diff, base_oid, "--")
    added = git(*diff, "--diff-filter=A", base_oid, "--")
    if changes != added or set(filter(None, changes.split("\0"))) != set(names):
        raise ValueError("Gate 要求第一個提交只新增完整的上游 MOD 檔案")
    return commit_tree(git, base_oid, f"chore(mod): import Nexus MOD {nexus_id} upstream")


def _pull_sha(pull, number):
    pr_head = pull.get("head")
    sha = pr_head.get("sha") if isinstance(pr_head, dict) else None
    if not isinstance(sha, str) or not re.fullmatch(r"[a-f0-9]{40}", sha):
        raise PullHeadError(f"PR #{number} 回應缺少有效的 head.sha")
    return sha


def _verify_pull_head(git, github, branch, pull, head, old_head):
    number = pull["number"]
    actual = _pull_sha(pull, number)
    if actual == head:
        return pull

    reads = 0
    if actual == old_head:
        remote = remote_head(git, branch)
        if remote != head:
            raise PullHeadError(f"PR #{number} 遠端分支 {branch} 的 SHA 不符"
                                f"（預期 {head}，實際 {remote or '分支不存在'}）")
        delays = (1, 2, 4)
        for reads, delay in enumerate(delays, start=1):
            time.sleep(delay)
            try:
                pull = github.pull(number)
            except GitHubError as error:
                if reads == len(delays) or error.status not in (None, 502, 503, 504):
                    raise
                continue
            actual = _pull_sha(pull, number)
            if actual == head:
                return pull
            if actual != old_head:
                break

    raise PullHeadError(f"PR #{number} head SHA 不符（預期 {head}，實際 {actual}，重讀 {reads} 次）")


def _review_target(pull, branch, marker):
    previous = pr_marker(pull.get("body") or "")
    if (pull.get("state") != "open" or (pull.get("base") or {}).get("ref") != "main"
            or (pull.get("head") or {}).get("ref") != branch or not previous
            or previous.groups()[:2] != marker.groups()[:2] or previous[4] not in (None, "update")):
        raise PullHeadError("reviewed regeneration requires the same open update PR")
    return previous


def publish(git, github, previous, nexus_id, title, body, mode, conflicts, base_oid,
            paths, *, route="update", mod_staged=False, emit=print, branch=None,
            review=None, terminology_evidence=None, rename_from=None, keep_checkout=False,
            removed_review=False, expected_readme=None):
    check_removed_readme = keep_checkout or removed_review
    # Removed and rename routes restore their staged paths to base afterwards, so HEAD must not move.
    preserve_head = keep_checkout or rename_from is not None
    if (keep_checkout or mentions_removed_route(body)) and not has_removed_route_receipt(body):
        raise TreeError("移除區還原 PR 缺少有效的 removedRoute 收據")
    removed_review = removed_review or mentions_removed_route(body)
    if removed_review:
        body = f"{body.rstrip()}\n\n{REMOVED_REVIEW_NOTICE}\n"
    require_reviewed_input(previous, review=review, terminology_request=terminology_evidence)
    marker = pr_marker(body)
    if (not marker or marker[1] != str(nexus_id) or marker[3]
            or marker[2].startswith("sha256-") != (route == "hotfix")):
        raise ValueError("PR 內文缺少唯一且有效的更新標記")
    branch = branch or branch_for(nexus_id)
    if route == "update":
        if previous:
            _check_existing_update(previous, branch, nexus_id, marker[2])
        elif branch == branch_for(nexus_id):
            raise ValueError("建立更新分支需要已確認的 MOD 名稱與主檔版本")
    expected = remote_head(git, branch)
    formal = terminology_evidence is not None
    reviewed = review is not None or formal
    if keep_checkout and (route != "update" or reviewed):
        raise ValueError("checkout preservation requires an ordinary update")
    trailers = []
    if review is not None:
        review_digest, encoded = review_record(review)
        trailers.extend((f"Reviewed-Translation-SHA256: {review_digest}", f"Reviewed-Translation-Base64: {encoded}"))
        body += f"\n\n<!-- reviewed-translation-v1 sha256={review_digest} data={encoded} -->"
    if formal:
        if not isinstance(terminology_evidence, TerminologyEvidence):
            raise ValueError("terminology publication requires independently verified proof")
        request_sha, request_data = byte_record(terminology_evidence.request_bytes)
        proof = terminology_evidence.proof
        if (not isinstance(proof, dict) or proof.get("requestSha256") != request_sha
                or (proof.get("nexusId"), str(proof.get("fileId")), proof.get("baseOid"), proof.get("modRelativePath"))
                != (nexus_id, marker[2], base_oid, paths[0])):
            raise ValueError("terminology publication proof does not match its target or request")
        location = proof.get("localizationRelativePath")
        if not isinstance(location, str) or not is_localization(location):
            raise ValueError("terminology publication proof has no localization path")
        validate_paths((location,), paths[0], None)
        raw_sha = terminology_evidence.raw_output_sha256
        repo_sha = terminology_evidence.repo_format_sha256
        if not all(isinstance(value, str) and re.fullmatch(r"[a-f0-9]{64}", value) for value in (raw_sha, repo_sha)):
            raise ValueError("terminology publication requires raw and repository-format SHA-256 evidence")
        proof_sha, proof_data = review_record(proof)
        trailers.extend((f"Reviewed-Terminology-Request-SHA256: {request_sha}",
                         f"Reviewed-Terminology-Request-Base64: {request_data}",
                         f"Reviewed-Terminology-Proof-SHA256: {proof_sha}",
                         f"Reviewed-Terminology-Proof-Base64: {proof_data}"))
    if reviewed:
        if mode != "manual" or route != "update":
            raise ValueError("reviewed publication requires a manual update")
        if previous:
            old = _review_target(previous, branch, marker)
            if not expected or old[3] != expected:
                raise PullHeadError("previous verified_head differs from the update branch")
        elif expected:
            raise PullHeadError("existing review branch has no matching open PR")
        head_suffix = f" verified_head={'0' * 40} route={route}"
        if not formal and len(body.encode("utf-8")) + len(head_suffix) > 65536:
            raise ValueError("review evidence exceeds PR body limit")
    elif route == "update" and expected and not previous:
        raise ValueError(f"更新分支 {branch} 已存在且缺少相符的開啟 PR")
    if previous and (previous.get("head") or {}).get("sha") != expected:
        raise ValueError("PR 分支已變更，請重新執行")
    git("-c", "core.autocrlf=false", "add", "-A", "--",
        *(paths[1:] if mod_staged or route == "new" else paths))
    changes = git("diff", "--cached", "--name-only", "--no-renames", "-z", base_oid, "--")
    if not changes:
        raise ValueError("Git index 無候選異動")
    from .gate import validate_candidate_paths
    validate_candidate_paths(filter(None, changes.split("\0")), paths[0], paths[2], rename_from=rename_from)
    if check_removed_readme:
        validate_staged_removed_readme(git, base_oid, nexus_id)
    if expected_readme is not None:
        validate_staged_readme(git, expected_readme)
    if formal:
        staged_blob = git("cat-file", "blob", f":{location}", raw=True)
        staged_sha = hashlib.sha256(staged_blob).hexdigest()
        if staged_sha != repo_sha:
            raise ValueError("staged terminology blob SHA-256 does not match the expected repository format")
        trailers.extend((f"Reviewed-Terminology-Raw-Output-SHA256: {raw_sha}",
                         f"Reviewed-Terminology-Repo-Format-SHA256: {repo_sha}",
                         f"Reviewed-Terminology-Staged-Blob-SHA256: {staged_sha}"))
        body += (f"\n\n{TERMINOLOGY_MARKER}request-sha256={request_sha} request-data={request_data} "
                 f"proof-sha256={proof_sha} proof-data={proof_data} raw-output-sha256={raw_sha} "
                 f"repo-format-sha256={repo_sha} staged-blob-sha256={staged_sha} -->")
        if len(body.encode("utf-8")) + len(head_suffix) > 65536:
            raise ValueError("review evidence exceeds PR body limit")
    if route == "new":
        if not set(paths[1:]) <= set(changes.split("\0")):
            raise ValueError("Gate 要求第二個提交包含 README 與新增 .hash")
        head = commit_tree(git, base_oid, f"chore(mod): translate and register Nexus MOD {nexus_id}")
    elif preserve_head:
        # The removed- and rename-route callers clean their staged paths against this unchanged HEAD.
        message = f"chore(mod): update Nexus MOD {nexus_id}"
        if trailers:
            message += "\n\n" + "\n".join(trailers)
        head = commit_tree(git, base_oid, message)
    else:
        subject = f"chore(mod): update Nexus MOD {nexus_id}"
        trailer_text = "\n".join(trailers)
        commit = ("-c", "user.name=github-actions[bot]", "-c",
                  "user.email=41898282+github-actions[bot]@users.noreply.github.com", "commit")
        if formal:
            git(*commit, "-F", "-", input=f"{subject}\n\n{trailer_text}\n".encode("utf-8"))
        else:
            git(*commit, "-m", subject, *(("-m", trailer_text) if trailers else ()))
        head = git("rev-parse", "HEAD")
    verified_marker = (f"<!-- mod-update-orchestrate:pr nexus_id={nexus_id} file_id={marker[2]}"
                       f" verified_head={head} route={route} -->")
    body = body.replace(marker[0], verified_marker, 1)
    body = preserve_removed_review(github, previous, body)
    push(git, branch, expected, head if route == "new" or reviewed or preserve_head else "HEAD")
    if reviewed and previous:
        live = _verify_pull_head(git, github, branch, github.pull(previous["number"]), head, expected)
        if (live.get("number") != previous["number"]
                or _without_removed_mentions(live.get("body") or "")
                != _without_removed_mentions(previous.get("body") or "")
                or _review_target(live, branch, marker)[0] != old[0] or remote_head(git, branch) != head):
            raise PullHeadError("PR identity or lease changed before evidence update")
    body = preserve_removed_review(github, previous, body, recheck=True)
    pull, body = write_pr_preserving_removed_review(
        github, previous, branch, title, body, bool(conflicts),
        reviewed_body=(previous.get("body") or "") if reviewed and previous else None)
    removed_review = removed_review or mentions_removed_route(body)
    number = pull["number"]
    pull = _verify_pull_head(git, github, branch, pull, head, expected if previous else None)
    if reviewed:
        if (previous and number != previous["number"] or pull.get("number") != number
                or pull.get("body") != body or _review_target(pull, branch, marker)[3] != head
                or remote_head(git, branch) != head):
            raise PullHeadError("review evidence or published head did not match")
    if route == "update":
        _check_existing_update(pull, branch, nexus_id, marker[2])
    had_blocked = any(label.get("name") == "blocked" for label in pull.get("labels", []))
    draft = bool(conflicts) or (pull["draft"] and not had_blocked)
    github.set_draft(pull, draft)
    if conflicts:
        github.ensure_blocked()
        github.label(number, "blocked", True)
    elif had_blocked:
        github.label(number, "blocked", False)
    sync_term_review(github, pull, body, nexus_id, marker[2], emit=emit)
    if removed_review and not mentions_removed_route(body):
        github.label(number, "needs-human", True)
    if not removed_review and should_merge(mode, route, conflicts, draft):
        if github.discussions_resolved(pull):
            reason, _ = removed_merge_guard(github, nexus_id, number)
            if reason:
                emit(f"PR #{number} 略過自動合併，{reason}。")
            else:
                github.merge_pr(number, head)
        else:
            github.note(number, "auto-merge", UNRESOLVED_THREADS)
    elif not removed_review and mode == "auto" and conflicts:
        github.note(number, "auto-merge", "暫停自動合併，請先排除三方合併衝突。")
    return number
