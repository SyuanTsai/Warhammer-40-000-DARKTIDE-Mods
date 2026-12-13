import io
import shutil
import unittest
import zipfile
from urllib.parse import urlsplit
from unittest.mock import patch

BASH = shutil.which("bash")

from scripts.mod_update_watch.tests import test_intake
from scripts.mod_update_watch.handoff import build_received_marker, parse_received_markers
from scripts.mod_update_watch.issues import AMBIGUOUS_MAIN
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
            entry = zipfile.ZipInfo("Sample/info.json", (2020, 1, 1, 0, 0, 0))
            entry.create_system = 3
            entry.external_attr = 0o100644 << 16
            entry.compress_type = zipfile.ZIP_STORED
            archive.writestr(entry, '{"version": "1.9"}')
        self.archive = buffer.getvalue()
        self.file()
        self.comments = []
        status, report = self.invoke()
        expected = ("# MOD drive intake\n\n- 處理數：1\n- Nexus 正式版數：1\n- 作者 hotfix數：0\n- 無法辨識數：0\n- Nexus API 呼叫次數：1\n\n## 處理結果\n\n- Sample-42-1.zip｜搬到 已處理/42，留言 Issue #7\n\n## 無法辨識清單\n\n- 無\n\n## 錯誤\n\n- 無\n\n## Nexus 額度\n\n- X-RL-Daily-Limit：未知\n- X-RL-Daily-Remaining：未知\n- X-RL-Daily-Reset：未知\n- X-RL-Hourly-Limit：未知\n- X-RL-Hourly-Remaining：24\n- X-RL-Hourly-Reset：未知\n")
        body = "已收到 Nexus 原檔：Sample-42-1.zip（MD5 de3f795aefed1ffad752d176ef065b62，file_id 12，版本 1.0，類別 主檔）；已移到「已處理/42」\n\nNexus 檔案名稱：Nexus Sample\n\n<!-- mod-drive-intake:received v=1 nexus_id=42 file_id=12 drive_file_id=archive md5=de3f795aefed1ffad752d176ef065b62 category=MAIN version=1.0 filename=Sample-42-1.zip sha256=550a5109cfa97e8c25417df417aa04b4f38f1357ed59e90a7deecf31b9f2b9b8 -->"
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

    # Scenario: Given an old file missing from Nexus and a valid target, backfill writes the target receipt.
    # Purpose: A 404 must not prevent selection of a different matching archive.
    def test_UnitT15_skips_nexus_404_and_receives_target(self):
        self.prepare()
        old_digest = self.file("old", "Old.zip", "dir-42", data=self.archive + b"old")
        self.folders["dir-42"].reverse()
        target_digest = self.folders["dir-42"][1]["md5Checksum"]
        self.search_status = lambda attempt: 404 if attempt == 1 else 200

        status, _ = self.run_backfill()

        self.assertEqual(status, 0)
        self.assertEqual(self.nexus_calls, [old_digest, target_digest])
        self.assertEqual(self.media_reads, ["archive"])
        self.assertEqual(len(self.github_writes), 1)
        receipt, = parse_received_markers(self.github_writes[0][2]["body"])
        self.assertEqual((receipt.drive_file_id, receipt.file_id), ("archive", 12))
        self.assertFalse(self.drive_writes)

    # Scenario: Given an ambiguous main marker alongside a matching latest file ID, backfill rejects the issue.
    # Purpose: Respect the same ambiguous main exclusion as discovery.
    def test_UnitT16_rejects_ambiguous_main(self):
        self.prepare()
        self.issue_list[0]["body"] += "\n\n" + AMBIGUOUS_MAIN

        status, report = self.run_backfill()

        self.assertEqual(status, 1)
        self.assertIn("B3", report)
        self.assertFalse(self.github_writes)
        self.assertFalse(self.drive_writes)

    # Scenario: Given one valid MAIN file whose ID differs from the latest marker, backfill rejects it.
    # Purpose: Require the Nexus file ID to match the one requested by the issue.
    def test_UnitT17_rejects_non_latest_file(self):
        self.prepare()
        self.match["file_details"]["file_id"] = 13

        status, report = self.run_backfill()

        self.assertEqual(status, 1)
        self.assertIn("B3", report)
        self.assertFalse(self.github_writes)
        self.assertFalse(self.drive_writes)

    # Scenario: Given a unique open issue and a valid target file, backfill rejects an unregistered MOD.
    # Purpose: Keep the registry requirement independent of issue and file eligibility.
    def test_UnitT18_rejects_unregistered_mod(self):
        self.prepare()

        with patch("scripts.mod_update_watch.intake.load_registry", return_value=([], [])):
            status, report = self.run_backfill()

        self.assertEqual(status, 1)
        self.assertIn("B1", report)
        self.assertFalse(self.github_writes)
        self.assertFalse(self.drive_writes)

    # Scenario: Given a generated receipt that reparses to zero or two markers, backfill stops.
    # Purpose: Require exactly one parsed marker before writing to GitHub.
    def test_UnitT19_rejects_receipt_that_does_not_reparse_once(self):
        for count in (0, 2):
            with self.subTest(count=count):
                self.setUp()
                self.prepare()

                def parse(body):
                    return parse_received_markers(body) * count

                with patch("scripts.mod_update_watch.intake.parse_received_markers", side_effect=parse):
                    status, report = self.run_backfill()

                self.assertEqual(status, 1)
                self.assertIn("B6", report)
                self.assertFalse(self.github_writes)
                self.assertFalse(self.drive_writes)

    # Scenario: Given no processed folder for this MOD, backfill reports B3.
    # Purpose: Handle an empty folder search before accessing the result.
    def test_UnitT20_rejects_missing_processed_folder(self):
        self.prepare()
        self.folders["processed"].clear()

        status, report = self.run_backfill()

        self.assertEqual(status, 1)
        self.assertIn("B3", report)
        self.assertFalse(self.nexus_calls)
        self.assertFalse(self.github_writes)
        self.assertFalse(self.drive_writes)

    # Scenario: Given two processed folders named for this MOD, backfill reports B3.
    # Purpose: Avoid choosing an arbitrary folder even when one contains the target.
    def test_UnitT21_rejects_duplicate_processed_folder(self):
        self.prepare()
        self.folder("duplicate-42", "42", "processed")

        status, report = self.run_backfill()

        self.assertEqual(status, 1)
        self.assertIn("B3", report)
        self.assertFalse(self.nexus_calls)
        self.assertFalse(self.github_writes)
        self.assertFalse(self.drive_writes)

    # Scenario: Given a file with no Drive md5Checksum, backfill reports B4.
    # Purpose: Prevent downloads or Nexus lookups without the Drive digest.
    def test_UnitT22_rejects_missing_drive_digest(self):
        self.prepare()
        del self.folders["dir-42"][0]["md5Checksum"]

        status, report = self.run_backfill()

        self.assertEqual(status, 1)
        self.assertIn("B4", report)
        self.assertFalse(self.nexus_calls)
        self.assertFalse(self.media_reads)
        self.assertFalse(self.github_writes)
        self.assertFalse(self.drive_writes)

    # Scenario: Given a matching file ID among multiple Darktide MD5 hits, backfill reports B5.
    # Purpose: Keep an otherwise eligible receipt from masking an ambiguous response.
    def test_UnitT23_rejects_multiple_darktide_hits(self):
        for other_file_id in (12, 13):
            with self.subTest(other_file_id=other_file_id):
                self.setUp()
                self.prepare()
                self.payload.append({
                    **self.match,
                    "file_details": {**self.match["file_details"], "file_id": other_file_id},
                })

                status, report = self.run_backfill()

                self.assertEqual(status, 1)
                self.assertIn("B5", report)
                self.assertFalse(self.media_reads)
                self.assertFalse(self.github_writes)
                self.assertFalse(self.drive_writes)

    # Scenario: Given a matching MOD and file ID from another game, backfill reports B5.
    # Purpose: Require Darktide identity independently of the numeric IDs.
    def test_UnitT24_rejects_non_darktide_hit(self):
        self.prepare()
        self.match["mod"]["domain_name"] = "other-game"

        status, report = self.run_backfill()

        self.assertEqual(status, 1)
        self.assertIn("B5", report)
        self.assertFalse(self.media_reads)
        self.assertFalse(self.github_writes)
        self.assertFalse(self.drive_writes)

    # Scenario: Given noncanonical IDs or an ASCII positive ID, the CLI rejects or accepts them respectively.
    # Purpose: Enforce the same string format before contacting external services.
    def test_UnitT25_cli_requires_canonical_ascii_nexus_id(self):
        self.prepare()
        for invalid in ("+42", " 42", "42 ", "4_2", "０４２", "0", "042"):
            with self.subTest(value=invalid):
                with self.assertRaises(SystemExit) as error:
                    self.invoke("--backfill-nexus-id", invalid)
                self.assertEqual(error.exception.code, 2)
                self.assertFalse(self.nexus_calls)
                self.assertFalse(self.github_writes)
                self.assertFalse(self.drive_writes)

        status, _ = self.run_backfill()
        self.assertEqual(status, 0)
        self.assertEqual(len(self.github_writes), 1)

    # Scenario: Given manual workflow input, the shell checks its syntax before passing it to intake.
    # Purpose: Require an error annotation and exit before invoking the CLI for malformed input.
    def test_UnitT26_workflow_validates_nexus_id_before_intake(self):
        from pathlib import Path

        workflow = (Path(__file__).resolve().parents[3] / ".github/workflows/mod-drive-intake.yml").read_text(encoding="utf-8")
        self.assertRegex(
            workflow,
            r'if \[\[ ! "\$INTAKE_BACKFILL_NEXUS_ID" =~ \^\[1-9\]\[0-9\]\*\$ \]\]; then\s+'
            r'echo "::error::[^"\n]+"\s+exit 1\s+fi\s+args\+=\(--backfill-nexus-id',
        )

    # Scenario: Given a valid receipt in live or dry-run mode, the summary names the Issue without embedding a marker.
    # Purpose: Keep machine-readable handoff data in the GitHub comment only.
    def test_UnitT27_summary_reports_comment_action_without_marker(self):
        for args, action in (((), "補登留言"), (("--dry-run",), "預計補登留言")):
            with self.subTest(action=action):
                self.setUp()
                self.prepare()

                status, report = self.run_backfill(*args)

                self.assertEqual(status, 0)
                summary = self.summary.read_text(encoding="utf-8")
                self.assertEqual(summary, report)
                self.assertIn(f"- Sample-42-1.zip｜{action} Issue #7", summary.splitlines())
                self.assertNotIn("<!-- mod-drive-intake:received", summary)
                self.assertEqual(len(self.github_writes), 0 if args else 1)

    # Scenario: Given a matching Issue marked as missing its baseline, backfill reports why it is blocked.
    # Purpose: Match discovery and avoid writing a receipt for a target it cannot process.
    def test_UnitT28_rejects_missing_baseline(self):
        from scripts.mod_update_watch.issues import MISSING_BASELINE_MARKER

        self.prepare()
        self.issue_list[0]["body"] += "\n\n" + MISSING_BASELINE_MARKER

        status, report = self.run_backfill()

        self.assertEqual(status, 1)
        self.assertIn("B3：基準不可用", report)
        self.assertFalse(self.nexus_calls)
        self.assertFalse(self.github_writes)
        self.assertFalse(self.drive_writes)
