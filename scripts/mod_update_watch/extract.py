"""Extract the archive named by a MOD update Issue receipt into a read-only artifact folder.

Read-only: lists Issues and comments, downloads one Drive file, extracts it with
safe_extract. Never comments, moves files or opens pull requests.
"""

import argparse
import hashlib
import json
import os
import re
import sys
import tempfile
from pathlib import Path

from .drive import DriveClient, DriveError
from .handoff import parse_received_markers
from .issues import FILE_MARKER, GitHubClient, GitHubError, _mod_marker
from .registry import positive_id
from .safe_extract import DEFAULT_LIMITS, ArchiveError, extract

BOT = "github-actions[bot]"
NEXUS_ID = re.compile(r"[1-9][0-9]*")


class ExtractError(Exception):
    pass


def nexus_id_arg(value):
    if not isinstance(value, str) or not NEXUS_ID.fullmatch(value):
        raise argparse.ArgumentTypeError("--nexus-id 必須為不含前導零的正整數")
    return int(value)


class ExtractIssues(GitHubClient):
    def issues_for(self, nexus_id):
        marker = _mod_marker(nexus_id)
        issues = self._list_issues("列出更新 Issue", state="all", sort="updated", direction="desc")
        return [issue for issue in issues if marker in (issue.get("body") or "")]

    def comments(self, number):
        url = f"{self._repo_url}/issues/{number}/comments?per_page=100"
        comments, visited = [], set()
        while url:
            if url in visited:
                raise GitHubError("讀取 Issue 留言")
            visited.add(url)
            page, headers = self._request("GET", url, f"讀取 Issue #{number} 留言", expected=list)
            comments.extend(page)
            link = next((value for name, value in headers.items() if name.lower() == "link"), "")
            match = re.search(r'<([^>]+)>\s*;\s*rel="next"', link)
            url = match[1] if match else None
            if url and not url.startswith("https://api.github.com/"):
                raise GitHubError("讀取 Issue 留言")
        return comments


def select_issue(issues):
    opened = [issue for issue in issues if issue.get("state") == "open"]
    if len(opened) > 1:
        raise ExtractError("同一 MOD 有多張開啟中的更新 Issue")
    chosen = opened[0] if opened else (issues[0] if issues else None)
    if chosen is None:
        raise ExtractError("找不到這個 MOD 的更新 Issue")
    number = positive_id(chosen.get("number"))
    match = FILE_MARKER.search(chosen.get("body") or "")
    if number is None or not match or match[1] == "unknown":
        raise ExtractError("Issue 缺少 latest_file_id")
    return number, int(match[1])


def select_receipt(comments, nexus_id, file_id):
    marks = [mark for comment in comments if (comment.get("user") or {}).get("login") == BOT
             for mark in parse_received_markers(comment.get("body"))
             if mark.nexus_id == nexus_id and mark.file_id == file_id]
    if not marks:
        raise ExtractError("Issue 沒有 latest_file_id 對應的收件紀錄")
    return marks[-1]


def _sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def run(nexus_id, github, drive, out, *, extract_fn=extract):
    out = Path(out)
    if out.exists() and any(out.iterdir()):
        raise ExtractError("輸出目錄必須為空")
    number, file_id = select_issue(github.issues_for(nexus_id))
    receipt = select_receipt(github.comments(number), nexus_id, file_id)
    with tempfile.TemporaryDirectory() as work:
        archive = Path(work) / "archive"
        drive.download(receipt.drive_file_id, archive, DEFAULT_LIMITS.max_archive_bytes)
        md5 = hashlib.md5(archive.read_bytes()).hexdigest()
        archive_size = archive.stat().st_size
        archive_sha256 = _sha256(archive)
        if md5 != receipt.md5.lower():
            raise ExtractError("下載檔案 MD5 與收件紀錄不符")
        files_root = out / "files"
        extract_fn(archive, files_root)
    files = []
    for path in sorted(files_root.rglob("*")):
        if path.is_symlink():
            raise ExtractError("解壓結果含連結")
        if path.is_file():
            files.append({"path": path.relative_to(files_root).as_posix(),
                          "size": path.stat().st_size, "sha256": _sha256(path)})
    manifest = {
        "nexus_id": nexus_id, "issue": number, "file_id": file_id,
        "drive_file_id": receipt.drive_file_id, "md5": md5, "archive_size_bytes": archive_size,
        "archive_sha256": archive_sha256,
        "version": receipt.version,
        "filename": getattr(receipt, "filename", "") or "", "files": files,
    }
    (out / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return manifest


def main(argv=None, *, github_transport=None, drive_transport=None, extract_fn=extract):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--nexus-id", type=nexus_id_arg, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args(argv)
    try:
        github = ExtractIssues(transport=github_transport)
        drive = DriveClient(transport=drive_transport)
        manifest = run(args.nexus_id, github, drive, args.out, extract_fn=extract_fn)
    except (ExtractError, GitHubError, DriveError, ArchiveError, ValueError) as error:
        print(f"取檔失敗：{error}", file=sys.stderr)
        return 1
    print(f"已取檔 Nexus {manifest['nexus_id']} file_id {manifest['file_id']}（Issue #{manifest['issue']}），"
          f"{len(manifest['files'])} 個檔，MD5 {manifest['md5']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
