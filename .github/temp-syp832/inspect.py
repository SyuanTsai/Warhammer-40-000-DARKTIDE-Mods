import json, os, sys, tempfile
from pathlib import Path
from scripts.mod_update_watch.drive import DriveClient
from scripts.mod_update_watch.safe_extract import extract, DEFAULT_LIMITS
drive = DriveClient()
processed = os.environ["GDRIVE_PROCESSED_FOLDER_ID"]
names = {"517", "336", "657", "1226"}
for child in drive.list_children(processed):
    if child.get("name") in names and child.get("mimeType", "").endswith("folder"):
        for item in drive.list_children(child["id"]):
            print("PROCESSED", child["name"], json.dumps({k: item.get(k) for k in ("id", "name", "md5Checksum", "size", "createdTime", "modifiedTime")}, ensure_ascii=False))
for file_id in sys.argv[1:]:
    work = Path(tempfile.mkdtemp())
    drive.download(file_id, work / "a", DEFAULT_LIMITS.max_archive_bytes)
    extract(work / "a", work / "x")
    for path in sorted((work / "x").rglob("*")):
        print("ENTRY", file_id, path.relative_to(work / "x").as_posix() + ("/" if path.is_dir() else ""), path.stat().st_size if path.is_file() else "")
