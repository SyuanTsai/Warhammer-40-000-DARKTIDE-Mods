"""TEMPORARY (SYP-832 assisted translation): read-only candidate export.

Reuses the orchestrate building blocks (receipt, download, base archive, three-way
merge, README/.hash values) and writes everything an assisted-translation PR needs
into OUT/<nexus_id>/. Never writes to GitHub or Drive. Removed before merge.
Args: <nexus_id>:<issue>:<mode> ... where mode is update|rename|removed:<git-rev-of-old-tree>.
"""
import dataclasses
import json
import os
import shutil
import sys
import tempfile
import traceback
from datetime import datetime
from functools import partial
from pathlib import Path
from types import SimpleNamespace

from scripts.mod_update_watch.drive import DriveClient
from scripts.mod_update_watch.registry import TAIPEI, _read_hash
from scripts.mod_update_orchestrate.base import find_base, folder_id
from scripts.mod_update_orchestrate.discover import latest_receipt
from scripts.mod_update_orchestrate.github import GitHub
from scripts.mod_update_orchestrate.merge import merge_tree, private_changes
from scripts.mod_update_orchestrate.pr import run_git
from scripts.mod_update_orchestrate.process import download, registry_mod
from scripts.mod_update_orchestrate.records import updates
from scripts.mod_update_orchestrate.tree import MODS, is_localization, locate_mod, read_repo_tree, read_tree
from scripts.mod_update_watch.safe_extract import extract

ROOT = Path.cwd()
OUT = Path(os.environ["OUT"])
PROCESSED = os.environ["GDRIVE_PROCESSED_FOLDER_ID"]


git = partial(run_git, ROOT)


def dump(tree, target):
    for rel, data in tree.items():
        path = target / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data if isinstance(data, bytes) else data.encode("utf-8"))


def export(github, drive, nexus_id, number, mode):
    out = OUT / str(nexus_id)
    out.mkdir(parents=True, exist_ok=True)
    issue, comments = github.issue(number), github.comments(number)
    receipt = latest_receipt(comments, nexus_id)
    if not receipt:
        raise ValueError("no receipt")
    head = git("rev-parse", "HEAD").strip()
    kind, _, old_rev = mode.partition(":")
    mod = registry_mod(ROOT, nexus_id) if kind != "removed" else None
    with tempfile.TemporaryDirectory() as work:
        workspace = Path(work)
        archive = download(drive, receipt, workspace, skipped_paths=[])
        extracted = locate_mod(workspace / "new", mod.directory if kind == "update" else None)
        new_tree = read_tree(extracted, include_localization=True)
        old_dir = mod.directory if mod else extracted.name
        mod_path = (MODS / old_dir).as_posix()
        hash_name = (mod.hash_file if mod and mod.hash_file else old_dir + ".hash")
        hash_path = ROOT / ".hash" / hash_name
        hash_fields = _read_hash(hash_path) if hash_path.exists() else {}
        ours = read_repo_tree(git, old_rev or head, mod_path)
        base = None
        if kind != "removed":
            base_archive = find_base(drive, PROCESSED, nexus_id, hash_fields.get("sha256"), workspace,
                                     exclude=receipt.drive_file_id, preferred_md5=hash_fields.get("drive_intake_md5"))
            if base_archive:
                extract(base_archive, workspace / "base")
                base = read_tree(locate_mod(workspace / "base", old_dir))
                dump(base, out / "base_tree")
        non_local = {p: v for p, v in new_tree.items() if not is_localization(p)}
        ours_non_local = {p: v for p, v in ours.items() if not is_localization(p)}
        if kind == "update":
            merged, conflicts = merge_tree(ours_non_local, base, non_local, workspace, repo=ours)
            private_files = private_changes(base, ours_non_local) if base is not None else []
        else:
            merged, conflicts, private_files = non_local, [], []
        dump(merged, out / "merged")
        dump({p: v for p, v in new_tree.items() if is_localization(p)}, out / "new_loc")
        dump({p: v for p, v in ours.items() if is_localization(p)}, out / "ours_loc")
        dump(new_tree, out / "new_tree")
        dump(ours, out / "ours_tree")
        filename = receipt.filename
        if not filename:
            folder = folder_id(drive, PROCESSED, str(nexus_id))
            filename = next((i.get("name") for i in drive.list_children(folder)
                             if i.get("id") == receipt.drive_file_id), "") if folder else ""
        received = (datetime.fromisoformat(receipt.received_at).astimezone(TAIPEI)
                    if receipt.received_at else datetime.now(TAIPEI))
        values = updates(receipt, issue, mod or SimpleNamespace(nexus_id=nexus_id), filename, archive,
                         received.date().isoformat(), route="update", previous=hash_fields)
        meta = {
            "nexus_id": nexus_id, "issue": number, "mode": mode, "head": head,
            "old_directory": old_dir, "new_directory": extracted.name,
            "mod_name": mod.name if mod else None, "baseline_version": getattr(mod, "baseline_version", None),
            "hash_name": hash_name, "hash_fields": hash_fields, "values": values,
            "conflicts": [str(c) for c in conflicts], "private_files": [str(p) for p in private_files],
            "base_found": base is not None, "receipt": {k: str(v) for k, v in dataclasses.asdict(receipt).items()},
            "localization_new": sorted(p for p in new_tree if is_localization(p)),
            "localization_ours": sorted(p for p in ours if is_localization(p)),
        }
        (out / "meta.json").write_text(json.dumps(meta, ensure_ascii=False, indent=2), encoding="utf-8")
        print("EXPORTED", nexus_id, json.dumps({k: meta[k] for k in ("old_directory", "new_directory", "base_found",
                                                                       "conflicts", "private_files")}, ensure_ascii=False))


def main():
    github, drive = GitHub(), DriveClient()
    failed = False
    for spec in sys.argv[1:]:
        nexus_id, number, mode = spec.split(":", 2)
        try:
            export(github, drive, int(nexus_id), int(number), mode)
        except Exception:
            failed = True
            print("FAILED", spec)
            traceback.print_exc()
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
