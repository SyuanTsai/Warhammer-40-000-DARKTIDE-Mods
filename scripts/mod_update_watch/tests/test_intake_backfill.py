import io
import shutil
import unittest
import zipfile
from urllib.parse import urlsplit

BASH = shutil.which("bash")

from scripts.mod_update_watch.tests import test_intake
from scripts.mod_update_watch.handoff import build_received_marker, parse_received_markers
from scripts.mod_update_orchestrate.discover import latest_receipt, matches_issue


class BackfillTests(unittest.TestCase):
    setUp = test_intake.IntakeTests.setUp
    response = staticmethod(test_intake.IntakeTests.response)
    file = test_intake.IntakeTests.file
    folder = test_intake.IntakeTests.folder
    drive = test_intake.IntakeTests.drive
    nexus = test_intake.IntakeTests.nexus
    invoke = test_intake.IntakeTests.invoke

    def github(self, method, url, headers, data):
        if method == "GET" and urlsplit(url).path.endswith("/comments"):
            return self.response(200, self.comments)
        return test_intake.IntakeTests.github(self, method, url, headers, data)

    def prepare(self):
        self.comments = []
        self.issue_list[0].update(state="open", body="<!-- mod-update-watch:nexus_id=42 -->\n<!-- mod-update-watch:latest_file_id=12 -->")
        self.folder("dir-42", "42", "processed")
        self.file(parent="dir-42")

    def run_backfill(self, *args):
        return self.invoke("--backfill-nexus-id", "42", *args)

    # Scenario: Given a unique eligible archived file, when backfilled, then its receipt is consumable.
    # Purpose: Protect the handoff contract and ensure no file is moved.
    def test_UnitT01_success(self):
        self.prepare()
        status, _ = self.run_backfill()
        self.assertEqual(status, 0)
        body = self.github_writes[0][2]["body"]
        self.assertIn("補登：檔案已在已處理/42", body)
        receipt = latest_receipt([{"body": body, "user": {"login": "github-actions[bot]"}}], 42)
        self.assertIsNotNone(receipt)
        self.assertTrue(matches_issue(self.issue_list[0], receipt, "update"))
        self.assertEqual(len(parse_received_markers(body)), 1)
        self.assertFalse(self.moves)

    # Scenario: Given missing or duplicate update issues, when backfilling, then no comment is written.
    # Purpose: Enforce B1 issue uniqueness.
    def test_UnitT02_issue_uniqueness(self):
        for count in (0, 2):
            with self.subTest(count=count):
                self.setUp()
                self.prepare()
                self.issue_list = self.issue_list * count
                _, report = self.run_backfill()
                self.assertIn("B1", report)
                self.assertFalse(self.github_writes)
                self.assertFalse(self.moves)

    # Scenario: Given a prior receipt for the Drive or Nexus file, when backfilling, then it is rejected.
    # Purpose: Prevent both forms of duplicate receipt.
    def test_UnitT03_existing_receipt(self):
        for drive_id, file_id in (("archive", 99), ("other", 12)):
            with self.subTest(drive_id=drive_id):
                self.setUp()
                self.prepare()
                marker = build_received_marker(42, file_id, drive_id, "a" * 32, "MAIN", "1.0")
                self.comments = [{"body": marker}]
                _, report = self.run_backfill()
                self.assertIn("B2", report)
                self.assertFalse(self.github_writes)

    # Scenario: Given zero or two latest-file matches, when backfilling, then it is rejected.
    # Purpose: Require exactly one candidate under B3.
    def test_UnitT04_candidate_count(self):
        for count in (0, 2):
            with self.subTest(count=count):
                self.setUp()
                self.prepare()
                if count == 0:
                    self.folders["dir-42"].clear()
                else:
                    self.file("second", parent="dir-42")
                _, report = self.run_backfill()
                self.assertIn("B3", report)
                self.assertFalse(self.github_writes)

    # Scenario: Given altered downloaded bytes, when backfilling, then no receipt is written.
    # Purpose: Enforce the B4 digest check.
    def test_UnitT05_digest_mismatch(self):
        self.prepare()
        self.media["archive"] += b"changed"
        _, report = self.run_backfill()
        self.assertIn("B4", report)
        self.assertFalse(self.github_writes)

    # Scenario: Given another MOD or a non-main file, when backfilling, then no receipt is written.
    # Purpose: Enforce B5 identity and category.
    def test_UnitT06_wrong_nexus_identity(self):
        for field, value in (("mod_id", 99), ("category_id", 2)):
            with self.subTest(field=field):
                self.setUp()
                self.prepare()
                (self.match["mod"] if field == "mod_id" else self.match["file_details"])[field] = value
                _, report = self.run_backfill()
                self.assertIn("B5", report)
                self.assertFalse(self.github_writes)

    # Scenario: Given an eligible file and dry run, when backfilling, then the intended comment is reported only.
    # Purpose: Preserve B7 write protection.
    def test_UnitT07_dry_run(self):
        self.prepare()
        _, report = self.run_backfill("--dry-run")
        self.assertIn("補登：檔案已在已處理/42", report)
        self.assertFalse(self.github_writes)
        self.assertFalse(self.moves)

    # Scenario: Given the original deterministic intake fixture, when no backfill is requested, then all output is unchanged.
    # Purpose: Preserve B8 output, comments and move ordering.
    def test_UnitT08_original_golden(self):
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w") as archive:
            archive.writestr(zipfile.ZipInfo("Sample/info.json", (2020, 1, 1, 0, 0, 0)), '{"version": "1.9"}')
        self.archive = buffer.getvalue()
        self.file()
        self.comments = []
        status, report = self.invoke()
        expected = ("# MOD drive intake\n\n- 處理數：1\n- Nexus 正式版數：1\n- 作者 hotfix數：0\n- 無法辨識數：0\n- Nexus API 呼叫次數：1\n\n## 處理結果\n\n- Sample-42-1.zip｜搬到 已處理/42，留言 Issue #7\n\n## 無法辨識清單\n\n- 無\n\n## 錯誤\n\n- 無\n\n## Nexus 額度\n\n- X-RL-Daily-Limit：未知\n- X-RL-Daily-Remaining：未知\n- X-RL-Daily-Reset：未知\n- X-RL-Hourly-Limit：未知\n- X-RL-Hourly-Remaining：24\n- X-RL-Hourly-Reset：未知\n")
        body = "已收到 Nexus 原檔：Sample-42-1.zip（MD5 8cbbd91b299a1a9aa7735b06d44f86de，file_id 12，版本 1.0，類別 主檔）；已移到「已處理/42」\n\nNexus 檔案名稱：Nexus Sample\n\n<!-- mod-drive-intake:received v=1 nexus_id=42 file_id=12 drive_file_id=archive md5=8cbbd91b299a1a9aa7735b06d44f86de category=MAIN version=1.0 filename=Sample-42-1.zip sha256=59c92f6e72f2cb27ffc2820795c388d78ebd265757e46c348ccbf8617b49a5c6 -->"
        self.assertEqual((status, report, self.summary.read_text(encoding="utf-8")), (0, expected, expected))
        self.assertEqual(self.github_writes, [("POST", "/repos/owner/repo/issues/7/comments", {"body": body})])
        self.assertEqual(self.moves, [("archive", "dir-42", "upload")])


    # Scenario: Given an invalid archive, when backfilling, then no move or comment occurs.
    # Purpose: Keep every backfill failure read-only.
    def test_UnitT09_corrupt_archive_is_not_moved(self):
        self.prepare()
        self.folders["dir-42"].clear()
        self.file(parent="dir-42", data=b"invalid archive")
        _, report = self.run_backfill()
        self.assertFalse(self.moves)
        self.assertFalse(self.github_writes)
        self.assertIn("B6", report)

    # Scenario: Given a scheduled run or an empty manual input, when the workflow builds arguments, then backfill is omitted.
    # Purpose: Protect B8 manual opt-in at the workflow boundary.
    def test_UnitT10_workflow_requires_manual_nonempty_input(self):
        import subprocess
        from pathlib import Path
        workflow = (Path(__file__).resolve().parents[3] / ".github/workflows/mod-drive-intake.yml").read_text(encoding="utf-8")
        self.assertIn("backfill_nexus_id:", workflow)
        self.assertIn("GITHUB_EVENT_NAME", workflow)
        self.assertIn("INTAKE_BACKFILL_NEXUS_ID", workflow)
        self.assertIn('--backfill-nexus-id', workflow)
        self.assertRegex(workflow, r'\[\[ "\$GITHUB_EVENT_NAME" == "workflow_dispatch" && -n "\$INTAKE_BACKFILL_NEXUS_ID" \]\]')


    # Scenario: Given an existing receipt in the issue body, when backfilling, then it is rejected.
    # Purpose: Apply B2 to every issue marker, including the issue description.
    def test_UnitT11_receipt_in_issue_body(self):
        self.prepare()
        self.issue_list[0]["body"] += "\n" + build_received_marker(42, 12, "other", "a" * 32, "MAIN", "1")
        _, report = self.run_backfill()
        self.assertIn("B2", report)
        self.assertFalse(self.github_writes)

    # Scenario: Given multiple nexus markers in one issue, when backfilling, then it is rejected.
    # Purpose: Require an unambiguous B1 issue target.
    def test_UnitT12_ambiguous_issue_markers(self):
        self.prepare()
        self.issue_list[0]["body"] += "\n<!-- mod-update-watch:nexus_id=99 -->"
        _, report = self.run_backfill()
        self.assertIn("B1", report)
        self.assertFalse(self.github_writes)

    # Scenario: Given an invalid generated receipt, when backfilling, then no comment is written.
    # Purpose: Report the failed B6 marker validation.
    def test_UnitT13_invalid_receipt(self):
        from unittest.mock import patch
        self.prepare()
        with patch("scripts.mod_update_watch.intake.build_received_marker", side_effect=ValueError("invalid")):
            _, report = self.run_backfill()
        self.assertIn("B6", report)
        self.assertFalse(self.github_writes)
        self.assertFalse(self.moves)

    # Scenario: Given scheduled, empty manual, and populated manual events, when arguments are built, only the last enables backfill.
    # Purpose: Exercise the workflow shell condition for B8.
    def test_UnitT14_workflow_event_arguments(self):
        import os
        import shutil
        import subprocess
        from pathlib import Path
        bash = BASH
        if not bash:
            self.skipTest("bash unavailable")
        workflow = (Path(__file__).resolve().parents[3] / ".github/workflows/mod-drive-intake.yml").read_text(encoding="utf-8")
        script = workflow.split("          args=()", 1)[1].split("          python -m scripts.mod_update_watch.intake", 1)[0]
        script = "args=()\n" + "\n".join(line[10:] for line in script.splitlines()) + '\nif (( ${#args[@]} )); then printf "%s\\n" "${args[@]}"; fi'
        for event, value, expected in (("schedule", "42", ""), ("workflow_dispatch", "", ""),
                                       ("workflow_dispatch", "42", "--backfill-nexus-id\n42\n")):
            with self.subTest(event=event, value=value):
                env = dict(os.environ, GITHUB_EVENT_NAME=event, INTAKE_BACKFILL_NEXUS_ID=value, INTAKE_DRY_RUN="false")
                result = subprocess.run([bash, "-c", script], env=env, capture_output=True, text=True, check=True)
                self.assertEqual(result.stdout, expected)
