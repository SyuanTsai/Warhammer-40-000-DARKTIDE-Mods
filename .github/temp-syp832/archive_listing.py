import os, re, sys, tempfile
from pathlib import Path
from scripts.mod_update_watch.drive import DriveClient
from scripts.mod_update_watch.safe_extract import extract, DEFAULT_LIMITS
drive = DriveClient()
for file_id in sys.argv[1:]:
    work = Path(tempfile.mkdtemp())
    drive.download(file_id, work / "a", DEFAULT_LIMITS.max_archive_bytes)
    extract(work / "a", work / "x")
    root = work / "x"
    files = sorted(p for p in root.rglob("*") if p.is_file())
    for path in files:
        print("ENTRY", file_id, path.relative_to(root).as_posix(), path.stat().st_size)
    wanted = [p for p in files if p.name.lower().endswith("_localization.lua") or p.suffix.lower() == ".mod"]
    text = "\n".join(p.read_text(encoding="utf-8", errors="replace") for p in wanted)
    names = set(re.findall(r"(?:require|dofile|io_dofile)\s*\(?\s*[\"']([^\"']+)[\"']", text))
    for p in files:
        rel = p.relative_to(root).as_posix()
        if any(rel.endswith(n.split("/")[-1] + ".lua") for n in names):
            wanted.append(p)
    for p in dict.fromkeys(wanted):
        print(f"===BEGIN {file_id} {p.relative_to(root).as_posix()}")
        for n, line in enumerate(p.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
            print(f"L{n:04d}| {line}")
        print(f"===END {file_id}")
