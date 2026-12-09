import argparse
import hashlib
import io
import json
import os
import re
import stat
import tempfile
import unittest
import zipfile
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest.mock import patch

from scripts.mod_update_watch import extract as ex
from scripts.mod_update_watch.handoff import build_received_marker

ROOT = Path(__file__).resolve().parents[3]
WORKFLOW = ROOT / ".github" / "workflows" / "mod-drive-intake.yml"
DRIVE_ID = "1RNSlA1KjeZfybVdVLi5K_PakEdDIYr-E"


def archive_bytes(entries):
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as archive:
        for name, data in entries:
            info = zipfile.ZipInfo(name, (2026, 1, 1, 0, 0, 0))
            info.create_system = 3
            info.external_attr = (stat.S_IFREG | 0o644) << 16
            archive.writestr(info, data)
    return buffer.getvalue()


GOOD = archive_bytes([("ClearSmoke/ClearSmoke.mod", b"return {}\n"),
                      ("ClearSmoke/scripts/mods/ClearSmoke/ClearSmoke_localization.lua", b"return { a = { en = \"A\" } }\n")])
GOOD_MD5 = hashlib.md5(GOOD).hexdigest()


def receipt(file_id=10455, md5=GOOD_MD5, nexus_id=517, drive=DRIVE_ID):
    return build_received_marker(nexus_id, file_id, drive, md5, "MAIN", "1.6", filename="clear_smoke.zip")


class FakeGitHub:
    def __init__(self, issues, comments):
        self.issues, self.comment_map, self.calls = issues, comments, []

    def issues_for(self, nexus_id):
        self.calls.append(("issues", nexus_id))
        return self.issues

    def comments(self, number):
        self.calls.append(("comments", number))
        return self.comment_map.get(number, [])


class FakeDrive:
    def __init__(self, data):
        self.data, self.calls = data, []

    def download(self, file_id, path, max_bytes):
        self.calls.append(file_id)
        Path(path).write_bytes(self.data)


def issue(number=487, state="open", file_id="10455", nexus_id=517):
    return {"number": number, "state": state,
            "body": f"<!-- mod-update-watch:nexus_id={nexus_id} -->\n<!-- mod-update-watch:latest_file_id={file_id} -->"}


def bot(body):
    return {"user": {"login": "github-actions[bot]"}, "body": body}


class ExtractTests(unittest.TestCase):
    def setUp(self):
        self.out = Path(self.enterContext(tempfile.TemporaryDirectory())) / "out"

    def run_extract(self, issues=None, comments=None, data=GOOD, nexus_id=517):
        github = FakeGitHub(issues if issues is not None else [issue()],
                            comments if comments is not None else {487: [bot(receipt())]})
        drive = FakeDrive(data)
        return ex.run(nexus_id, github, drive, self.out), github, drive

    def test_UnitT10_positive_extracts_tree_and_manifest(self):
        manifest, github, drive = self.run_extract()
        self.assertEqual(drive.calls, [DRIVE_ID])
        self.assertEqual((manifest["nexus_id"], manifest["issue"], manifest["file_id"], manifest["md5"]),
                         (517, 487, 10455, GOOD_MD5))
        self.assertEqual(manifest["archive_size_bytes"], len(GOOD))
        self.assertEqual(manifest["archive_sha256"], hashlib.sha256(GOOD).hexdigest())
        paths = [item["path"] for item in manifest["files"]]
        self.assertEqual(paths, ["ClearSmoke/ClearSmoke.mod",
                                 "ClearSmoke/scripts/mods/ClearSmoke/ClearSmoke_localization.lua"])
        for item in manifest["files"]:
            data = (self.out / "files" / item["path"]).read_bytes()
            self.assertEqual(item["sha256"], hashlib.sha256(data).hexdigest())
        self.assertEqual(json.loads((self.out / "manifest.json").read_text(encoding="utf-8")), manifest)

    def test_UnitT20_uses_latest_file_id_receipt_not_newest_marker(self):
        other = archive_bytes([("Other/Other.mod", b"x")])
        comments = {487: [bot(receipt()), bot(receipt(file_id=99999, md5=hashlib.md5(other).hexdigest(),
                                                      drive="1OtherDriveIdOtherDriveIdOther"))]}
        manifest, _, drive = self.run_extract(comments=comments)
        self.assertEqual((manifest["file_id"], drive.calls), (10455, [DRIVE_ID]))

    def test_UnitT21_latest_matching_receipt_wins(self):
        comments = {487: [bot(receipt(drive="1OlderDriveIdOlderDriveIdOlder")), bot(receipt())]}
        _, _, drive = self.run_extract(comments=comments)
        self.assertEqual(drive.calls, [DRIVE_ID])

    def test_UnitT30_md5_mismatch_blocks_and_writes_nothing(self):
        with self.assertRaisesRegex(ex.ExtractError, "MD5"):
            self.run_extract(data=GOOD + b"x")
        self.assertFalse((self.out / "files").exists())
        self.assertFalse((self.out / "manifest.json").exists())

    def test_UnitT31_no_matching_receipt_blocks(self):
        with self.assertRaisesRegex(ex.ExtractError, "收件紀錄"):
            self.run_extract(comments={487: [bot(receipt(file_id=1))]})

    def test_UnitT32_non_bot_receipt_is_ignored(self):
        with self.assertRaisesRegex(ex.ExtractError, "收件紀錄"):
            self.run_extract(comments={487: [{"user": {"login": "someone"}, "body": receipt()}]})

    def test_UnitT33_other_nexus_receipt_is_ignored(self):
        with self.assertRaisesRegex(ex.ExtractError, "收件紀錄"):
            self.run_extract(comments={487: [bot(receipt(nexus_id=518))]})

    def test_UnitT34_unknown_latest_file_id_blocks(self):
        with self.assertRaisesRegex(ex.ExtractError, "latest_file_id"):
            self.run_extract(issues=[issue(file_id="unknown")])

    def test_UnitT35_no_issue_blocks(self):
        with self.assertRaisesRegex(ex.ExtractError, "Issue"):
            self.run_extract(issues=[])

    def test_UnitT36_two_open_issues_block(self):
        with self.assertRaisesRegex(ex.ExtractError, "多張"):
            self.run_extract(issues=[issue(), issue(number=488)])

    def test_UnitT37_open_issue_preferred_over_closed(self):
        comments = {487: [bot(receipt())], 400: [bot(receipt(drive="1ClosedDriveIdClosedDriveIdClo"))]}
        manifest, _, drive = self.run_extract(issues=[issue(number=400, state="closed"), issue()], comments=comments)
        self.assertEqual((manifest["issue"], drive.calls), (487, [DRIVE_ID]))

    def test_UnitT38_closed_issue_used_when_none_open(self):
        manifest, _, _ = self.run_extract(issues=[issue(state="closed")])
        self.assertEqual(manifest["issue"], 487)

    def test_UnitT40_traversal_archive_is_rejected(self):
        bad = archive_bytes([("../evil.lua", b"x")])
        comments = {487: [bot(receipt(md5=hashlib.md5(bad).hexdigest()))]}
        with self.assertRaises(ex.ArchiveError):
            self.run_extract(data=bad, comments=comments)
        self.assertFalse((self.out.parent / "evil.lua").exists())
        self.assertFalse((self.out / "manifest.json").exists())

    def test_UnitT41_symlink_archive_is_rejected(self):
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w") as archive:
            info = zipfile.ZipInfo("Mod/link")
            info.create_system = 3
            info.external_attr = (stat.S_IFLNK | 0o777) << 16
            archive.writestr(info, "/etc/passwd")
        bad = buffer.getvalue()
        comments = {487: [bot(receipt(md5=hashlib.md5(bad).hexdigest()))]}
        with self.assertRaises(ex.ArchiveError):
            self.run_extract(data=bad, comments=comments)
        self.assertFalse((self.out / "manifest.json").exists())

    def test_UnitT42_non_empty_output_rejected(self):
        self.out.mkdir()
        (self.out / "stale").write_text("x")
        with self.assertRaisesRegex(ex.ExtractError, "輸出目錄"):
            self.run_extract()

    def test_UnitT50_nexus_id_validation(self):
        self.assertEqual(ex.nexus_id_arg("517"), 517)
        for bad in ("0", "0517", "-1", "1.5", "", " 517", "517 ", "５１７", "517\n", "1e3"):
            with self.subTest(bad=bad), self.assertRaises(argparse.ArgumentTypeError):
                ex.nexus_id_arg(bad)

    def test_UnitT51_cli_rejects_bad_id_before_any_client(self):
        with patch.object(ex, "ExtractIssues") as issues, patch.object(ex, "DriveClient") as drive, \
                redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            ex.main(["--nexus-id", "0517", "--out", str(self.out)])
        issues.assert_not_called()
        drive.assert_not_called()

    def test_UnitT52_cli_positive_and_read_only(self):
        github = FakeGitHub([issue()], {487: [bot(receipt())]})
        with patch.object(ex, "ExtractIssues", return_value=github), \
                patch.object(ex, "DriveClient", return_value=FakeDrive(GOOD)), redirect_stdout(io.StringIO()) as out:
            self.assertEqual(ex.main(["--nexus-id", "517", "--out", str(self.out)]), 0)
        self.assertIn("file_id 10455", out.getvalue())
        self.assertEqual({call[0] for call in github.calls}, {"issues", "comments"})
        self.assertFalse(hasattr(ex.ExtractIssues, "comment"))

    def test_UnitT53_cli_failure_returns_one(self):
        github = FakeGitHub([issue()], {487: [bot(receipt())]})
        with patch.object(ex, "ExtractIssues", return_value=github), \
                patch.object(ex, "DriveClient", return_value=FakeDrive(GOOD + b"x")), redirect_stderr(io.StringIO()) as err:
            self.assertEqual(ex.main(["--nexus-id", "517", "--out", str(self.out)]), 1)
        self.assertIn("MD5", err.getvalue())


class WorkflowTests(unittest.TestCase):
    def setUp(self):
        self.text = WORKFLOW.read_text(encoding="utf-8")

    def job(self, name):
        match = re.search(rf"^  {name}:\n(.*?)(?=^  [a-z_-]+:\n|\Z)", self.text, re.MULTILINE | re.DOTALL)
        self.assertIsNotNone(match, name)
        return match[1]

    def test_InterT10_schedule_and_plain_dispatch_still_run_intake_only(self):
        intake = self.job("intake")
        self.assertIn("if: github.event_name != 'workflow_dispatch' || inputs.extract_nexus_id == ''", intake)
        self.assertIn('cron: "41 * * * *"', self.text)
        self.assertIn("python -m scripts.mod_update_watch.intake", intake)
        self.assertNotIn("extract", intake.replace("inputs.extract_nexus_id == ''", ""))

    def test_InterT20_extract_job_is_dispatch_only_and_read_only(self):
        job = self.job("extract")
        self.assertIn("if: github.event_name == 'workflow_dispatch' && inputs.extract_nexus_id != ''", job)
        self.assertIn("issues: read", job)
        self.assertNotIn("issues: write", job)
        self.assertIn("https://www.googleapis.com/auth/drive.readonly", job)
        self.assertNotIn("auth/drive\n", job)
        self.assertIn("python -m scripts.mod_update_watch.extract", job)
        self.assertIn("actions/upload-artifact@v4", job)
        self.assertNotIn("mod_update_watch.intake", job)

    def test_InterT30_shell_validates_extract_id(self):
        job = self.job("extract")
        self.assertIn('[[ ! "$EXTRACT_NEXUS_ID" =~ ^[1-9][0-9]*$ ]]', job)
        self.assertIn("EXTRACT_NEXUS_ID: ${{ inputs.extract_nexus_id }}", job)
        self.assertNotIn("${{ inputs.extract_nexus_id }}\"", job.split("env:")[0])


if __name__ == "__main__":
    unittest.main()
