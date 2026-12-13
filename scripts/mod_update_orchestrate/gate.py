"""限制更新 PR 的 Git 變動範圍。"""

from pathlib import PurePosixPath

from scripts.mod_update_watch.safe_extract import UnsafeArchive, _path_parts

from .tree import TreeError, is_localization

_ARCHIVES = {".zip", ".7z", ".rar", ".tar", ".gz", ".tgz", ".xz", ".bz2"}
_ARTIFACTS = {"localization-workset.json", "new.lua", "merged.lua", "state.json",
              "summary.json", "summary.md"}


class GateError(TreeError):
    pass


def validate_paths(paths, mod_path, hash_path):
    for path in paths:
        try:
            parts = _path_parts(path, allow_directory_entry=False)
        except UnsafeArchive:
            raise GateError(f"Gate 拒絕不安全路徑：{path!r}") from None
        if path in {"README.md", hash_path}:
            continue
        leaf = PurePosixPath(parts[-1])
        if (not path.startswith(mod_path + "/") or leaf.suffix.casefold() in _ARCHIVES
                or leaf.name.casefold() in _ARTIFACTS):
            raise GateError(f"Gate 拒絕路徑：{path!r}")


def validate_git(git, base_oid, mod_path, hash_path, *, rename_from=None):
    changed = git("diff", "--name-only", "--no-renames", "-z", base_oid, "--").split("\0")
    untracked = git("ls-files", "-z", "--others", "--exclude-standard").split("\0")
    validate_candidate_paths(filter(None, changed + untracked), mod_path, hash_path, rename_from=rename_from)


def validate_candidate_paths(paths, mod_path, hash_path, *, rename_from=None):
    """A rename admits only OLD deletions and the one load-order record as extras."""
    from .tree import MODS
    for path in paths:
        if rename_from and path == (MODS / "mod_load_order.txt").as_posix():
            continue
        if rename_from and path.startswith(rename_from + "/"):
            validate_paths([path], rename_from, hash_path)
            continue
        validate_paths([path], mod_path, hash_path)


def validate_upstream(paths, mod_path):
    if not paths:
        raise ValueError("Gate 拒絕空白的上游 MOD")
    validate_paths(paths, mod_path, None)
    if not all(path.startswith(mod_path + "/") for path in paths):
        raise ValueError("Gate 限制第一個提交只能新增 MOD 目錄")


def validate_private(paths, mod_path, hash_path, *, mark, localization):
    validate_paths(paths, mod_path, hash_path)
    allowed = {"README.md", hash_path} if mark else set()
    if localization and is_localization(localization):
        allowed.add(f"{mod_path}/{localization}")
    if set(paths) - allowed:
        raise ValueError("Gate 拒絕私人修正 PR 包含標記與指定本地化檔以外的路徑")
