"""Read the pinned Skill's game-source pin and verify a local game-source checkout.

The Skill pins a small set of Darktide game-source files (repository, commit and
per-file SHA-256). The orchestrator sparse-checks out exactly those files at that
commit and passes the directory to the Skill as -GameSourceRoot. This module is
the MOD-side guard: a root is passed only when every pinned file is present, is
a regular file reached without links or reparse points, and matches its SHA-256.
Otherwise the root is withheld, so executable proofs stay blocked.
"""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import sys


ENVIRONMENT = "DARKTIDE_GAME_SOURCE_ROOT"
REPOSITORY = "Aussiemon/Darktide-Source-Code"
REPOSITORY_URL = f"https://github.com/{REPOSITORY}"
PIN_RELATIVE_PATH = "skills/auto-update-darktide-mod/assets/game-source-pin.json"
_PATH = re.compile(r"\A(?!/)(?!.*(?:^|/)\.{1,2}(?:/|$))[A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+)*\.lua\Z")
_REPARSE_POINT = getattr(stat, "FILE_ATTRIBUTE_REPARSE_POINT", 0x400)


class GameSourceError(ValueError):
    pass


def _unique_members(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise GameSourceError(f"duplicate game-source pin field: {key}")
        result[key] = value
    return result


def load_game_source_pin(skill_root):
    """Return the validated game-source pin shipped by the pinned Skill."""
    path = Path(skill_root) / PIN_RELATIVE_PATH
    try:
        pin = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=_unique_members)
    except (OSError, UnicodeError, json.JSONDecodeError) as error:
        raise GameSourceError("game-source pin is unreadable") from error
    if not isinstance(pin, dict) or pin.get("repository") != REPOSITORY_URL:
        raise GameSourceError("game-source pin repository is not the approved source")
    commit = pin.get("commit")
    if not isinstance(commit, str) or re.fullmatch(r"[0-9a-f]{40}", commit) is None:
        raise GameSourceError("game-source pin commit must be 40 lowercase hexadecimal characters")
    files = pin.get("files")
    if not isinstance(files, dict) or not files:
        raise GameSourceError("game-source pin must list files")
    for name, digest in files.items():
        if _PATH.fullmatch(name) is None:
            raise GameSourceError(f"game-source pin path is invalid: {name!r}")
        if not isinstance(digest, str) or re.fullmatch(r"[0-9a-f]{64}", digest) is None:
            raise GameSourceError(f"game-source pin SHA-256 is invalid: {name}")
    return {"commit": commit, "files": dict(files)}


def _linked(path):
    info = path.lstat()
    return (stat.S_ISLNK(info.st_mode) or path.is_junction()
            or bool(getattr(info, "st_file_attributes", 0) & _REPARSE_POINT))


def verify_game_source_root(root, pin):
    """Return the absolute root when every pinned file is present, unlinked and matching."""
    root = Path(root)
    if not root.is_absolute():
        raise GameSourceError("game-source root must be an absolute path")
    try:
        if not os.path.lexists(root):
            raise GameSourceError("game-source root is not a directory")
        if _linked(root):
            raise GameSourceError("game-source root is a link or reparse point")
        if not root.is_dir():
            raise GameSourceError("game-source root is not a directory")
        for name in sorted(pin["files"]):
            current = root
            for part in name.split("/"):
                current = current / part
                if not os.path.lexists(current):
                    raise GameSourceError(f"game-source file is missing: {name}")
                if _linked(current):
                    raise GameSourceError(f"game-source path is a link or reparse point: {name}")
            if not current.is_file():
                raise GameSourceError(f"game-source file is not a regular file: {name}")
            digest = hashlib.sha256(current.read_bytes()).hexdigest()
            if digest != pin["files"][name]:
                raise GameSourceError(f"game-source SHA-256 mismatch: {name}")
    except OSError as error:
        raise GameSourceError("game-source root is unreadable") from error
    return os.path.normpath(str(root))


def resolve_game_source_root(skill_root, environ=os.environ):
    """Return (root, reason). root is None when unset or when verification fails."""
    value = (environ.get(ENVIRONMENT) or "").strip()
    if not value:
        return None, None
    try:
        return verify_game_source_root(value, load_game_source_pin(skill_root)), None
    except GameSourceError as error:
        return None, str(error)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--skill-root", required=True, help="pinned Skill checkout")
    args = parser.parse_args(argv)
    try:
        pin = load_game_source_pin(args.skill_root)
    except GameSourceError as error:
        print(f"::error::{error}", file=sys.stderr)
        return 1
    print(f"repository={REPOSITORY}")
    print(f"commit={pin['commit']}")
    print("paths<<GAME_SOURCE_PATHS")
    for name in sorted(pin["files"]):
        print("/" + name)
    print("GAME_SOURCE_PATHS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
