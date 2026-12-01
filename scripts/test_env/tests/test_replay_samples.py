import argparse
import hashlib
import json
import os
import struct
import subprocess
import sys
import tempfile
import time
import unittest
import zipfile
import zlib
from collections import Counter
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import MagicMock, Mock, patch

from scripts.test_env import replay_samples


BLOCKING_FIXTURES = (
    Path(__file__).parents[2] / "mod_update_orchestrate" / "tests" / "fixtures" / "syp743"
)


class ReplaySampleTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))

    def _sample(self, *, expected_sha256=None, formal_paths=False):
        sample = self.root / "loadout-monitor"
        archive = sample / "new" / "new.zip"
        archive.parent.mkdir(parents=True)
        with zipfile.ZipFile(archive, "w") as bundle:
            bundle.writestr("LoadoutMonitor/LoadoutMonitor.mod", "return {}")
            bundle.writestr(
                "LoadoutMonitor/scripts/mods/LoadoutMonitor/LoadoutMonitor_localization.lua",
                'return { changed = { en = "Changed" } }\n',
            )
        old = sample / "old" / "old.zip"
        old.parent.mkdir(parents=True)
        with zipfile.ZipFile(old, "w") as bundle:
            bundle.writestr("LoadoutMonitor/LoadoutMonitor.mod", "return {}")
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        old_digest = hashlib.sha256(old.read_bytes()).hexdigest()
        manifest = {
            "mod": "Loadout Monitor", "slug": "loadout-monitor", "version": "2.0",
            "nexus_mod_id": 160, "main_file_id": 999, "issue": 743,
            "new": {"file": "new/new.zip" if formal_paths else "new.zip",
                    "sha256": expected_sha256 or digest},
            "old": {"file": "old/old.zip" if formal_paths else "old.zip",
                    "version": "1.9.6", "sha256": old_digest},
            "gaps": [],
        }
        (sample / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
        return sample

    @staticmethod
    def _ready_document(units=None):
        return {
            "status": "ready", "units": units or [],
            "translationBinding": {"rulesSha256": "rules", "glossarySha256": "glossary"},
        }

    @staticmethod
    def _rar4_stored(name, content):
        def header(body):
            return struct.pack("<H", zlib.crc32(body) & 0xffff) + body

        encoded_name = name.encode("utf-8")
        main = struct.pack("<BHHHI", 0x73, 0, 13, 0, 0)
        file_body = struct.pack(
            "<BHHIIBIIBBHI", 0x74, 0x8000, 32 + len(encoded_name),
            len(content), len(content), 2, zlib.crc32(content) & 0xffffffff,
            0, 20, 0x30, len(encoded_name), 0x20,
        ) + encoded_name
        end = struct.pack("<BHH", 0x7b, 0, 7)
        return b"Rar!\x1a\x07\x00" + header(main) + header(file_body) + content + header(end)

    @staticmethod
    def _tar_verbose(kind="-", size=0):
        permissions = "rwxr-xr-x" if kind == "d" else "rw-r--r--"
        return f"{kind}{permissions} 1 owner group {size} Jan 01 00:00 entry\n".encode("ascii")

    # Scenario: Given the formal manifest stores paths relative to the sample directory.
    # Purpose: Both formal new/foo.zip and legacy foo.zip forms resolve inside their group.
    def test_UnitT05_archive_path_accepts_formal_and_legacy_manifest_formats(self):
        formal = self._sample(formal_paths=True)
        manifest = json.loads((formal / "manifest.json").read_text(encoding="utf-8"))

        self.assertEqual(replay_samples._archive_path(formal, manifest, "new"), formal / "new" / "new.zip")
        manifest["new"]["file"] = "new.zip"
        self.assertEqual(replay_samples._archive_path(formal, manifest, "new"), formal / "new" / "new.zip")

    # Scenario: Given traversal, absolute, and symlink archive paths in a sample manifest.
    # Purpose: Archive resolution cannot escape the declared NEW/OLD group directory.
    def test_UnitT06_archive_path_rejects_group_escape(self):
        sample = self._sample(formal_paths=True)
        manifest = json.loads((sample / "manifest.json").read_text(encoding="utf-8"))
        old_archive = sample / "old" / "old.zip"
        invalid_names = ["../old/old.zip", "new/../old/old.zip", str(old_archive.resolve())]
        for name in invalid_names:
            with self.subTest(name=name):
                manifest["new"]["file"] = name
                with self.assertRaises(ValueError):
                    replay_samples._archive_path(sample, manifest, "new")

        link = sample / "new" / "escaped.zip"
        try:
            link.symlink_to(old_archive)
        except OSError:
            original_resolve = Path.resolve

            def resolve_symlink(path, *args, **kwargs):
                if path == link:
                    return old_archive.resolve()
                return original_resolve(path, *args, **kwargs)

            manifest["new"]["file"] = "escaped.zip"
            with patch.object(Path, "resolve", resolve_symlink), self.assertRaises(ValueError):
                replay_samples._archive_path(sample, manifest, "new")
            return
        manifest["new"]["file"] = "escaped.zip"
        with self.assertRaises(ValueError):
            replay_samples._archive_path(sample, manifest, "new")

    # Scenario: Given copying changes archive bytes before extraction.
    # Purpose: Integrity is checked on the isolated copy and the Skill never executes.
    def test_UnitT08_copied_archive_sha256_mismatch_is_rejected(self):
        sample = self._sample()
        runner = Mock()
        real_copy = replay_samples.shutil.copy2

        def corrupt_copy(source, destination):
            copied = real_copy(source, destination)
            if Path(destination).parent.name == "new":
                Path(destination).write_bytes(b"corrupted after copy")
            return copied

        with patch.object(replay_samples.shutil, "copy2", side_effect=corrupt_copy):
            repo = self.root / "repo"
            repo.mkdir()
            result = replay_samples.replay_sample(
                sample, repo, self.root / "skill", "skill-head",
                workspace=self.root / "work-copy-mismatch",
                workset_runner=runner,
            )

        self.assertEqual(result["pr_path"], "error")
        self.assertIn("SHA256", result["error"])
        runner.assert_not_called()

    # Scenario: Given a sample whose NEW archive does not match its receipt, when replay starts.
    # Purpose: Integrity failure must be isolated to that MOD and the Skill must never execute.
    def test_UnitT10_sha256_mismatch_records_error_without_running_skill(self):
        sample = self._sample(expected_sha256="0" * 64)
        runner = Mock()
        repo = self.root / "repo"
        repo.mkdir()

        result = replay_samples.replay_sample(
            sample, repo, self.root / "skill", "skill-head",
            workspace=self.root / "work-sha-mismatch", workset_runner=runner,
        )

        self.assertEqual(result["classification"], "error")
        self.assertIn("SHA256", result["error"])
        self.assertFalse(result["would_create_pr"])
        runner.assert_not_called()

    # Scenario: Given a formally shaped OLD sample whose SHA differs from repo HEAD's .hash.
    # Purpose: Repo HEAD remains the translation baseline and workset generation continues.
    def test_UnitT12_old_archive_mismatch_records_repo_baseline_and_still_runs(self):
        sample = self._sample(formal_paths=True)
        runner = Mock(return_value=({"status": "ready"}, self._ready_document()))

        result = replay_samples.replay_sample(
            sample, replay_samples.ROOT, self.root / "skill", "skill-head",
            workspace=self.root / "work-old-mismatch", workset_runner=runner,
        )

        runner.assert_called_once()
        self.assertFalse(result["old_matches_repo_baseline"])
        self.assertTrue(result["repo_baseline_sha256"])
        self.assertTrue(result["repo_baseline_version"])
        self.assertEqual(result["pr_path"], "pr-ready")

    # Scenario: Given valid synthetic NEW/OLD ZIPs and a blocked fake Skill JSON response.
    # Purpose: The replay extracts both receipts and reports the Skill reason without third-party data.
    def test_UnitT15_fake_skill_json_is_summarized_for_a_fake_sample(self):
        sample = self._sample()

        def fake_skill(_loc, _new_tree):
            return {"status": "blocked"}, {
                "status": "blocked",
                "units": [{
                    "unitId": "changed-1", "key": "changed", "action": "BLOCKED",
                    "blockedReason": "unsupported_generated_localization_call",
                }],
                "new": {"coverage": {"blockedReasons": [
                    "unsupported_generated_localization_call: changed",
                ]}},
            }

        result = replay_samples.replay_sample(
            sample, replay_samples.ROOT, self.root / "skill", "skill-head",
            workspace=self.root / "work", workset_runner=fake_skill,
        )

        self.assertEqual(result["status"], "blocked")
        self.assertEqual(result["classification"], "technical-block")
        self.assertEqual(
            result["classification_basis"], "scripts/mod_update_orchestrate/blocking.py"
        )
        self.assertEqual(result["blocking"]["kind"], "technical")
        self.assertEqual(result["blocked_count"], 1)
        self.assertEqual(result["inputs"]["extraction_methods"], {"new": "zip", "old": "zip"})
        self.assertEqual(result["affected_keys"]["items"], [
            "changed（unsupported_generated_localization_call）",
        ])

    # Scenario: Given a contract-v1 result that requires a human decision.
    # Purpose: The replay result exposes B's headline, structured reason, and decision item.
    def test_UnitT15a_human_block_includes_decision_and_reason_structure(self):
        sample = self._sample()
        response = {
            "status": "blocked", "blockingContract": "localization-blockers-v1",
            "outcome": "needs-human-decision", "blockers": [{
                "code": "ambiguous_owner", "detailCode": "two_candidates",
                "scope": "unit", "side": "new", "key": "changed", "expression": None,
                "stage": "classification", "missingEvidence": "owner proof",
                "humanDecision": {"required": True, "decision": "選擇擁有者"},
            }], "humanDecisions": [],
        }
        result = replay_samples.replay_sample(
            sample, replay_samples.ROOT, self.root / "skill", "skill-head",
            workspace=self.root / "work-human",
            workset_runner=Mock(return_value=(response, {"status": "blocked", "units": []})),
        )

        self.assertEqual(result["classification"], "needs-human")
        self.assertEqual(result["required_decisions"], ["選擇擁有者"])
        self.assertEqual(result["blocking"]["reasons"][0]["code"], "ambiguous_owner")
        self.assertEqual(result["blocking"]["reasons"][0]["stage"], "classification")
        self.assertIn("待人判斷", result["blocking"]["headline"])
        self.assertEqual(result["inputs"]["extraction_methods"], {"new": "zip", "old": "zip"})

    # Scenario: Given conflicting or incomplete ready workset output.
    # Purpose: Replay enforces the same response, units, and translation-binding gates as P3.
    def test_UnitT16_ready_workset_requires_consistent_status_units_and_binding(self):
        sample = self._sample()
        cases = {
            "status mismatch": ({"status": "blocked"}, self._ready_document()),
            "missing workset": ({"status": "ready"}, {}),
            "missing units": ({"status": "ready"}, {
                "status": "ready",
                "translationBinding": {"rulesSha256": "rules", "glossarySha256": "glossary"},
            }),
            "missing binding": ({"status": "ready"}, {"status": "ready", "units": []}),
            "missing glossary": ({"status": "ready"}, {
                "status": "ready", "units": [],
                "translationBinding": {"rulesSha256": "rules"},
            }),
        }
        for index, (name, workset) in enumerate(cases.items()):
            with self.subTest(case=name):
                runner = Mock(return_value=workset)
                result = replay_samples.replay_sample(
                    sample, replay_samples.ROOT, self.root / "skill", "skill-head",
                    workspace=self.root / f"work-invalid-{index}", workset_runner=runner,
                )
                self.assertEqual(result["pr_path"], "error")
                self.assertFalse(result["would_create_pr"])
                self.assertIn("ValueError", result["error"])

    # Scenario: Given a contract-v1 outcome excluded from both ready and blocked admission.
    # Purpose: Replay fails like P3 instead of falling back to the legacy blocked status.
    def test_UnitT16a_contract_v1_automation_excluded_is_error(self):
        sample = self._sample()
        response = {
            "status": "blocked", "blockingContract": "localization-blockers-v1",
            "outcome": "automation-excluded", "blockers": [], "humanDecisions": [],
        }
        result = replay_samples.replay_sample(
            sample, replay_samples.ROOT, self.root / "skill", "skill-head",
            workspace=self.root / "work-excluded",
            workset_runner=Mock(return_value=(response, {"status": "blocked", "units": []})),
        )

        self.assertEqual(result["status"], "error")
        self.assertEqual(result["classification"], "error")
        self.assertIn("contract-v1", result["error"])

    # Scenario: Given missing/empty contract outcomes and a contradictory document status.
    # Purpose: Admission follows B's non-empty outcome rule and never trusts document status alone.
    def test_UnitT16b_invalid_response_cannot_inherit_document_status(self):
        for response, document in (
                ({}, {"status": "ready"}),
                ({}, {"status": "blocked"}),
                ({"blockingContract": "localization-blockers-v1", "outcome": "",
                  "status": "blocked"}, {"status": "ready"})):
            with self.subTest(response=response, document=document), self.assertRaises(ValueError):
                replay_samples._validate_workset(response, document)

    # Scenario: Given a B-ready response whose workset already contains a BLOCKED action.
    # Purpose: Replay follows P3 and stops on the preblocked unit before translation or PR.
    def test_UnitT16c_ready_response_with_preblocked_unit_needs_human(self):
        sample = self._sample()
        document = self._ready_document([{"key": "changed", "action": "BLOCKED"}])
        result = replay_samples.replay_sample(
            sample, replay_samples.ROOT, self.root / "skill", "skill-head",
            workspace=self.root / "work-preblocked",
            workset_runner=Mock(return_value=({"status": "ready"}, document)),
        )
        self.assertEqual(result["pr_path"], "needs-human")
        self.assertFalse(result["would_create_pr"])

    # Scenario: Given workset units containing NONE and every actual Schema 15 action.
    # Purpose: Affected keys exclude non-change actions while retaining real impacts.
    def test_UnitT18_affected_keys_exclude_none_action(self):
        units = [
            {"key": "same", "action": "NONE"},
            {"key": "translate", "action": "AI_REQUIRED", "reviewStatus": "pending"},
            {"key": "blocked", "action": "BLOCKED", "blockedReason": "unknown_term"},
            {"key": "restore", "action": "RESTORE_OLD_ZH_TW"},
            {"key": "removed", "action": "ACCEPT_REMOVAL"},
        ]

        total, blocked, pending, _reasons, affected = replay_samples._workset_facts(
            {}, {"units": units}
        )

        self.assertEqual((total, blocked, pending), (5, 1, 1))
        self.assertFalse(any("same" in item for item in affected))
        self.assertEqual(len(affected), 4)

    # Scenario: Given a blocked contract with empty units and unrelated coverage diagnostics.
    # Purpose: Counts and grouped reasons come only from B's structured Block result.
    def test_UnitT19_workset_facts_uses_b_block_with_empty_units(self):
        response = {
            "status": "blocked", "counts": {"blocked": 3}, "unitCount": 7,
            "reason": "old: mixed_io_dofile_loader; key: opaque_call_sequence_changed",
        }
        document = {
            "units": [],
            "old": {"coverage": {"blockedReasons": ["must_not_be_counted"]}},
        }
        total, blocked, _pending, reasons, _affected = replay_samples._workset_facts(
            response, document
        )
        self.assertEqual((total, blocked), (7, 3))
        self.assertEqual(reasons, ["mixed_io_dofile_loader", "opaque_call_sequence_changed"])

    # Scenario: Given all four SYP-743 blocking fixtures.
    # Purpose: Replay counts and reason groups exactly match work-line B.
    def test_UnitT19a_fixture_counts_and_reasons_match_b(self):
        expected = {
            "loadout-monitor-160-issue445.json": (3, 266),
            "numeric-ui-14-issue313.json": (2, 157),
            "markers-447-issue448.json": (27, 716),
            "uptime-898-issue441.json": (30, 74),
        }
        for name, counts in expected.items():
            with self.subTest(fixture=name):
                response = json.loads((BLOCKING_FIXTURES / name).read_text(encoding="utf-8-sig"))
                block = replay_samples.classify_workset_result(response)
                total, blocked, _pending, reasons, _affected = replay_samples._workset_facts(
                    response, {"units": []}
                )
                expected_reasons = [
                    f"{reason.code}/{reason.detail_code}"
                    if reason.detail_code else (reason.code or "未分類")
                    for reason in block.reasons
                ]
                self.assertEqual((blocked, total), counts)
                self.assertEqual(Counter(reasons), Counter(expected_reasons))

    # Scenario: Given the real Uptime fixture and a contract-v1 human decision.
    # Purpose: Replay delegates technical/human classification and evidence to work-line B.
    def test_UnitT20_uses_blocking_classifier_for_technical_and_human_results(self):
        uptime = json.loads(
            (BLOCKING_FIXTURES / "uptime-898-issue441.json").read_text(encoding="utf-8-sig")
        )
        self.assertEqual(replay_samples.determine_pr_path(uptime), "technical-block")
        uptime_block = replay_samples.classify_workset_result(uptime)
        self.assertEqual(uptime_block.kind, "technical")
        self.assertIsNone(uptime_block.decision)
        self.assertTrue(any(reason.code == "opaque_call_sequence_changed"
                            for reason in uptime_block.reasons))

        human = {
            "status": "blocked", "blockingContract": "localization-blockers-v1",
            "outcome": "needs-human-decision", "blockers": [{
                "code": "ambiguous_owner", "detailCode": "two_candidates",
                "scope": "unit", "side": "new", "key": "loc_key",
                "expression": None, "stage": "unit-classification",
                "missingEvidence": "owner proof",
                "humanDecision": {"required": True, "decision": "選擇擁有者"},
            }], "humanDecisions": [{"required": True, "decision": "確認候選"}],
        }
        block = replay_samples.classify_workset_result(human)
        details = replay_samples._blocking_details(block)
        self.assertEqual(replay_samples.determine_pr_path(human), "needs-human")
        self.assertEqual(details["decision"], "確認候選；選擇擁有者")
        self.assertEqual(details["reasons"][0]["detail_code"], "two_candidates")
        self.assertEqual(details["reasons"][0]["missing_evidence"], "owner proof")
        self.assertEqual(details["headline"], replay_samples.headline(block))

    # Scenario: Given a B-ready result with and without pending translation.
    # Purpose: Replay retains only its own pr-ready/needs-translation simulation after B admission.
    def test_UnitT21_ready_result_keeps_replay_pr_paths(self):
        ready = {"status": "ready"}
        self.assertEqual(replay_samples.determine_pr_path(ready), "pr-ready")
        self.assertEqual(replay_samples.determine_pr_path(ready, pending_ai_count=1),
                         "needs-translation")
        self.assertEqual(replay_samples.determine_pr_path(ready, preblocked_count=1),
                         "needs-human")
        self.assertEqual(replay_samples.determine_pr_path({"status": "error"}), "error")

    # Scenario: Given ready, blocked, and failed worksets, when publication eligibility is simulated.
    # Purpose: Only the same unblocked P3 precondition may claim it can proceed toward a PR.
    def test_UnitT30_would_create_pr_requires_ready_unblocked_workset(self):
        self.assertTrue(replay_samples.can_reach_pr({"status": "ready"}))
        self.assertFalse(replay_samples.can_reach_pr({"status": "blocked"}))
        self.assertFalse(replay_samples.can_reach_pr({"status": "ready"}, error="failed"))
        self.assertFalse(replay_samples.can_reach_pr(
            {"status": "ready"}, pending_ai_count=1
        ))
        self.assertFalse(replay_samples.can_reach_pr(
            {"status": "ready"}, preblocked_count=1
        ))

    # Scenario: Given one replay result with affected keys and reasons, when Markdown is rendered.
    # Purpose: The local artifact remains a concise per-MOD acceptance table.
    def test_UnitT40_results_markdown_contains_per_mod_table(self):
        markdown = replay_samples.render_markdown({
            "schema_version": 1,
            "results": [{
                "mod": "Loadout Monitor", "version": "2.0", "skill_version": "abc",
                "status": "blocked", "item_total": 3, "blocked_count": 2,
                "pending_ai_required_count": 1,
                "reason_counts": {"mixed_io_dofile_loader": 2},
                "affected_keys": {"items": ["one", "two"], "total": 2},
                "repo_baseline_version": "1.9.6", "repo_baseline_sha256": "a" * 64,
                "old_matches_repo_baseline": False,
                "pr_path": "technical-block", "would_create_pr": False,
                "classification": "technical-block",
                "inputs": {"extraction_methods": {"new": "7z", "old": "tar"}},
                "required_decisions": ["確認擁有者"],
                "blocking": {
                    "headline": "技術驗證阻擋（B）",
                    "reason_summary": ["- mixed_io_dofile_loader（2）：old、new"],
                    "reasons": [{"code": "mixed_io_dofile_loader", "text": "完整原因"}],
                },
                "duration_seconds": 1.25, "error": None,
            }],
        })

        self.assertIn("| MOD／版本 | Skill 版本 |", markdown)
        self.assertIn("Loadout Monitor 2.0", markdown)
        self.assertIn("mixed_io_dofile_loader × 2", markdown)
        self.assertIn("one、two（共 2）", markdown)
        self.assertIn("1.9.6 / " + "a" * 64 + " / 不相符", markdown)
        self.assertIn('{"new":"7z","old":"tar"}', markdown)
        self.assertIn("技術驗證阻擋（B）", markdown)
        self.assertIn("確認擁有者", markdown)
        self.assertIn("mixed_io_dofile_loader（2）：old、new", markdown)
        self.assertNotIn("完整原因", markdown)

    # Scenario: Given a ready workset with pending AI_REQUIRED translation.
    # Purpose: Markdown says pending translation and never claims a PR would be created.
    def test_UnitT45_needs_translation_renders_pending_in_markdown(self):
        markdown = replay_samples.render_markdown({"results": [{
            "mod": "Loadout Monitor", "skill_version": "abc+dirty(123456789abc)",
            "status": "ready", "item_total": 1, "blocked_count": 0,
            "pending_ai_required_count": 1, "reason_counts": {},
            "affected_keys": {"items": ["one"], "total": 1},
            "pr_path": "needs-translation", "would_create_pr": None,
            "classification": "needs-translation", "duration_seconds": 0, "error": None,
        }]})

        self.assertIn("待翻譯", markdown)
        self.assertNotIn("| true | needs-translation", markdown)

    # Scenario: Given old and current JSON results for the same slug, when comparison is requested.
    # Purpose: The report exposes old behavior beside the corrected determination.
    def test_UnitT50_compare_renders_ab_table(self):
        before = {"results": [{
            "slug": "loadout-monitor", "mod": "Loadout Monitor", "status": "blocked",
            "blocked_count": 3, "classification": "needs-human", "would_create_pr": False,
        }]}
        after = {"results": [{
            "slug": "loadout-monitor", "mod": "Loadout Monitor", "status": "ready",
            "blocked_count": 0, "classification": "needs-translation",
            "pr_path": "needs-translation", "would_create_pr": None,
        }, {
            "slug": "numeric-ui", "mod": "Numeric UI", "status": "ready",
            "blocked_count": 0, "classification": "pr-ready", "would_create_pr": True,
        }]}

        markdown = replay_samples.render_markdown(after, compare=before)

        self.assertIn("A/B 對照", markdown)
        self.assertIn("blocked / 3 / needs-human", markdown)
        self.assertIn("ready / 0 / needs-translation", markdown)
        self.assertIn("false → 待翻譯", markdown)
        self.assertIn("— → true", markdown)
        self.assertIn("| — | ready / 0 / pr-ready |", markdown)

    # Scenario: Given both Skill selectors, when CLI arguments are parsed.
    # Purpose: A replay must bind to exactly one explicit Skill source.
    def test_UnitT60_skill_ref_and_path_are_mutually_exclusive(self):
        with self.assertRaises(SystemExit):
            replay_samples.parse_args(["--skill-ref", "a" * 40, "--skill-path", str(self.root)])

    # Scenario: Given default, malformed, mismatched, and dirty cached Skill references.
    # Purpose: resolve_skill accepts only the exact clean 40-hex commit selected for replay.
    def test_UnitT65_skill_ref_validates_default_sha_cache_head_and_cleanliness(self):
        reference = "a" * 40
        cache_root = self.root / "cache"
        cache = cache_root / reference
        cache.mkdir(parents=True)

        def clean_git(*args, **_kwargs):
            return reference if args[:2] == ("rev-parse", "HEAD") else ""

        with patch.object(replay_samples, "SKILL_SHA", reference), \
                patch.object(replay_samples, "_cache_root", return_value=cache_root), \
                patch.object(replay_samples, "_git", side_effect=clean_git):
            path, identity = replay_samples.resolve_skill()
        self.assertEqual(path, cache.resolve())
        self.assertEqual(identity["ref"], reference)

        for malformed in ("abc123", "g" * 40):
            with self.subTest(malformed=malformed), self.assertRaises(ValueError):
                replay_samples.resolve_skill(skill_ref=malformed)

        with patch.object(replay_samples, "_cache_root", return_value=cache_root), \
                patch.object(replay_samples, "_git", side_effect=lambda *args, **_kwargs:
                             "b" * 40 if args[:2] == ("rev-parse", "HEAD") else ""):
            with self.assertRaisesRegex(ValueError, "HEAD"):
                replay_samples.resolve_skill(skill_ref=reference)

        with patch.object(replay_samples, "_cache_root", return_value=cache_root), \
                patch.object(replay_samples, "_git", side_effect=lambda *args, **_kwargs:
                             reference if args[:2] == ("rev-parse", "HEAD") else " M dirty"):
            with self.assertRaises(ValueError):
                replay_samples.resolve_skill(skill_ref=reference)

    # Scenario: Given a localization tree, when the real workset adapter is invoked.
    # Purpose: It stages NEW Lua and calls New-LocalizationWorkset with P3-equivalent arguments.
    def test_UnitT68_invoke_workset_stages_new_lua_and_uses_p3_parameters(self):
        run = self.root / "run"
        loc = SimpleNamespace(
            stage=run / "stage", artifacts=run / "review-artifacts",
            workset=run / "review-artifacts" / "localization-workset.json",
            root=self.root / "repo", base_oid="base", mod_path="mods/Foo",
            source_id="nexus-1", powershell=Mock(), relative=None,
        )
        relative = "scripts/mods/Foo/Foo_localization.lua"
        payload = b'return { key = { en = "new" } }\n'
        document = self._ready_document()

        def invoke(*_args):
            loc.workset.write_text(json.dumps(document), encoding="utf-8")
            return {"status": "ready"}

        loc.powershell.side_effect = invoke
        response, actual = replay_samples._invoke_workset(loc, {relative: payload})

        self.assertEqual(response, {"status": "ready"})
        self.assertEqual(actual, document)
        self.assertEqual((loc.stage / relative).read_bytes(), payload)
        self.assertEqual((loc.artifacts / "new.lua").read_bytes(), payload)
        loc.powershell.assert_called_once_with(
            "New-LocalizationWorkset", "-RepositoryRoot", loc.root, "-BaseOid", loc.base_oid,
            "-ModRelativePath", loc.mod_path, "-StagingModPath", loc.stage,
            "-OutputPath", loc.workset, "-SourceId", loc.source_id,
            "-TranslationMode", "update",
        )

    # Scenario: Given a local Skill checkout with tracked and untracked changes.
    # Purpose: Results bind the dirty checkout to a deterministic controlled-content hash.
    def test_UnitT70_skill_path_records_dirty_content_hash(self):
        skill = self.root / "skill"
        skill.mkdir()
        subprocess.run(["git", "init", "-q"], cwd=skill, check=True)
        subprocess.run(["git", "config", "user.email", "test@example.invalid"], cwd=skill, check=True)
        subprocess.run(["git", "config", "user.name", "Replay Test"], cwd=skill, check=True)
        tracked = skill / "tracked.txt"
        tracked.write_text("base\n", encoding="utf-8")
        subprocess.run(["git", "add", "tracked.txt"], cwd=skill, check=True)
        subprocess.run(["git", "commit", "-q", "-m", "base"], cwd=skill, check=True)
        tracked.write_text("changed\n", encoding="utf-8")
        (skill / "untracked.txt").write_text("one\n", encoding="utf-8")

        _path, first = replay_samples.resolve_skill(skill_path=skill)
        (skill / "untracked.txt").write_text("two\n", encoding="utf-8")
        _path, second = replay_samples.resolve_skill(skill_path=skill)

        self.assertTrue(first["dirty"])
        self.assertRegex(first["display"], rf"^{first['head_sha']}\+dirty\([0-9a-f]{{12}}\)$")
        self.assertNotEqual(first["dirty_content_sha256"], second["dirty_content_sha256"])

    # Scenario: Given any hidden worker-controlled output, workspace, or sample path is in ROOT.
    # Purpose: Fixed-repository validation rejects every case without writing a result.
    def test_UnitT80_worker_rejects_repo_internal_paths_without_writing(self):
        internal = replay_samples.ROOT / "scripts" / "test_env"
        external_result = self.root / "worker-result.json"
        cases = {
            "worker result": {"result": internal / "worker-forbidden.json"},
            "sample": {"sample": internal},
            "workspace": {"workspace": internal},
            "artifact output": {"artifact_output": internal / "worker-artifacts"},
        }
        for expected, changes in cases.items():
            with self.subTest(path=expected):
                result_path = changes.get("result", external_result)
                if result_path.exists():
                    result_path.unlink()
                payload = {
                    "root": str(replay_samples.ROOT), "sample": str(self.root / "sample"),
                    "workspace": str(self.root / "workspace"), "skill": str(self.root / "skill"),
                    "skill_version": "head", "artifact_output": str(self.root / "artifacts"),
                    "run_directory": str(replay_samples.ROOT / ".p3-localization-test-worker"),
                }
                payload.update({key: str(value) for key, value in changes.items() if key != "result"})
                request = self.root / f"request-{expected.replace(' ', '-')}.json"
                request.write_text(json.dumps(payload), encoding="utf-8")
                args = argparse.Namespace(worker_request=request, worker_result=result_path)

                with self.assertRaisesRegex(ValueError, expected):
                    replay_samples._worker(args)

                self.assertFalse(result_path.exists())

    # Scenario: Given a successful workset replay using the P3 run convention.
    # Purpose: The run lives directly under repo root, then only the workset and NEW hash survive.
    def test_UnitT82_p3_run_is_cleaned_and_workset_is_retained_without_new_lua(self):
        sample = self._sample()
        output = self.root / "out" / "loadout-monitor"
        observed = {}
        new_lua = b'third-party localization\n'

        def fake_skill(loc, _new_tree):
            observed["run"] = loc.run
            self.assertEqual(loc.run.parent, replay_samples.ROOT)
            self.assertTrue(loc.run.name.startswith(replay_samples.RUN_PREFIX))
            loc.artifacts.mkdir(parents=True)
            document = self._ready_document()
            loc.workset.write_text(json.dumps(document), encoding="utf-8")
            (loc.artifacts / "new.lua").write_bytes(new_lua)
            return {"status": "ready"}, document

        result = replay_samples.replay_sample(
            sample, replay_samples.ROOT, self.root / "skill", "skill-head",
            workspace=self.root / "work-success", artifact_output=output,
            workset_runner=fake_skill,
        )

        self.assertEqual(result["classification"], "pr-ready")
        self.assertFalse(observed["run"].exists())
        self.assertTrue((output / "localization-workset.json").is_file())
        self.assertFalse(any(output.rglob("new.lua")))
        self.assertEqual(result["artifacts"]["new_lua_sha256"], hashlib.sha256(new_lua).hexdigest())

    # Scenario: Given workset generation raises after creating its run artifacts.
    # Purpose: The replay still preserves evidence and removes its exact P3 run in finally.
    def test_UnitT84_exception_cleans_the_recorded_p3_run(self):
        sample = self._sample()
        observed = {}

        def failing_skill(loc, _new_tree):
            observed["run"] = loc.run
            loc.artifacts.mkdir(parents=True)
            loc.workset.write_text('{"status":"error"}\n', encoding="utf-8")
            (loc.artifacts / "new.lua").write_text("private NEW", encoding="utf-8")
            raise RuntimeError("synthetic workset failure")

        output = self.root / "out-exception" / "loadout-monitor"
        result = replay_samples.replay_sample(
            sample, replay_samples.ROOT, self.root / "skill", "skill-head",
            workspace=self.root / "work-exception", artifact_output=output,
            workset_runner=failing_skill,
        )

        self.assertIn("synthetic workset failure", result["error"])
        self.assertFalse(observed["run"].exists())
        self.assertTrue((output / "localization-workset.json").is_file())
        self.assertFalse(any(output.rglob("new.lua")))

    # Scenario: Given a POSIX worker exceeds its per-MOD deadline.
    # Purpose: The worker session is killed and reaped before timeout handling continues.
    def test_UnitT85_posix_timeout_kills_process_group_and_waits(self):
        command = [sys.executable, "-c", "pass"]
        events = []
        proc = MagicMock(pid=4321)
        proc.__enter__.return_value = proc
        effects = [
            subprocess.TimeoutExpired(command, 0.01),
            0,
        ]

        def kill_group(pid, sig):
            events.append(("killpg", pid, sig))

        def wait(*args, **kwargs):
            events.append(("wait", args, kwargs))
            result = effects.pop(0)
            if isinstance(result, BaseException):
                raise result
            return result

        proc.wait.side_effect = wait
        with patch.object(replay_samples, "IS_WINDOWS", False), \
                patch.object(replay_samples.subprocess, "Popen", return_value=proc) as popen, \
                patch.object(replay_samples.os, "killpg", side_effect=kill_group, create=True):
            with self.assertRaises(subprocess.TimeoutExpired):
                replay_samples._run_worker(command, cwd=self.root, timeout=0.01)

        self.assertEqual(events[0][0], "wait")
        self.assertEqual(events[1], ("killpg", 4321, replay_samples.SIGKILL))
        self.assertEqual(events[2][0], "wait")
        self.assertEqual(popen.call_args.kwargs["start_new_session"], True)

    # Scenario: Given Ctrl+C interrupts a POSIX worker wait.
    # Purpose: BaseException handling kills and reaps the process group before re-raising.
    def test_UnitT85a_keyboard_interrupt_kills_process_group_and_waits(self):
        command = [sys.executable, "-c", "pass"]
        proc = MagicMock(pid=4322)
        proc.__enter__.return_value = proc
        proc.wait.side_effect = [KeyboardInterrupt(), 0]

        with patch.object(replay_samples, "IS_WINDOWS", False), \
                patch.object(replay_samples.subprocess, "Popen", return_value=proc), \
                patch.object(replay_samples.os, "killpg", create=True) as killpg, \
                self.assertRaises(KeyboardInterrupt):
            replay_samples._run_worker(command, cwd=self.root, timeout=1)

        killpg.assert_called_once_with(4322, replay_samples.SIGKILL)
        self.assertEqual(proc.wait.call_count, 2)

    # Scenario: Given POSIX process-group termination is denied.
    # Purpose: The worker is still killed and reaped, with the degraded cleanup reported.
    def test_UnitT85b_killpg_oserror_falls_back_to_worker_kill(self):
        proc = Mock(pid=4323)
        proc.wait.return_value = 0

        with patch.object(replay_samples, "IS_WINDOWS", False), \
                patch.object(
                    replay_samples.os, "killpg", side_effect=PermissionError("denied"), create=True,
                ):
            warning = replay_samples._terminate_worker_tree(proc)

        proc.kill.assert_called_once_with()
        proc.wait.assert_called_once_with()
        self.assertIn("PermissionError", warning)

    # Scenario: Given a Windows worker exceeds its per-MOD deadline.
    # Purpose: taskkill terminates its tree and wait reaps it before the run directory is cleaned.
    def test_UnitT86_timeout_cleans_parent_recorded_p3_run(self):
        samples = self.root / "samples"
        samples.mkdir()
        out = self.root / "timeout-out"
        observed = {}
        events = []
        proc = MagicMock(pid=2468)
        proc.__enter__.return_value = proc
        wait_count = 0

        def start_worker(command, **kwargs):
            request = Path(command[command.index("--worker-request") + 1])
            payload = json.loads(request.read_text(encoding="utf-8"))
            observed["run"] = Path(payload["run_directory"])
            self.assertTrue(observed["run"].is_dir())
            observed["popen_kwargs"] = kwargs
            return proc

        def wait(*_args, **_kwargs):
            nonlocal wait_count
            wait_count += 1
            events.append("wait-timeout" if wait_count == 1 else "wait-reap")
            if wait_count == 1:
                raise subprocess.TimeoutExpired("worker", 0.01)
            return 1

        def taskkill(command, **_kwargs):
            events.append("taskkill")
            self.assertEqual(command, ["taskkill.exe", "/T", "/F", "/PID", "2468"])
            self.assertEqual(_kwargs["timeout"], replay_samples.TASKKILL_TIMEOUT_SECONDS)
            return subprocess.CompletedProcess(command, 0)

        original_cleanup = replay_samples._cleanup_run_directory

        def cleanup(*args, **kwargs):
            events.append("cleanup")
            return original_cleanup(*args, **kwargs)

        proc.wait.side_effect = wait
        proc.poll.return_value = None

        identity = {"head_sha": "a" * 40, "display": "a" * 40}
        with patch.object(replay_samples, "resolve_skill", return_value=(self.root / "skill", identity)), \
                patch.object(replay_samples, "IS_WINDOWS", True), \
                patch.object(replay_samples.subprocess, "Popen", side_effect=start_worker), \
                patch.object(replay_samples.shutil, "which", return_value="taskkill.exe"), \
                patch.object(replay_samples.subprocess, "run", side_effect=taskkill), \
                patch.object(replay_samples, "_cleanup_run_directory", side_effect=cleanup):
            exit_code = replay_samples.main([
                "--samples-root", str(samples), "--only", "loadout-monitor",
                "--out", str(out), "--timeout-minutes", "0.001",
            ])

        self.assertEqual(exit_code, 1)
        self.assertFalse(observed["run"].exists())
        self.assertEqual(events, ["wait-timeout", "taskkill", "wait-reap", "cleanup"])
        self.assertEqual(
            observed["popen_kwargs"]["creationflags"],
            replay_samples.CREATE_NEW_PROCESS_GROUP,
        )
        report = json.loads((out / "results.json").read_text(encoding="utf-8"))
        self.assertIn("TimeoutError", report["results"][0]["error"])

    # Scenario: Given taskkill is unavailable on a timed-out Windows worker.
    # Purpose: The fallback kills and reaps the worker while carrying a warning to timeout handling.
    def test_UnitT86a_missing_taskkill_falls_back_with_warning(self):
        command = [sys.executable, "-c", "pass"]
        proc = MagicMock(pid=1357)
        proc.__enter__.return_value = proc
        proc.wait.side_effect = [subprocess.TimeoutExpired(command, 0.01), 0]
        with patch.object(replay_samples, "IS_WINDOWS", True), \
                patch.object(replay_samples.subprocess, "Popen", return_value=proc), \
                patch.object(replay_samples.shutil, "which", return_value=None), \
                self.assertRaises(subprocess.TimeoutExpired) as raised:
            replay_samples._run_worker(command, cwd=self.root, timeout=0.01)

        proc.kill.assert_called_once_with()
        self.assertEqual(proc.wait.call_count, 2)
        self.assertIn("找不到 taskkill", raised.exception.termination_warning)

    # Scenario: Given taskkill cannot be started for a timed-out Windows worker.
    # Purpose: OSError falls back to killing and reaping the worker without hiding the timeout.
    def test_UnitT86b_taskkill_oserror_falls_back_with_warning(self):
        command = [sys.executable, "-c", "pass"]
        proc = MagicMock(pid=1358)
        proc.__enter__.return_value = proc
        proc.wait.side_effect = [subprocess.TimeoutExpired(command, 0.01), 0]

        with patch.object(replay_samples, "IS_WINDOWS", True), \
                patch.object(replay_samples.subprocess, "Popen", return_value=proc), \
                patch.object(replay_samples.shutil, "which", return_value="taskkill.exe"), \
                patch.object(replay_samples.subprocess, "run", side_effect=OSError("denied")), \
                self.assertRaises(subprocess.TimeoutExpired) as raised:
            replay_samples._run_worker(command, cwd=self.root, timeout=0.01)

        proc.kill.assert_called_once_with()
        self.assertEqual(proc.wait.call_count, 2)
        self.assertIn("OSError", raised.exception.termination_warning)

    # Scenario: Given taskkill itself times out while terminating a Windows worker tree.
    # Purpose: The worker fallback is killed and the original worker timeout remains reportable.
    def test_UnitT86c_taskkill_timeout_falls_back_with_warning(self):
        command = [sys.executable, "-c", "pass"]
        proc = MagicMock(pid=1359)
        proc.__enter__.return_value = proc
        proc.wait.side_effect = [subprocess.TimeoutExpired(command, 0.01), 0]
        taskkill_timeout = subprocess.TimeoutExpired("taskkill", 10)

        with patch.object(replay_samples, "IS_WINDOWS", True), \
                patch.object(replay_samples.subprocess, "Popen", return_value=proc), \
                patch.object(replay_samples.shutil, "which", return_value="taskkill.exe"), \
                patch.object(replay_samples.subprocess, "run", side_effect=taskkill_timeout), \
                self.assertRaises(subprocess.TimeoutExpired) as raised:
            replay_samples._run_worker(command, cwd=self.root, timeout=0.01)

        proc.kill.assert_called_once_with()
        self.assertEqual(proc.wait.call_count, 2)
        self.assertIn("TimeoutExpired", raised.exception.termination_warning)

    # Scenario: Given taskkill returns nonzero after the worker has already exited.
    # Purpose: Descendant-cleanup risk is retained as a warning instead of silently discarded.
    def test_UnitT86d_taskkill_nonzero_warns_when_worker_already_exited(self):
        proc = Mock(pid=1360)
        proc.poll.return_value = 1
        proc.wait.return_value = 1
        completed = subprocess.CompletedProcess(["taskkill"], 128)

        with patch.object(replay_samples, "IS_WINDOWS", True), \
                patch.object(replay_samples.shutil, "which", return_value="taskkill.exe"), \
                patch.object(replay_samples.subprocess, "run", return_value=completed):
            warning = replay_samples._terminate_worker_tree(proc)

        proc.kill.assert_not_called()
        self.assertIn("exit 128", warning)

    # Scenario: Given a real worker starts a sleeping grandchild and then times out.
    # Purpose: Process-tree termination leaves no live grandchild behind.
    def test_UnitT86e_timeout_terminates_real_grandchild(self):
        pid_file = self.root / "grandchild.pid"
        worker = (
            "import os, pathlib, subprocess, sys, time; "
            "child = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(60)']); "
            "pid_path = pathlib.Path(sys.argv[1]); "
            "temp_path = pid_path.with_name(pid_path.name + '.tmp'); "
            "temp_path.write_text(str(child.pid), encoding='ascii'); "
            "os.replace(temp_path, pid_path); "
            "time.sleep(60)"
        )
        command = [sys.executable, "-c", worker, str(pid_file)]

        with self.assertRaises(subprocess.TimeoutExpired) as raised:
            replay_samples._run_worker(command, cwd=replay_samples.ROOT, timeout=5)

        self.assertTrue(pid_file.is_file(), "worker did not record the grandchild PID")
        pid = int(pid_file.read_text(encoding="ascii"))

        def force_stop_child():
            try:
                os.kill(pid, replay_samples.SIGKILL)
            except ProcessLookupError:
                pass
            except OSError as error:
                if not replay_samples.IS_WINDOWS or getattr(error, "winerror", None) not in (5, 87):
                    raise

        self.addCleanup(force_stop_child)

        def child_is_running():
            if replay_samples.IS_WINDOWS:
                import ctypes

                kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
                kernel32.OpenProcess.argtypes = [ctypes.c_uint32, ctypes.c_int, ctypes.c_uint32]
                kernel32.OpenProcess.restype = ctypes.c_void_p
                kernel32.WaitForSingleObject.argtypes = [ctypes.c_void_p, ctypes.c_uint32]
                kernel32.WaitForSingleObject.restype = ctypes.c_uint32
                kernel32.CloseHandle.argtypes = [ctypes.c_void_p]
                handle = kernel32.OpenProcess(0x00100000, False, pid)
                if not handle:
                    error = ctypes.get_last_error()
                    if error == 87:
                        return False
                    self.fail(f"OpenProcess failed for PID {pid} with Windows error {error}")
                try:
                    status = kernel32.WaitForSingleObject(handle, 0)
                finally:
                    kernel32.CloseHandle(handle)
                if status == 0:
                    return False
                if status == 258:
                    return True
                self.fail(f"WaitForSingleObject returned unexpected status {status} for PID {pid}")
            try:
                os.kill(pid, 0)
            except ProcessLookupError:
                return False
            if not Path("/proc").is_dir():
                return True
            status = Path(f"/proc/{pid}/stat")
            try:
                fields = status.read_bytes().rpartition(b")")[2].split()
            except FileNotFoundError:
                return False
            self.assertTrue(fields, f"could not parse process status for PID {pid}")
            return fields[0] != b"Z"

        termination_warning = getattr(raised.exception, "termination_warning", None)
        if replay_samples.IS_WINDOWS and termination_warning and \
                "access denied" in termination_warning.lower():
            force_stop_child()
            self.skipTest(f"taskkill is unavailable in this environment: {termination_warning}")

        deadline = time.monotonic() + 5
        while child_is_running() and time.monotonic() < deadline:
            time.sleep(0.05)
        self.assertFalse(child_is_running(), f"grandchild PID {pid} is still running")

    # Scenario: Given duplicate --only values and one worker failure before a successful MOD.
    # Purpose: main de-duplicates selection and records later MODs instead of stopping early.
    def test_UnitT87_main_continues_after_one_mod_failure_and_deduplicates_only(self):
        samples = self.root / "samples-main"
        samples.mkdir()
        out = self.root / "main-out"
        identity = {"head_sha": "a" * 40, "display": "a" * 40}
        calls = []

        def worker(command, **_kwargs):
            calls.append(command)
            proc = MagicMock()
            proc.__enter__.return_value = proc
            if len(calls) == 1:
                proc.wait.return_value = 1
                return proc
            response = Path(command[command.index("--worker-result") + 1])
            response.write_text(json.dumps({
                "slug": "numeric-ui", "mod": "Numeric UI", "version": None,
                "skill_version": identity["display"], "status": "blocked", "reason": None,
                "item_total": 0, "blocked_count": 1, "pending_ai_required_count": 0,
                "reason_counts": {}, "affected_keys": {"items": [], "total": 0},
                "pr_path": "needs-human", "would_create_pr": False,
                "classification": "needs-human",
                "classification_basis": "scripts/mod_update_orchestrate/blocking.py",
                "duration_seconds": 0, "error": None, "gaps": [],
            }), encoding="utf-8")
            proc.wait.return_value = 0
            return proc

        with patch.object(replay_samples, "resolve_skill", return_value=(self.root / "skill", identity)), \
                patch.object(replay_samples.subprocess, "Popen", side_effect=worker):
            exit_code = replay_samples.main([
                "--samples-root", str(samples), "--out", str(out),
                "--only", "loadout-monitor", "--only", "loadout-monitor",
                "--only", "numeric-ui",
            ])

        report = json.loads((out / "results.json").read_text(encoding="utf-8"))
        self.assertEqual(exit_code, 1)
        self.assertEqual(len(calls), 2)
        self.assertEqual([item["slug"] for item in report["results"]], ["loadout-monitor", "numeric-ui"])

    # Scenario: Given worker-controlled run paths outside the exact P3 convention.
    # Purpose: Only a direct repo-root child with the fixed prefix is accepted.
    def test_UnitT88_worker_rejects_non_p3_run_paths(self):
        result_path = self.root / "worker-result.json"
        base_payload = {
            "root": str(replay_samples.ROOT), "sample": str(self.root / "sample"),
            "workspace": str(self.root / "workspace"), "skill": str(self.root / "skill"),
            "skill_version": "head", "artifact_output": str(self.root / "artifacts"),
        }
        invalid = [self.root / ".p3-localization-outside", replay_samples.ROOT / "wrong-prefix"]
        for index, run in enumerate(invalid):
            with self.subTest(run=run):
                if run.parent == replay_samples.ROOT:
                    self.addCleanup(lambda path=run: path.rmdir() if path.exists() else None)
                run.mkdir(parents=True, exist_ok=True)
                request = self.root / f"invalid-run-{index}.json"
                request.write_text(json.dumps({**base_payload, "run_directory": str(run)}), encoding="utf-8")
                args = argparse.Namespace(worker_request=request, worker_result=result_path)
                with self.assertRaisesRegex(ValueError, "run 目錄必須位於 repo root"):
                    replay_samples._worker(args)
                self.assertTrue(run.exists())
                if run.parent == replay_samples.ROOT:
                    run.rmdir()

    # Scenario: Given a valid repo-root run but a repo-internal artifact destination.
    # Purpose: Rejection cannot leak preserved workset artifacts into the repository in finally.
    def test_UnitT89_replay_rejects_internal_artifact_output_without_writing(self):
        sample = self._sample()
        run = replay_samples.ROOT / ".p3-localization-test-artifact-boundary"
        leaked = replay_samples.ROOT / "leaked"
        self.addCleanup(replay_samples.shutil.rmtree, run, True)
        self.addCleanup(replay_samples.shutil.rmtree, leaked, True)
        run.mkdir()
        workset = run / "review-artifacts" / "localization-workset.json"
        workset.parent.mkdir()
        workset.write_text(json.dumps(self._ready_document()), encoding="utf-8")

        result = replay_samples.replay_sample(
            sample, replay_samples.ROOT, self.root / "skill", "skill-head",
            workspace=self.root / "work-boundary", run_directory=run,
            artifact_output=leaked, workset_runner=Mock(),
        )

        self.assertIn("衍生產出目錄不得位於 repo 內", result["error"])
        self.assertFalse(leaked.exists())

    # Scenario: Given a RAR sample and no installed 7-Zip executable.
    # Purpose: The per-MOD error explicitly states why RAR extraction cannot continue.
    def test_UnitT90_rar_without_7zip_has_actionable_error(self):
        sample = self._sample()
        zip_archive = sample / "new" / "new.zip"
        archive = sample / "new" / "new.rar"
        archive.write_bytes(b"Rar!\x1a\x07\x01synthetic")
        zip_archive.unlink()
        manifest_path = sample / "manifest.json"
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        manifest["new"] = {
            "file": "new.rar", "sha256": hashlib.sha256(archive.read_bytes()).hexdigest(),
        }
        manifest_path.write_text(json.dumps(manifest), encoding="utf-8")

        with patch.object(replay_samples, "extract",
                          side_effect=replay_samples.UnsupportedArchive("找不到 7-Zip")), \
                patch.object(replay_samples, "IS_WINDOWS", False):
            result = replay_samples.replay_sample(
                sample, replay_samples.ROOT, self.root / "skill", "skill-head",
                workspace=self.root / "work-rar", workset_runner=Mock(),
            )

        self.assertEqual(result["classification"], "error")
        self.assertIn("UnsupportedArchive: 缺 7-Zip，無法解壓 rar", result["error"])

    # Scenario: Given Windows, a RAR, no 7-Zip, and the absolute built-in tar path.
    # Purpose: The fallback is selected only after safe_extract reports missing 7-Zip.
    def test_UnitT91_rar_uses_windows_tar_only_after_7zip_is_missing(self):
        archive = self.root / "sample.rar"
        archive.write_bytes(b"Rar!\x1a\x07\x01synthetic")
        destination = self.root / "extract"
        tar = Path(r"C:\Windows\System32\tar.exe")
        fallback = Mock(return_value=[])
        with patch.object(replay_samples, "IS_WINDOWS", True), \
                patch.object(replay_samples, "_windows_tar", return_value=tar), \
                patch.object(replay_samples, "extract",
                             side_effect=replay_samples.UnsupportedArchive("找不到 7-Zip")) as seven_zip, \
                patch.object(replay_samples, "_extract_with_windows_tar", fallback):
            method = replay_samples._extract_archive(archive, destination)

        seven_zip.assert_called_once_with(archive, destination)
        fallback.assert_called_once_with(archive, destination)
        self.assertEqual(method, "tar")

        fallback.reset_mock()
        with patch.object(replay_samples, "extract", return_value=[]):
            self.assertEqual(replay_samples._extract_archive(archive, destination), "7z")
        fallback.assert_not_called()

    # Scenario: Given unsafe paths in the built-in tar name listing.
    # Purpose: Name-only listing validation rejects traversal before extraction runs.
    def test_UnitT91a_tar_listing_rejects_paths_and_links_before_extracting(self):
        archive = self.root / "sample.rar"
        archive.write_bytes(b"Rar!\x1a\x07\x01synthetic")
        tar = self.root / "System32" / "tar.exe"
        cases = [
            b"../escape.txt\n",
            b"/escape.txt\n",
            b"C:/escape.txt\n",
        ]
        for index, listing in enumerate(cases):
            with self.subTest(listing=listing):
                completed = subprocess.CompletedProcess([str(tar), "-tf"], 0, listing, b"")
                with patch.object(replay_samples, "_windows_tar", return_value=tar), \
                        patch.object(replay_samples.subprocess, "run", return_value=completed) as run, \
                        self.assertRaises(replay_samples.UnsafeArchive):
                    replay_samples._extract_with_windows_tar(
                        archive, self.root / f"unsafe-{index}"
                    )
                self.assertEqual(run.call_count, 2)

    # Scenario: Given CP950 tar output with a Chinese path containing spaces.
    # Purpose: Name-only parsing decodes the Windows ANSI code page without date-column assumptions.
    def test_UnitT91aa_tar_listing_decodes_cp950_name_with_spaces(self):
        name = "模組 名稱/file name.lua"
        with patch.object(replay_samples.locale, "getencoding", return_value="cp950"):
            info = replay_samples._tar_listing(
                (name + "\n模組 名稱\n").encode("cp950"),
                self._tar_verbose("-", 4) + self._tar_verbose("d", 0),
                self.root / "extract", 100,
            )
        self.assertEqual([entry.name for entry in info.entries], [name, "模組 名稱"])
        self.assertEqual([entry.is_dir for entry in info.entries], [False, True])
        self.assertEqual([entry.size for entry in info.entries], [4, 0])

    # Scenario: Given failed background text decoding represented by stdout=None.
    # Purpose: The fallback fails closed with an archive error instead of AttributeError.
    def test_UnitT91ab_tar_listing_rejects_none_without_splitlines_crash(self):
        with self.assertRaisesRegex(replay_samples.CorruptArchive, "輸出型別"):
            replay_samples._tar_listing(None, b"", self.root / "extract", 100)

    # Scenario: Given verbose tar entries that are links, devices, or unparseable.
    # Purpose: Every unsafe type is rejected before tar receives an extract command.
    def test_UnitT91aba_tar_verbose_listing_rejects_unsafe_types_before_extract(self):
        archive = self.root / "sample.rar"
        archive.write_bytes(b"Rar!\x1a\x07\x01synthetic")
        tar = self.root / "System32" / "tar.exe"
        for index, kind in enumerate(("l", "h", "c", "b", "p", "s", "?")):
            commands = []

            def tar_run(_tar, args, _archive, destination=None):
                commands.append(args[0])
                return b"entry\n" if args[0] == "-tf" else self._tar_verbose(kind, 0)

            with self.subTest(kind=kind), \
                    patch.object(replay_samples, "_windows_tar", return_value=tar), \
                    patch.object(replay_samples, "_tar_run", side_effect=tar_run), \
                    self.assertRaisesRegex(replay_samples.UnsafeArchive, "連結或裝置檔"):
                replay_samples._extract_with_windows_tar(
                    archive, self.root / f"unsafe-type-{index}"
                )
            self.assertEqual(commands, ["-tf", "-tvf"])

        with self.assertRaisesRegex(replay_samples.UnsafeArchive, "無法安全解析"):
            replay_samples._tar_listing(
                b"entry\n", b"not-a-tar-entry\n", self.root / "malformed", 100,
            )
        with self.assertRaisesRegex(replay_samples.UnsafeArchive, "項目數不一致"):
            replay_samples._tar_listing(
                b"one\ntwo\n", self._tar_verbose("-", 1), self.root / "mismatch", 100,
            )

    # Scenario: Given unsafe device names or declared sizes in verbose tar metadata.
    # Purpose: Path, per-file, total-size, and overall-ratio limits run before extraction.
    def test_UnitT91abb_tar_listing_rejects_devices_and_declared_bombs(self):
        limits = SimpleNamespace(
            max_archive_bytes=100, max_entries=10, max_file_bytes=10,
            max_total_bytes=15, max_ratio=2,
        )
        with self.assertRaises(replay_samples.UnsafeArchive):
            replay_samples._tar_listing(
                b"CON\n", self._tar_verbose("-", 1), self.root / "device", 100, limits,
            )
        cases = (
            (b"large.bin\n", self._tar_verbose("-", 11), 100, "單檔"),
            (b"one.bin\ntwo.bin\n", self._tar_verbose("-", 8) * 2, 100, "總解壓"),
            (b"ratio.bin\n", self._tar_verbose("-", 10), 4, "壓縮比"),
        )
        for names, verbose, archive_size, message in cases:
            with self.subTest(message=message), \
                    self.assertRaisesRegex(replay_samples.UnsafeArchive, message):
                replay_samples._tar_listing(
                    names, verbose, self.root / f"declared-{message}", archive_size, limits,
                )

    # Scenario: Given extracted output with undeclared files or a hard link.
    # Purpose: The post-extract depth scan rejects both even after safe declarations.
    def test_UnitT91abc_scan_tar_output_rejects_undeclared_and_hardlinked_files(self):
        listing = replay_samples._tar_listing(
            b"file.bin\n", self._tar_verbose("-", 1), self.root / "unused", 100,
        )
        undeclared = self.root / "undeclared"
        undeclared.mkdir()
        (undeclared / "file.bin").write_bytes(b"x")
        (undeclared / "extra.bin").write_bytes(b"x")
        with self.assertRaisesRegex(replay_samples.UnsafeArchive, "未宣告"):
            replay_samples._scan_tar_output(undeclared, listing, 100)

        reparse = self.root / "reparse"
        reparse.mkdir()
        reparse_file = reparse / "file.bin"
        reparse_file.write_bytes(b"x")
        with patch.object(
                replay_samples, "_reparse",
                side_effect=lambda path: Path(path) == reparse_file,
        ), self.assertRaisesRegex(replay_samples.UnsafeArchive, "連結"):
            replay_samples._scan_tar_output(reparse, listing, 100)

        hardlinked = self.root / "hardlinked"
        hardlinked.mkdir()
        target = hardlinked / "file.bin"
        target.write_bytes(b"x")
        peer = self.root / "hardlink-peer.bin"
        try:
            os.link(target, peer)
        except OSError as error:
            self.skipTest(f"hard link unavailable: {error}")
        with self.assertRaisesRegex(replay_samples.UnsafeArchive, "連結"):
            replay_samples._scan_tar_output(hardlinked, listing, 100)

    # Scenario: Given an unsafe extracted tree, a repo destination, or a non-empty destination.
    # Purpose: Failed fallback leaves an empty scratch directory and rejects bad roots up front.
    def test_UnitT91abd_tar_failure_cleans_output_and_rejects_bad_destinations(self):
        archive = self.root / "sample.rar"
        archive.write_bytes(b"Rar!\x1a\x07\x01synthetic")
        tar = self.root / "System32" / "tar.exe"
        destination = self.root / "failed-output"

        def tar_run(_tar, args, _archive, destination=None):
            if args[0] == "-tf":
                return b"file.bin\n"
            if args[0] == "-tvf":
                return self._tar_verbose("-", 1)
            destination.mkdir(exist_ok=True)
            (destination / "file.bin").write_bytes(b"x")
            (destination / "extra.bin").write_bytes(b"x")
            return b""

        with patch.object(replay_samples, "_windows_tar", return_value=tar), \
                patch.object(replay_samples, "_tar_run", side_effect=tar_run), \
                self.assertRaises(replay_samples.UnsafeArchive):
            replay_samples._extract_with_windows_tar(archive, destination)
        self.assertTrue(destination.is_dir())
        self.assertEqual(list(destination.iterdir()), [])

        with self.assertRaisesRegex(replay_samples.UnsafeArchive, "repo 內"):
            replay_samples._extract_with_windows_tar(
                archive, replay_samples.ROOT / ".p3-localization-forbidden"
            )
        nonempty = self.root / "nonempty"
        nonempty.mkdir()
        (nonempty / "keep.txt").write_text("keep", encoding="utf-8")
        with self.assertRaisesRegex(replay_samples.UnsafeArchive, "必須為空"):
            replay_samples._extract_with_windows_tar(archive, nonempty)

    # Scenario: Given extracted bytes exactly at and just above the overall ratio boundary.
    # Purpose: Archive size is a conservative packed-size bound and max_ratio remains enforced.
    def test_UnitT91ac_tar_overall_ratio_boundary(self):
        tar = self.root / "System32" / "tar.exe"
        limits = SimpleNamespace(
            max_archive_bytes=100, max_entries=10, max_file_bytes=100,
            max_total_bytes=100, max_ratio=2,
        )
        for size, rejected in ((20, False), (21, True)):
            with self.subTest(size=size):
                archive = self.root / f"ratio-{size}.rar"
                archive.write_bytes(b"x" * 10)
                destination = self.root / f"ratio-{size}"

                def tar_run(_tar, args, _archive, destination=None):
                    if args[0] == "-tf":
                        return b"file.bin\n"
                    if args[0] == "-tvf":
                        return self._tar_verbose("-", size)
                    destination.mkdir(exist_ok=True)
                    (destination / "file.bin").write_bytes(b"x" * size)
                    return b""

                with patch.object(replay_samples, "_windows_tar", return_value=tar), \
                        patch.object(replay_samples, "_tar_run", side_effect=tar_run):
                    if rejected:
                        with self.assertRaisesRegex(replay_samples.UnsafeArchive, "壓縮比"):
                            replay_samples._extract_with_windows_tar(
                                archive, destination, limits=limits,
                            )
                    else:
                        files = replay_samples._extract_with_windows_tar(
                            archive, destination, limits=limits,
                        )
                        self.assertEqual(files, [destination / "file.bin"])

    # Scenario: Given no platform-supported built-in tar fallback.
    # Purpose: Non-Windows and missing-tar cases preserve the original actionable error.
    def test_UnitT91b_rar_without_supported_tar_preserves_error(self):
        archive = self.root / "sample.rar"
        archive.write_bytes(b"Rar!\x1a\x07\x01synthetic")
        for windows, tar in ((False, self.root / "tar.exe"), (True, None)):
            with self.subTest(windows=windows, tar=tar), \
                    patch.object(replay_samples, "IS_WINDOWS", windows), \
                    patch.object(replay_samples, "_windows_tar", return_value=tar), \
                    patch.object(replay_samples, "extract",
                                 side_effect=replay_samples.UnsupportedArchive("找不到 7-Zip")), \
                    self.assertRaisesRegex(replay_samples.UnsupportedArchive,
                                           "缺 7-Zip，無法解壓 rar"):
                replay_samples._extract_archive(archive, self.root / f"missing-{windows}")

    # Scenario: Given Windows built-in tar and a programmatically generated stored RAR4.
    # Purpose: Exercise missing 7-Zip through real RAR listing, extraction, scan, and tree read.
    @unittest.skipUnless(replay_samples.IS_WINDOWS and replay_samples._windows_tar(),
                         "requires Windows built-in tar")
    def test_UnitT91c_real_windows_tar_rar4_reads_tree(self):
        tar = replay_samples._windows_tar()
        archive = self.root / "sample.rar"
        archive.write_bytes(self._rar4_stored("Test Mod/file.lua", b"return {}\n"))
        probe = subprocess.run(
            [str(tar), "-tf", str(archive)], stdin=subprocess.DEVNULL,
            capture_output=True, check=False,
        )
        if probe.returncode:
            self.skipTest("此系統 tar 無法讀取程式產生的最小 stored RAR4 fixture")

        destination = self.root / "real-extract"
        with patch.object(replay_samples, "extract",
                          side_effect=replay_samples.UnsupportedArchive("找不到 7-Zip")):
            method = replay_samples._extract_archive(archive, destination)
        tree = replay_samples.read_tree(destination / "Test Mod", include_localization=True)
        self.assertEqual(method, "tar")
        self.assertEqual(tree["file.lua"], b"return {}\n")

    # Scenario: Given a RAR extraction failure, when its signature is inspected.
    # Purpose: Detection reads only the seven-byte magic instead of loading the whole archive.
    def test_UnitT92_rar_detection_does_not_call_read_bytes(self):
        archive = self.root / "large.rar"
        archive.write_bytes(b"Rar!\x1a\x07\x01" + b"payload")
        with patch.object(replay_samples, "extract", side_effect=replay_samples.UnsupportedArchive("找不到 7-Zip")), \
                patch.object(replay_samples, "IS_WINDOWS", False), \
                patch.object(Path, "read_bytes", side_effect=AssertionError("must not read whole archive")):
            with self.assertRaisesRegex(replay_samples.UnsupportedArchive, "缺 7-Zip"):
                replay_samples._extract_archive(archive, self.root / "extract")

    # Scenario: Given a successful 7z archive extraction.
    # Purpose: Extraction method records 7z magic as 7z rather than zip.
    def test_UnitT92a_7z_magic_records_7z_extraction_method(self):
        archive = self.root / "sample.7z"
        archive.write_bytes(b"7z\xbc\xaf\x27\x1c\x00payload")
        with patch.object(replay_samples, "extract", return_value=[]):
            self.assertEqual(
                replay_samples._extract_archive(archive, self.root / "extract-7z"), "7z"
            )

    # Scenario: Given an invalid comparison file before replay begins.
    # Purpose: main rejects it before resolving Skill or starting any MOD worker.
    def test_UnitT94_compare_is_validated_before_replay(self):
        comparison = self.root / "invalid-comparison.json"
        comparison.write_text('{"not_results": []}', encoding="utf-8")
        samples = self.root / "samples-compare"
        samples.mkdir()
        out = self.root / "compare-out"
        with patch.object(replay_samples, "resolve_skill") as resolve:
            with self.assertRaisesRegex(ValueError, "--compare"):
                replay_samples.main([
                    "--samples-root", str(samples), "--out", str(out),
                    "--compare", str(comparison),
                ])
        resolve.assert_not_called()
        self.assertFalse(out.exists())


if __name__ == "__main__":
    unittest.main()
