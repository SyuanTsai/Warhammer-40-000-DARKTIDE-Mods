"""Write an integrity receipt for a prebuilt managed LuaJIT executable."""

import argparse
import datetime
import hashlib
import json
import os
from pathlib import Path
import subprocess


def write_receipt(tool_root, commit, expected_version, run=subprocess.run):
    """Validate the installed executable and atomically write its install receipt."""
    tool_root = Path(tool_root)
    executable = tool_root / "luajit" / commit / "luajit"
    if not executable.is_file() or executable.is_symlink():
        raise ValueError(f"Managed LuaJIT executable is missing or is a symlink: {executable}")

    completed = run([str(executable), "-v"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                    text=True, check=False)
    output = completed.stdout or ""
    version = output.splitlines()[0].strip() if output.splitlines() else ""
    if completed.returncode != 0 or not version.startswith(expected_version):
        raise ValueError(f"Expected LuaJIT version prefix {expected_version!r}, got {version!r}.")

    receipt = {
        "luajit": {
            "commit": commit,
            "version": version,
            "sha256": hashlib.sha256(executable.read_bytes()).hexdigest(),
            "installedAtUtc": datetime.datetime.now(datetime.timezone.utc).isoformat().replace("+00:00", "Z"),
        }
    }
    receipt_path = tool_root / "install-receipt.json"
    temporary_path = tool_root / f"install-receipt.{os.getpid()}.tmp"
    try:
        temporary_path.write_text(json.dumps(receipt, indent=2) + "\n", encoding="utf-8")
        os.replace(temporary_path, receipt_path)
    finally:
        temporary_path.unlink(missing_ok=True)
    return receipt_path


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tool-root", required=True)
    parser.add_argument("--commit", required=True)
    parser.add_argument("--expected-version", required=True)
    arguments = parser.parse_args(argv)
    receipt_path = write_receipt(arguments.tool_root, arguments.commit, arguments.expected_version)
    print(f"Published managed LuaJIT and receipt: {receipt_path}")


if __name__ == "__main__":
    main()
