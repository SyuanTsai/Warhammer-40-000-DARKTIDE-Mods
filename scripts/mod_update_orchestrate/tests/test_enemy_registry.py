"""SYP-868: the AnotherScoreboard enemy registry is staged, applied and published with its localization."""

import gzip
import hashlib
import importlib.util
import io
import json
import os
import shutil
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock, patch

from scripts import test_env
from scripts.mod_update_orchestrate import process as process_module
from scripts.mod_update_orchestrate.localization import LocalizationBlocked
from scripts.mod_update_orchestrate.pr import run_git
from scripts.mod_update_orchestrate.localization import (
    ENEMY_REGISTRIES, ENEMY_REGISTRY_MERGED, ENEMY_REGISTRY_NEW, Localization, LocalizationError,
    enemy_registry_path,
)
from scripts.mod_update_orchestrate.merge import mask_zh_tw_lines, private_changes
from scripts.mod_update_orchestrate import private_fix as private_fix_module
from scripts.mod_update_orchestrate.private_fix import check_mod, compare_archive, translate_private
from scripts.mod_update_orchestrate.process import NeedsHuman, candidate, process
from scripts.mod_update_orchestrate.tree import MODS
from scripts.mod_update_orchestrate.zh_tw_backfill import BACKFILL_NOTE, backfill_private_line
from scripts.mod_update_watch.handoff import Received, build_received_marker
from scripts.mod_update_watch.registry import _read_hash

MOD = (MODS / "AnotherScoreboard").as_posix()
LOC = "scripts/mods/AnotherScoreboard/AnotherScoreboard_localization.lua"
REG = "scripts/mods/AnotherScoreboard/AnotherScoreboard_enemies.lua"
PATHS = (MOD, "README.md", ".hash/AnotherScoreboard.hash")
RECEIPT = Received(1203, 10800, "drive", "a" * 32, "MAIN", "2.7.2")
ISSUE = {"number": 7, "state": "open", "body": ""}
READY = {"units": [], "translationBinding": {"rulesSha256": "rules", "glossarySha256": "terms"}}

# Small registry-shaped Lua: OLD carries private zh-tw lines, upstream NEW has none of them.
POX_ZH_TW = '                ["zh-tw"] = "瘟疫獵犬",\n'.encode("utf-8")
FLAMER_ZH_TW = '                ["zh-tw"] = "火焰兵",\n'.encode("utf-8")
REG_OURS = (
    b'return {\n'
    b'    specials = {\n'
    b'        {\n'
    b'            label = "row_special_pox_hound",\n'
    b'            name = {\n'
    b'                en = "Pox Hounds",\n' + POX_ZH_TW +
    b'            },\n'
    b'        },\n'
    b'        {\n'
    b'            label = "row_special_flamer",\n'
    b'            name = {\n'
    b'                en = "Flamers",\n'
    b'            },\n'
    b'        },\n'
    b'    },\n'
    b'}\n'
)
REG_UPSTREAM = REG_NEW = REG_OURS.replace(POX_ZH_TW, b"")
# Apply restores the OLD zh-tw line and adds the newly translated one.
REG_APPLIED = REG_OURS.replace(b'en = "Flamers",\n', b'en = "Flamers",\n' + FLAMER_ZH_TW)
# SYP-942: main's localization loop carries the private zh-tw line; upstream NEW lacks it.
LOOP_PRIVATE = b'\t\t["zh-tw"] = enemy.name["zh-tw"],\n'
LOC_BYTES = (
    b'local enemies = mod:io_dofile("AnotherScoreboard/scripts/mods/AnotherScoreboard/AnotherScoreboard_enemies")\n'
    b'local localization = {}\n'
    b'for _, enemy in ipairs(enemies.specials) do\n'
    b'\tlocalization[enemy.label] = {\n'
    b'\t\ten = enemy.name.en,\n' + LOOP_PRIVATE +
    b'\t}\n'
    b'end\n'
    b'return localization\n'
)
LOC_UPSTREAM = LOC_BYTES.replace(LOOP_PRIVATE, b"")
MAIN_BLOB = "f" * 40
BACKFILL = backfill_private_line(LOC_UPSTREAM, LOC_BYTES, MAIN_BLOB, LOC,
                                 b"AnotherScoreboard/scripts/mods/AnotherScoreboard/AnotherScoreboard_enemies")[1]


def sha256(data):
    return hashlib.sha256(data).hexdigest()


class FakeSkill:
    """Stands in for the pinned Skill entry points; it only writes what a real run would record."""

    def __init__(self, loc, *, registry_output=REG_APPLIED, recorded_output=None, apply_registry=True,
                 record_registry=True, receipt_assurance="document-proof-v2"):
        self.loc = loc
        self.receipt_assurance = receipt_assurance
        self.registry_output = registry_output
        self.recorded_output = registry_output if recorded_output is None else recorded_output
        self.apply_registry = apply_registry
        self.record_registry = record_registry
        self.calls = []

    def __call__(self, script, *args):
        self.calls.append((script, tuple(map(str, args))))
        loc = self.loc
        staged_registry = loc.stage / REG
        if script == "New-LocalizationWorkset":
            workset = {**READY, "new": {}, "old": {}}
            if staged_registry.is_file() and self.record_registry:
                raw = staged_registry.read_bytes()
                workset["new"]["enemyRegistry"] = {"path": str(staged_registry.resolve()), "sha256": sha256(raw),
                                                   "size": len(raw)}
            loc.workset.write_text(json.dumps(workset), encoding="utf-8")
            return {"status": "ready", "coverageAssurance": "document-proof-v2"}
        if script == "Apply-LocalizationWorkset":
            workset = json.loads(loc.workset.read_text(encoding="utf-8"))
            (loc.stage / loc.relative).write_bytes(LOC_BYTES)
            workset["apply"] = {"outputSha256": sha256(LOC_BYTES)}
            if self.apply_registry and "enemyRegistry" in workset["new"]:
                raw = (loc.artifacts / ENEMY_REGISTRY_NEW).read_bytes()
                staged_registry.write_bytes(self.registry_output)
                workset["apply"]["enemyRegistry"] = {
                    "inputSha256": sha256(raw), "outputSha256": sha256(self.recorded_output),
                    "outputSize": len(self.recorded_output), "edits": []}
            loc.workset.write_text(json.dumps(workset), encoding="utf-8")
            return {"result": "passed", "coverageAssurance": "document-proof-v2"}
        if script == "Test-LocalizationWorksetReceipt":
            return {"result": "passed", "coverageAssurance": self.receipt_assurance}
        raise AssertionError(script)


class RegistryLocalizationTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        (self.root / "run").mkdir()

    def localization(self, mod_path=MOD, source_id="nexus-1203", **fake):
        loc = Localization(self.root, self.root / "run", self.root, self.root / "skill", mod_path,
                           "base", source_id, self.root / "cache")
        skill = FakeSkill(loc, **fake)
        self.enterContext(patch.object(loc, "powershell", side_effect=skill))
        self.enterContext(patch.object(loc, "_main_blob", return_value=(MAIN_BLOB, LOC_BYTES)))
        return loc, skill

    def receipt_args(self, skill):
        (receipt,) = [args for script, args in skill.calls if script == "Test-LocalizationWorksetReceipt"]
        return receipt

    def test_allow_list_is_exactly_one_registry(self):
        self.assertEqual(ENEMY_REGISTRIES, {(MOD, "nexus-1203"): REG})
        self.assertEqual(enemy_registry_path(MOD, "nexus-1203"), REG)
        for mod_path, source_id in ((MOD, "nexus-1204"), ((MODS / "Example").as_posix(), "nexus-1203"),
                                    ("AnotherScoreboard", "nexus-1203")):
            with self.subTest(mod_path=mod_path, source_id=source_id):
                self.assertIsNone(enemy_registry_path(mod_path, source_id))

    # Scenario: NEW carries the allow-listed registry; Apply writes it and records its output digest.
    # Purpose: Receipt re-proves the frozen NEW/merged registry pair and the verified bytes are returned.
    def test_registry_is_staged_applied_and_bound_to_receipt(self):
        loc, skill = self.localization()
        loc.generate({LOC: LOC_UPSTREAM, REG: REG_NEW, "AnotherScoreboard.mod": b"return {}\n"})
        self.assertEqual((loc.stage / REG).read_bytes(), REG_NEW)
        self.assertEqual((loc.artifacts / ENEMY_REGISTRY_NEW).read_bytes(), REG_NEW)
        self.assertFalse((loc.stage / "AnotherScoreboard.mod").exists())
        merged, keys = loc.apply(READY, {})
        self.assertEqual((merged, keys), (LOC_BYTES, []))
        self.assertEqual(loc.enemy_registry_output, REG_APPLIED)
        args = self.receipt_args(skill)
        self.assertEqual(args[args.index("-EnemyRegistryNewPath") + 1], str(loc.artifacts / ENEMY_REGISTRY_NEW))
        self.assertEqual(args[args.index("-EnemyRegistryMergedPath") + 1], str(loc.artifacts / ENEMY_REGISTRY_MERGED))
        self.assertEqual((loc.artifacts / ENEMY_REGISTRY_MERGED).read_bytes(), REG_APPLIED)

    # Scenario: SYP-738: Apply binds the registry, but the paired registry Receipt reports legacy-no-document-proof.
    # Purpose: The Receipt is rejected and no registry bytes are released for publication.
    def test_legacy_registry_receipt_publishes_no_registry(self):
        loc, skill = self.localization(receipt_assurance="legacy-no-document-proof")
        loc.generate({LOC: LOC_UPSTREAM, REG: REG_NEW})
        with self.assertRaisesRegex(LocalizationError, "coverage_assurance_not_v2: .*regenerate the workset"):
            loc.apply(READY, {})
        self.assertIn("-EnemyRegistryNewPath", self.receipt_args(skill))
        self.assertIsNone(loc.enemy_registry_output)

    # Scenario: The registry was staged but Apply recorded no registry output.
    # Purpose: Fail closed before Receipt so the localization file is never returned alone.
    def test_staged_registry_without_apply_output_blocks(self):
        for fake in ({"apply_registry": False}, {"record_registry": False}):
            with self.subTest(**fake):
                self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
                (self.root / "run").mkdir()
                loc, skill = self.localization(**fake)
                loc.generate({LOC: LOC_UPSTREAM, REG: REG_NEW})
                with self.assertRaisesRegex(LocalizationError, "no enemy registry output"):
                    loc.apply(READY, {})
                self.assertIsNone(loc.enemy_registry_output)
                self.assertNotIn("Test-LocalizationWorksetReceipt", [script for script, _ in skill.calls])

    # Scenario: The staged registry bytes differ from Apply's outputSha256 or outputSize.
    # Purpose: Never publish registry bytes that Apply did not record.
    def test_staged_registry_must_match_apply_output_digest(self):
        for recorded in (REG_APPLIED + b"-- tampered\n", REG_APPLIED[:-1] + b" "):
            with self.subTest(recorded=recorded[-12:]):
                self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
                (self.root / "run").mkdir()
                loc, skill = self.localization(recorded_output=recorded)
                loc.generate({LOC: LOC_UPSTREAM, REG: REG_NEW})
                with self.assertRaisesRegex(LocalizationError, "outputSha256"):
                    loc.apply(READY, {})
                self.assertIsNone(loc.enemy_registry_output)
                self.assertNotIn("Test-LocalizationWorksetReceipt", [script for script, _ in skill.calls])

    def test_registry_size_must_match_apply_output_size(self):
        loc, skill = self.localization()
        loc.generate({LOC: LOC_UPSTREAM, REG: REG_NEW})
        apply = skill.__call__

        def wrong_size(script, *args):
            result = apply(script, *args)
            if script == "Apply-LocalizationWorkset":
                workset = json.loads(loc.workset.read_text(encoding="utf-8"))
                workset["apply"]["enemyRegistry"]["outputSize"] += 1
                loc.workset.write_text(json.dumps(workset), encoding="utf-8")
            return result

        with patch.object(loc, "powershell", side_effect=wrong_size):
            with self.assertRaisesRegex(LocalizationError, "outputSha256"):
                loc.apply(READY, {})

    # Scenario: The upstream archive lacks the registry file.
    # Purpose: Nothing is staged, so the pinned Skill blocks with enemy_registry_source_unavailable.
    def test_missing_registry_is_not_staged(self):
        loc, skill = self.localization()
        loc.generate({LOC: LOC_BYTES})
        self.assertFalse(loc.enemy_registry_staged)
        self.assertFalse((loc.stage / REG).exists())
        self.assertFalse((loc.artifacts / ENEMY_REGISTRY_NEW).exists())
        loc.apply(READY, {})
        self.assertIsNone(loc.enemy_registry_output)
        self.assertNotIn("-EnemyRegistryNewPath", self.receipt_args(skill))

    # Scenario: Other MODs ship an `_enemies.lua`-like file, or the path matches under another source.
    # Purpose: Staging, Apply and Receipt stay exactly as before for every non-allow-listed MOD.
    def test_non_allow_listed_mod_is_unaffected(self):
        cases = (((MODS / "Example").as_posix(), "nexus-123", "Example_localization.lua", "Example_enemies.lua"),
                 ((MODS / "Example").as_posix(), "nexus-1203", LOC, REG),
                 (MOD, "nexus-999", LOC, REG))
        for mod_path, source_id, relative, extra in cases:
            with self.subTest(mod_path=mod_path, source_id=source_id):
                self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
                (self.root / "run").mkdir()
                loc, skill = self.localization(mod_path, source_id)
                loc.generate({relative: LOC_BYTES, extra: REG_NEW})
                self.assertFalse(loc.enemy_registry_staged)
                self.assertFalse((loc.stage / extra).exists())
                loc.apply(READY, {})
                self.assertIsNone(loc.enemy_registry_output)
                self.assertFalse(any(arg.startswith("-EnemyRegistry") for arg in self.receipt_args(skill)))

    def test_terminology_correction_refuses_staged_registry(self):
        loc, skill = self.localization()
        loc.generate({LOC: LOC_UPSTREAM, REG: REG_NEW})
        with self.assertRaisesRegex(LocalizationError, "terminology"):
            loc.apply(READY, {}, terminology=(Mock(), 1203, 1, LOC_BYTES))
        self.assertEqual([script for script, _ in skill.calls], ["New-LocalizationWorkset"])

    def test_private_fix_route_blocks_registry_before_translation(self):
        with (patch.object(Localization, "generate", autospec=True,
                           side_effect=lambda loc, tree: setattr(loc, "enemy_registry_staged", True) or READY),
              patch.object(Localization, "translate") as translate, patch.object(Localization, "apply") as apply):
            name, merged, _, blocked = translate_private(
                self.root, self.root, self.root / "skill", MOD, {LOC: LOC_BYTES, REG: REG_NEW}, "base", 1203)
        self.assertEqual((name, merged), (None, None))
        self.assertIn("enemy registry", "\n".join(blocked))
        translate.assert_not_called()
        apply.assert_not_called()


class MaskTests(unittest.TestCase):
    def test_only_pure_zh_tw_field_lines_are_masked(self):
        self.assertEqual(mask_zh_tw_lines(REG_OURS), REG_UPSTREAM)
        self.assertEqual(mask_zh_tw_lines(REG_OURS.replace(b"\n", b"\r\n")), REG_UPSTREAM)
        for line in (b'    ["zh-tw"] = "a",', b'["zh-tw"]="a"', b'["zh-tw"] = "a \\" b", -- note',
                     b'\t["zh-tw"] = "",  --'):
            with self.subTest(masked=line):
                self.assertEqual(mask_zh_tw_lines(b"x\n" + line + b"\n"), b"x\n")
        for line in (b'["zh-tw"] = "a", en = "b",', b'["zh-tw"] = label,', b'["zh-cn"] = "a",',
                     b'["zh-tw"] = "a" .. b,', b'["zh-tw"] = "x" .. f()', b'["zh-tw"] = "a" .. f(),',
                     b'["zh-tw"] = [[a]],', b'["zh-tw"] = "a"):upper(),', b'-- ["zh-tw"] = "a",'):
            with self.subTest(kept=line):
                self.assertEqual(mask_zh_tw_lines(b"x\n" + line + b"\n"), b"x\n" + line + b"\n")

    # Scenario: The private registry differs from upstream only by zh-tw lines, or also by code.
    # Purpose: Translation lines stay out of private-fix detection; anything else is still reported.
    def test_private_changes_mask_only_listed_registry(self):
        base = {REG: REG_UPSTREAM, "a.lua": b"x\n"}
        self.assertEqual(private_changes(base, {REG: REG_OURS, "a.lua": b"x\n"}), [REG])
        self.assertEqual(private_changes(base, {REG: REG_OURS, "a.lua": b"x\n"}, zh_tw_masked=(REG,)), [])
        edited = REG_OURS.replace(b'"Pox Hounds"', b'"Pox Hound"')
        self.assertEqual(private_changes(base, {REG: edited, "a.lua": b"x\n"}, zh_tw_masked=(REG,)), [REG])
        self.assertEqual(private_changes(base, {REG: REG_OURS, "a.lua": b'x\n["zh-tw"] = "y",\n'},
                                         zh_tw_masked=(REG,)), ["a.lua"])
        self.assertEqual(private_changes(base, {"a.lua": b"x\n"}, zh_tw_masked=(REG,)), [REG])
        # A concatenated zh-tw value is not a pure translation line.
        concatenated = REG_OURS.replace(POX_ZH_TW, b'                ["zh-tw"] = "x" .. f(),\n')
        self.assertEqual(private_changes(base, {REG: concatenated, "a.lua": b"x\n"}, zh_tw_masked=(REG,)), [REG])
        # A code line inserted next to a zh-tw line is still a private change.
        inserted = REG_OURS.replace(POX_ZH_TW, POX_ZH_TW + b'                hidden = true,\n')
        self.assertEqual(private_changes(base, {REG: inserted, "a.lua": b"x\n"}, zh_tw_masked=(REG,)), [REG])

    def test_ordinary_localization_zh_tw_difference_is_not_masked(self):
        old = b'return {\n    a = {\n        en = "A",\n    },\n}\n'
        new = old.replace(b'en = "A",\n', b'en = "A",\n        ["zh-tw"] = "\xe7\x94\xb2",\n')
        self.assertEqual(private_changes({LOC: old}, {LOC: new}, zh_tw_masked=(REG,)), [LOC])
        self.assertEqual(private_changes({"x_enemies.lua": old}, {"x_enemies.lua": new}, zh_tw_masked=(REG,)),
                         ["x_enemies.lua"])


class RegistryCandidateTests(unittest.TestCase):
    """Runs candidate() with only the Skill, Git and GitHub boundaries mocked."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.scratch = Path(tmp.name)
        self.root = self.scratch / "repo"
        (self.root / MOD).mkdir(parents=True)
        self.ours = {"AnotherScoreboard.mod": b"return {}\n", LOC: LOC_BYTES, REG: REG_OURS}
        for path, data in self.ours.items():
            target = self.root / MOD / path
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
        hash_file = self.root / PATHS[2]
        hash_file.parent.mkdir()
        self.hash_file = hash_file
        hash_file.write_text(f"nexus_id=1203\nprivate_fix=true\nprivate_fix_commit={'c' * 40}\n"
                             f"private_fix_paths={REG},{LOC}\n", encoding="utf-8")
        self.github = Mock()
        self.loc = self.enterContext(patch("scripts.mod_update_orchestrate.process.Localization")).return_value
        self.loc.relative = LOC
        self.loc.generate.return_value = READY
        self.loc.translate.return_value = (0, {}, READY)
        self.loc.apply.return_value = (LOC_BYTES, [])
        self.loc.enemy_registry_output = REG_APPLIED
        self.loc.zh_tw_backfill = BACKFILL
        self.loc.localized_source_lint_keys = frozenset()
        self.git = Mock(side_effect=lambda command, *args, raw=False: (
            b"" if command == "cat-file" else "" if command == "status" else "a" * 40))
        self.enterContext(patch("scripts.mod_update_orchestrate.process.read_repo_tree", return_value=self.ours))
        self.enterContext(patch("scripts.mod_update_orchestrate.loc_layout.validate_survival", return_value=[]))
        self.enterContext(patch("scripts.mod_update_orchestrate.process.folder_id", return_value=None))
        self.enterContext(patch("scripts.mod_update_orchestrate.process.updates", return_value={"version": "2.7.2"}))
        self.enterContext(patch("scripts.mod_update_orchestrate.process.update_readme", return_value=b"readme"))
        self.enterContext(patch("scripts.mod_update_orchestrate.process.validate_staged_readme"))
        self.enterContext(patch("scripts.mod_update_orchestrate.process.mark_private_readme", return_value=b"readme"))
        self.enterContext(patch("scripts.mod_update_orchestrate.process.stage_raw"))
        self.enterContext(patch("scripts.mod_update_orchestrate.process.validate_git"))
        self.enterContext(patch("scripts.mod_update_orchestrate.process.active_receipt", return_value=True))
        self.pr_body = self.enterContext(patch("scripts.mod_update_orchestrate.process.pr_body", return_value="body"))
        self.installed = []
        install = process_module.install_tree
        self.enterContext(patch("scripts.mod_update_orchestrate.process.install_tree", side_effect=lambda *args, **kw: (
            self.installed.append(dict(args[2])) or install(*args, **kw))))
        self.base = None
        self.enterContext(patch("scripts.mod_update_orchestrate.process.find_base",
                                side_effect=lambda *args, **kw: self.base and self.scratch / "base-archive"))
        self.enterContext(patch("scripts.mod_update_orchestrate.process.extract"))
        self.enterContext(patch("scripts.mod_update_orchestrate.process.locate_mod", return_value=self.scratch / "base"))
        read_tree = process_module.read_tree
        self.enterContext(patch("scripts.mod_update_orchestrate.process.read_tree", side_effect=lambda path, **kw: (
            dict(self.base) if path == self.scratch / "base" else read_tree(path, **kw))))

    def run_candidate(self, new_tree=None):
        mod = SimpleNamespace(nexus_id=1203, directory="AnotherScoreboard", name="Another Scoreboard",
                              baseline_version="2.7.1", hash_file=None)
        new_tree = {"AnotherScoreboard.mod": b"return {}\n", LOC: LOC_UPSTREAM, REG: REG_NEW} if new_tree is None else new_tree
        return candidate(self.root, self.git, self.github, Mock(), "processed", ISSUE, 7, RECEIPT, mod, PATHS,
                         self.scratch / "new-archive", new_tree, self.scratch, self.scratch / "cache",
                         self.scratch / "skill", "a" * 40, max_items=None, dry_run=False, emit=Mock())

    # Scenario: 1203 update with an upstream base whose registry conflicts with ours in a 3-way merge.
    # Purpose: The published registry is Apply's output, the merge never sees it, and it is no code change.
    def test_ready_publishes_apply_registry_not_merge_tree(self):
        self.base = {"AnotherScoreboard.mod": b"return {}\n", REG: REG_UPSTREAM.replace(b"Pox", b"Plague")}
        merge_inputs = []
        merge_tree = process_module.merge_tree

        def merge_spy(ours, base, theirs, workspace, **kw):
            merge_inputs.append((set(ours), set(base or ()), set(theirs)))
            merged, conflicts = merge_tree(ours, base, theirs, workspace, **kw)
            # A merge result for the registry must never be the published one.
            return {**merged, REG: b"-- merge_tree result\n"}, conflicts

        with patch("scripts.mod_update_orchestrate.process.merge_tree", side_effect=merge_spy):
            title, body, conflicts, _ = self.run_candidate()
        self.assertEqual(conflicts, [])
        self.assertTrue(all(REG not in side for inputs in merge_inputs for side in inputs))
        (installed,) = self.installed
        self.assertEqual(installed[REG], REG_APPLIED)
        self.assertEqual((self.root / MOD / REG).read_bytes(), REG_APPLIED)
        changes = self.pr_body.call_args.args[5]
        self.assertNotIn(REG, [path for path, _ in changes])
        self.assertIn("2.7.2", title)

    # Scenario: The upstream base registry differs from ours by more than zh-tw lines.
    # Purpose: The registry is still listed as a private change in the PR body.
    def test_non_translation_private_registry_change_is_still_reported(self):
        self.base = {"AnotherScoreboard.mod": b"return {}\n", REG: REG_UPSTREAM.replace(b"Pox", b"Plague")}
        self.run_candidate()
        self.assertEqual(self.pr_body.call_args.kwargs["private_files"], [REG])
        self.base = {"AnotherScoreboard.mod": b"return {}\n", REG: REG_UPSTREAM}
        self.run_candidate()
        self.assertEqual(self.pr_body.call_args.kwargs["private_files"], [])

    # Scenario: The registered private registry gains only zh-tw lines, or a non-translation edit.
    # Purpose: zh-tw lines alone pass; any other difference stops at the private-fix guard.
    def test_registered_private_registry_masks_only_zh_tw_lines(self):
        self.run_candidate()
        self.assertEqual((self.root / MOD / REG).read_bytes(), REG_APPLIED)
        self.loc.enemy_registry_output = REG_APPLIED.replace(b'label = "row_special_pox_hound"',
                                                             b'label = "row_special_hound"')
        with self.assertRaises(NeedsHuman) as blocked:
            self.run_candidate()
        self.assertEqual(blocked.exception.reason, "private-fix")
        self.assertIn(REG, str(blocked.exception))
        self.assertNotIn(LOC, str(blocked.exception))

    # Scenario: Masking leaves no private difference while .hash records private_fix=true.
    # Purpose: The recorded private-fix status is kept as is, never judged as no longer needed.
    def test_masked_clean_registry_keeps_recorded_private_fix_fields(self):
        self.base = {"AnotherScoreboard.mod": b"return {}\n", REG: REG_UPSTREAM}
        self.run_candidate()
        self.assertEqual(self.pr_body.call_args.kwargs["private_files"], [])
        self.assertTrue(self.pr_body.call_args.kwargs["private_recorded"])
        saved = _read_hash(self.hash_file)
        self.assertEqual((saved["private_fix"], saved["private_fix_commit"], saved["private_fix_paths"]),
                         ("true", "c" * 40, f"{REG},{LOC}"))

    # Scenario: The registered ordinary localization file changes only by a zh-tw line.
    # Purpose: Masking is limited to the registry; the localization file still stops at the private-fix guard.
    def test_registered_localization_zh_tw_change_is_not_masked(self):
        self.loc.apply.return_value = (b'return {\n    ["zh-tw"] = "x",\n}\n', [])
        with (patch("scripts.mod_update_orchestrate.process.preserve_layout",
                    side_effect=lambda before, applied: (applied, "")),
              self.assertRaises(NeedsHuman) as blocked):
            self.run_candidate()
        self.assertEqual(blocked.exception.reason, "private-fix")
        self.assertIn(LOC, str(blocked.exception))
        self.assertNotIn(REG, str(blocked.exception))

    # Scenario: Apply returned the localization file but no verified registry bytes.
    # Purpose: The whole MOD stops; neither file, README nor .hash is written.
    def test_missing_registry_output_stops_whole_mod(self):
        for output in (None, Mock(), "text"):
            with self.subTest(output=output):
                self.loc.enemy_registry_output = output
                with self.assertRaisesRegex(LocalizationError, "enemy registry"):
                    self.run_candidate()
                self.assertEqual(self.installed, [])
                self.assertEqual((self.root / MOD / REG).read_bytes(), REG_OURS)
                self.github.write_pr.assert_not_called()

    # Scenario: SYP-942: a ready 1203 candidate whose localization keeps the backfilled line.
    # Purpose: The PR evidence names the backfill with both the upstream and the backfilled digests.
    def test_backfilled_line_is_marked_in_pr_evidence(self):
        self.run_candidate()
        changes = self.pr_body.call_args.args[5]
        (note,) = [delta for path, delta in changes if BACKFILL_NOTE in delta]
        self.assertIn(BACKFILL.upstream_sha256, note)
        self.assertIn(BACKFILL.backfilled_sha256, note)
        self.assertIn(MAIN_BLOB, note)
        self.assertEqual((self.root / MOD / LOC).read_bytes(), LOC_BYTES)

    # Scenario: SYP-942: after insertion the line is dropped, duplicated or edited, or the evidence is missing.
    # Purpose: The candidate stops before anything is written, so nothing is committed or pushed.
    def test_tampered_backfill_is_never_published(self):
        cases = {"dropped": (LOC_UPSTREAM, BACKFILL),
                 "duplicated": (LOC_BYTES.replace(LOOP_PRIVATE, LOOP_PRIVATE * 2), BACKFILL),
                 "edited": (LOC_BYTES.replace(LOOP_PRIVATE, LOOP_PRIVATE.replace(b"name", b"nome")), BACKFILL),
                 "no evidence": (LOC_BYTES, None), "mock evidence": (LOC_BYTES, Mock())}
        # Leave the localization file out of the registered private paths so only the backfill guard can stop it.
        hash_text = f"nexus_id=1203\nprivate_fix=true\nprivate_fix_commit={'c' * 40}\nprivate_fix_paths={REG}\n"
        self.hash_file.write_text(hash_text, encoding="utf-8")
        for name, (applied, evidence) in cases.items():
            with self.subTest(name):
                self.loc.apply.return_value = (applied, [])
                self.loc.zh_tw_backfill = evidence
                readme = (self.root / "README.md").read_bytes() if (self.root / "README.md").exists() else None
                with (patch("scripts.mod_update_orchestrate.process.preserve_layout",
                            side_effect=lambda before, output: (output, "")),
                      self.assertRaisesRegex(LocalizationError, "zh-tw backfill")):
                    self.run_candidate()
                self.assertEqual(self.installed, [])
                self.assertEqual((self.root / MOD / LOC).read_bytes(), LOC_BYTES)
                self.assertEqual(self.hash_file.read_text(encoding="utf-8"), hash_text)
                self.assertEqual((self.root / "README.md").read_bytes() if readme is not None else None, readme)
                self.github.write_pr.assert_not_called()

    def test_registry_absent_from_upstream_uses_ordinary_paths(self):
        new_tree = {"AnotherScoreboard.mod": b"return {}\n", LOC: LOC_BYTES}
        self.loc.enemy_registry_output = None
        merge_inputs = []
        merge_tree = process_module.merge_tree
        with patch("scripts.mod_update_orchestrate.process.merge_tree",
                   side_effect=lambda *args, **kw: merge_inputs.append(args) or merge_tree(*args, **kw)):
            with self.assertRaises(NeedsHuman) as blocked:
                self.run_candidate(new_tree)
        self.assertEqual(blocked.exception.reason, "private-fix")
        self.assertIn(REG, merge_inputs[0][0])

    def test_rename_route_refuses_registry(self):
        with (patch("scripts.mod_update_orchestrate.rename.order"), patch("scripts.mod_update_orchestrate.rename.check_dropped"),
              self.assertRaisesRegex(LocalizationError, "rename")):
            candidate(self.root, self.git, self.github, Mock(), "processed", ISSUE, 7, RECEIPT,
                      SimpleNamespace(nexus_id=1203, directory="Renamed", name="x", baseline_version="1",
                                      hash_file=None),
                      PATHS, self.scratch / "a", {LOC: LOC_BYTES, REG: REG_NEW}, self.scratch, self.scratch / "c",
                      self.scratch / "s", "a" * 40, max_items=None, dry_run=False, emit=Mock(),
                      rename_route=({"from": "AnotherScoreboard"}, (), LOC, LOC))


class PushRouteRegistryTests(unittest.TestCase):
    """The push-triggered private-fix check masks the registry exactly as process.py does."""

    def setUp(self):
        self.scratch = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.root = self.scratch / "repo"
        (self.root / ".hash").mkdir(parents=True)
        self.hash_text = (f"nexus_id=1203\nversion=2.7.1\nsha256={'0' * 64}\nprivate_fix=true\n"
                          f"private_fix_commit={'c' * 40}\nprivate_fix_paths={REG},{LOC}\n")
        (self.root / PATHS[2]).write_text(self.hash_text, encoding="utf-8", newline="\n")
        self.github = Mock()
        self.github.pulls.return_value = []
        self.emit = Mock()
        self.spy = []
        private_changes_real = private_fix_module.private_changes
        self.enterContext(patch("scripts.mod_update_orchestrate.private_fix.private_changes",
                                side_effect=lambda base, ours, **kw: self.spy.append(kw.get("zh_tw_masked"))
                                or private_changes_real(base, ours, **kw)))

    def install(self, directory, upstream, ours):
        archive = self.scratch / f"{directory}.zip"
        with zipfile.ZipFile(archive, "w") as output:
            for name, data in upstream.items():
                output.writestr(f"{directory}/{name}", data)
        self.enterContext(patch("scripts.mod_update_orchestrate.private_fix.find_base",
                                return_value=(archive, f"{directory}.zip")))
        for name, data in ours.items():
            path = self.root / MODS / directory / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)

    def check(self, *, dry_run=False):
        mod = SimpleNamespace(nexus_id=1203, directory="AnotherScoreboard", name="Another Scoreboard", hash_file=None)
        git = Mock(side_effect=AssertionError("no Git write expected"))
        check_mod(self.root, git, self.github, Mock(), "processed", "a" * 40, "b" * 40, self.scratch / "skill",
                  self.scratch, mod, [f"{MOD}/{REG}"], cache=None, mode="manual", max_items=None,
                  dry_run=dry_run, emit=self.emit)
        return "\n".join(str(call.args[0]) for call in self.emit.call_args_list)

    # Scenario: The pushed registry differs from the upstream archive only by pure zh-tw lines.
    # Purpose: No non-zh-tw change: the .hash private-fix fields stay as is and no mark PR is opened.
    def test_zh_tw_only_registry_is_not_a_private_change(self):
        mod_file = {"AnotherScoreboard.mod": b"return {}\n"}
        self.install("AnotherScoreboard", {**mod_file, REG: REG_UPSTREAM}, {**mod_file, REG: REG_APPLIED})
        output = self.check()
        self.assertEqual(self.spy, [(REG,)])
        self.assertIn("不是私人修正", output)
        self.github.write_pr.assert_not_called()
        self.assertEqual((self.root / PATHS[2]).read_text(encoding="utf-8"), self.hash_text)
        saved = _read_hash(self.root / PATHS[2])
        self.assertEqual((saved["private_fix"], saved["private_fix_commit"], saved["private_fix_paths"]),
                         ("true", "c" * 40, f"{REG},{LOC}"))

    # Scenario: A zh-tw value gains `.. f()`, or a code line sits next to a zh-tw line.
    # Purpose: Neither is a pure translation line, so the push route still reports the registry.
    def test_non_translation_registry_edits_are_detected(self):
        concatenated = REG_OURS.replace(POX_ZH_TW, POX_ZH_TW.replace(b'",\n', b'" .. f(),\n'))
        inserted = REG_OURS.replace(POX_ZH_TW, POX_ZH_TW + b'                hidden = true,\n')
        for name, ours in (("concatenation", concatenated), ("inserted code", inserted)):
            with self.subTest(name=name):
                self.setUp()
                mod_file = {"AnotherScoreboard.mod": b"return {}\n"}
                self.install("AnotherScoreboard", {**mod_file, REG: REG_UPSTREAM}, {**mod_file, REG: ours})
                output = self.check(dry_run=True)
                self.assertIn("偵測到私人修正", output)
                self.assertIn(REG, output)
                self.github.write_pr.assert_not_called()

    # Scenario: zh-tw-only differences in paths that are not the allow-listed registry.
    # Purpose: The push route masks nothing else: an x_enemies.lua beside the registry, the same
    # registry path under another Nexus ID, and an ordinary *_localization.lua are compared unmasked.
    def test_non_allow_listed_paths_are_not_masked(self):
        other = "scripts/mods/AnotherScoreboard/x_enemies.lua"
        mod_file = {"AnotherScoreboard.mod": b"return {}\n"}
        self.install("AnotherScoreboard", {**mod_file, REG: REG_UPSTREAM, other: REG_UPSTREAM},
                     {**mod_file, REG: REG_OURS, other: REG_OURS})
        output = self.check(dry_run=True)
        self.assertIn(f"- {other}", output)
        self.assertNotIn(f"- {REG}", output)
        self.spy.clear()
        changes, _ = compare_archive(Mock(), "processed", 123, {"sha256": "0" * 64}, "AnotherScoreboard",
                                     {**mod_file, REG: REG_OURS, other: REG_OURS}, self.scratch / "other")
        self.assertEqual(self.spy, [()])
        self.assertEqual(changes, [REG, other])
        # compare_archive never sees *_localization.lua files; its mask still leaves them unmasked.
        loc_old = b'return {\n    a = {\n        en = "A",\n    },\n}\n'
        loc_new = loc_old.replace(b'en = "A",\n', b'en = "A",\n        ["zh-tw"] = "x",\n')
        self.assertEqual(private_changes({LOC: loc_old}, {LOC: loc_new}, zh_tw_masked=(REG,)), [LOC])


FIXTURES = Path(__file__).parent / "fixtures" / "syp868"
# README and .hash entries of Nexus 1203 as recorded on main at 2.7.1 (SYP-868 replay baseline).
README_1203 = """# 遊戲體驗改善

### [Another Scoreboard](https://www.nexusmods.com/warhammer40kdarktide/mods/1203)
    新型記分板
- MOD 網站最後更新日期：Last updated 12 December 2026, 10:21PM
- MOD 版本：2.7.1
- MOD 檔案名稱：AnotherScoreboard 1203 2.7.1 2026-12-12T14-21Z hUmF6UtQa.zip
- 手動維護最後下載日期：2026-12-13
- Nexus MOD ID: 1203
- Nexus URL: https://www.nexusmods.com/warhammer40kdarktide/mods/1203
- Nexus page version: 2.7.1
- Nexus last updated: 2026-12-12T14:21:11.0000000+00:00
- Main file ID: 10721
- Main file version: 2.7.1
- Main file uploaded at UTC: 2026-12-12T14:21:11.0000000+00:00
- Archive filename: AnotherScoreboard 1203 2.7.1 2026-12-12T14-21Z hUmF6UtQa.zip
- Archive size bytes: 147365
- Archive SHA-256: 6b6d4eef9abf04b86708e97b204c495f609b62c50f764808b08120515d0ea19b
- Acquisition method: manual-queue
- 私人修正（非官方）：保留 `AnotherScoreboard_enemies.lua` 的 15 筆特殊與精英敵人舊譯，並由 `AnotherScoreboard_localization.lua` 載入。2.4.1 更新移除了這兩處繁中欄位。兩個檔案以相對 MOD 根目錄的路徑登記在 `.hash/AnotherScoreboard.hash` 的 `private_fix_paths`。更新候選若改動或移除任一登記檔案，編排會暫停，並在更新 Issue 列出檔案供人工覆核。

# 移除的MOD
"""
HASH_1203 = f"""nexus_id=1203
nexus_url=https://www.nexusmods.com/warhammer40kdarktide/mods/1203
main_file_id=10721
version=2.7.1
filename=AnotherScoreboard 1203 2.7.1 2026-12-12T14-21Z hUmF6UtQa.zip
sha256=6b6d4eef9abf04b86708e97b204c495f609b62c50f764808b08120515d0ea19b
acquisition_method=manual-queue
repo_directory=AnotherScoreboard
private_fix=true
private_fix_commit=6315d5dd9f215c29964d0f824b4e13e6980d7feb
private_fix_paths={REG},{LOC}
"""
# The pinned Skill proves only the enemy loop that also reads zh-tw (its "loop body drops zh-tw"
# mutation blocks). Upstream C2 lacks that private line, so the replay NEW carries it.
LOOP_ZH_CN = b'\t\t\t["zh-cn"] = enemy.name["zh-cn"],\n'
LOOP_ZH_TW = b'\t\t\t["zh-tw"] = enemy.name["zh-tw"],\n'


def fixture(name):
    return gzip.decompress((FIXTURES / name).read_bytes())


class AnotherScoreboardSkillReplayTests(unittest.TestCase):
    """Replays Nexus 1203 through process() with the pinned Skill; only the paid AI call is faked."""

    def setUp(self):
        value = os.environ.get("SKILL_ROOT")
        in_actions = os.environ.get("GITHUB_ACTIONS") == "true"
        if value is None and not in_actions:
            self.skipTest("SKILL_ROOT 未設定")
        self.assertTrue(value and Path(value).is_dir(), "SKILL_ROOT 必須指向存在的目錄")
        self.assertIsNotNone(shutil.which("pwsh"), "PATH 找不到 pwsh 7")
        luajit = test_env.resolve_luajit()
        if luajit is None and not in_actions and os.environ.get("DARKTIDE_ALLOW_NO_LUAJIT") == "1":
            self.skipTest("已明確允許缺少 LuaJIT（DARKTIDE_ALLOW_NO_LUAJIT=1）")
        self.assertIsNotNone(luajit, "找不到 LuaJIT，請執行 python -m scripts.test_env")
        self.skill = Path(value).resolve()
        self.addCleanup(sys.path.__setitem__, slice(None), sys.path[:])
        sys.path.insert(0, str(self.skill / "packages" / "darktide-translate"))
        self.addCleanup(setattr, sys, "dont_write_bytecode", sys.dont_write_bytecode)
        sys.dont_write_bytecode = True
        spec = importlib.util.spec_from_file_location("p3_skill_adapter_syp868", Path(sys.path[0]) / "darktide_translate.py")
        self.adapter = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.adapter)
        from claude_runner.client import FakeTransport
        self.FakeTransport = FakeTransport
        self.temp = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.repo = self.temp / "repo"
        self.repo.mkdir()
        self.git("init", "-q")
        self.git("config", "core.autocrlf", "false")
        self.git("config", "core.longpaths", "true")
        self.main_loc, self.main_reg = fixture("main_localization.lua.gz"), fixture("main_enemies.lua.gz")
        self.c2_reg = fixture("c2_enemies.lua.gz")
        c2_loc = fixture("c2_localization.lua.gz")
        self.assertEqual(c2_loc.count(LOOP_ZH_CN), 1)
        # SYP-942: NEW is the raw C2 upstream; the orchestrator backfills main's private loop line.
        self.assertNotIn(LOOP_ZH_TW, c2_loc)
        self.assertEqual(self.main_loc.count(LOOP_ZH_TW), 1)
        self.new_loc = c2_loc
        # Background check: C2 and main registries differ only by pure zh-tw lines.
        self.assertNotEqual(self.c2_reg, self.main_reg)
        self.assertEqual(mask_zh_tw_lines(self.c2_reg), mask_zh_tw_lines(self.main_reg))
        files = {"AnotherScoreboard.mod": b"return {}\n", LOC: self.main_loc, REG: self.main_reg}
        for relative, data in files.items():
            path = self.repo / MOD / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        for name in ("zh-tw_localization_base_rules", "zh-tw_initial_translation_rules",
                     "zh-tw_revision_rules", "enhanced_descriptions_zh-tw_special_rules"):
            path = self.repo / "Darktide Translation Workspace" / "Rules" / (name + ".md")
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("合成規則\n", encoding="utf-8")
        glossary = self.repo / "Referneces" / "Translation.md"
        glossary.parent.mkdir()
        glossary.write_text("合成詞彙表\n", encoding="utf-8")
        (self.repo / "README.md").write_text(README_1203, encoding="utf-8", newline="\n")
        (self.repo / ".hash").mkdir()
        (self.repo / PATHS[2]).write_text(HASH_1203, encoding="utf-8", newline="\n")
        self.git("add", "--all")
        self.main = self.git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                             "commit-tree", self.git("write-tree"), "-m", "Synthetic 1203 main")
        self.git("update-ref", "HEAD", self.main)
        self.git("reset", "-q", "--hard", self.main)

    def git(self, *args, **kwargs):
        return run_git(self.repo, *args, **kwargs)

    @staticmethod
    def archive(files):
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w") as archive:
            for name, data in files.items():
                archive.writestr("AnotherScoreboard/" + name, data)
        return buffer.getvalue()

    def run_process(self, new_files, *, wrap_powershell=None):
        blob = self.archive(new_files)
        base_blob = self.archive({"AnotherScoreboard.mod": b"return {}\n", LOC: fixture("c2_localization.lua.gz"),
                                  REG: self.c2_reg})
        md5 = hashlib.md5(blob, usedforsecurity=False).hexdigest()
        receipt = build_received_marker(1203, 10800, "drive-new", md5, "MAIN", "2.7.2",
                                        sha256=hashlib.sha256(blob).hexdigest(), filename="AnotherScoreboard 2.7.2.zip",
                                        uploaded_at="2026-12-14T10:00:00Z", page_version="2.7.2",
                                        page_updated_at="2026-12-14T10:00:00Z")
        github, drive = Mock(), Mock()
        github.issue.return_value = {"number": 7, "state": "open", "body": (
            "<!-- mod-update-watch:nexus_id=1203 -->\n<!-- mod-update-watch:latest_file_id=10800 -->\n")}
        github.comments.return_value = [{"body": receipt, "user": {"login": "github-actions[bot]"}}]
        github.pulls.return_value = []
        drive.download.side_effect = lambda _, path, limit: path.write_bytes(blob)
        pushed = []

        def git(*args, **kwargs):
            if args[0] == "fetch":
                return ""
            if args == ("rev-parse", "FETCH_HEAD"):
                return self.main
            if args[0] == "ls-remote":
                return ""
            if args[0] == "push":
                pushed.append(run_git(self.repo, "rev-parse", args[-1].split(":", 1)[0]))
                return ""
            return run_git(self.repo, *args, **kwargs)

        def find_base(drive, processed, nexus_id, sha, workspace, **kw):
            path = workspace / "base-archive"
            path.write_bytes(base_blob)
            return path

        github.write_pr.side_effect = lambda previous, branch, title, body, draft: {
            "number": 9, "state": "open", "head": {"sha": pushed[-1], "ref": branch}, "base": {"ref": "main"},
            "body": body, "draft": draft, "labels": []}
        transport = self.FakeTransport([])
        translate = Localization.translate
        powershell = Localization.powershell
        calls = []

        def translate_offline(loc, document, **kwargs):
            kwargs["adapter"] = lambda argv: self.adapter.main(argv, transport=transport, sleeper=lambda _: None)
            return translate(loc, document, **kwargs)

        def powershell_spy(loc, script, *args):
            calls.append((script, tuple(map(str, args))))
            if wrap_powershell is not None:
                return wrap_powershell(loc, powershell, script, *args)
            return powershell(loc, script, *args)

        emit = Mock()
        with (patch.object(Localization, "translate", translate_offline),
              patch.object(Localization, "powershell", powershell_spy),
              patch("scripts.mod_update_orchestrate.process.find_base", side_effect=find_base),
              patch.dict(os.environ, {"ANTHROPIC_API_KEY": ""})):
            process(self.repo, git, github, drive, "processed", 7, 1203, 10800,
                    self.skill, self.temp, self.temp / "cache", mode="manual", emit=emit)
        self.assertFalse(transport.requests)
        return github, pushed, calls, emit

    # Scenario: Nexus 1203 ships the C2 upstream registry and localization (with the proven loop line).
    # Purpose: process() reaches a PR whose registry is Apply's output, re-proved by the paired Receipt.
    def test_InterT868_replay_1203_to_ready_with_registry_receipt(self):
        github, pushed, calls, emit = self.run_process(
            {"AnotherScoreboard.mod": b"return {}\n", LOC: self.new_loc, REG: self.c2_reg})
        self.assertEqual(len(pushed), 1, [call.args for call in emit.call_args_list][-5:])
        final = pushed[0]
        (receipt,) = [args for script, args in calls if script == "Test-LocalizationWorksetReceipt"]
        new_path = Path(receipt[receipt.index("-EnemyRegistryNewPath") + 1])
        merged_path = Path(receipt[receipt.index("-EnemyRegistryMergedPath") + 1])
        self.assertEqual((new_path.name, merged_path.name), (ENEMY_REGISTRY_NEW, ENEMY_REGISTRY_MERGED))
        published = self.git("show", f"{final}:{MOD}/{REG}", raw=True)
        # Only zh-tw lines differ from upstream NEW, and every OLD zh-tw line survives.
        self.assertNotEqual(published, self.c2_reg)
        self.assertEqual(mask_zh_tw_lines(published), mask_zh_tw_lines(self.c2_reg))
        old_zh_tw = [line.strip() for line in self.main_reg.splitlines() if b'["zh-tw"]' in line]
        self.assertEqual(len(old_zh_tw), 16)
        published_lines = {line.strip() for line in published.splitlines()}
        self.assertTrue(all(line in published_lines for line in old_zh_tw))
        self.assertIn(LOOP_ZH_TW, self.git("show", f"{final}:{MOD}/{LOC}", raw=True))
        published_loc = self.git("show", f"{final}:{MOD}/{LOC}", raw=True)
        self.assertEqual(published_loc.count(LOOP_ZH_TW), 1)
        body = github.write_pr.call_args.args[3]
        # Neither a code change nor a private change: the registry is translation output only.
        self.assertNotIn("AnotherScoreboard_enemies.lua", body)
        self.assertIn(BACKFILL_NOTE, body)
        self.assertIn(hashlib.sha256(self.new_loc).hexdigest(), body)
        github.needs_human.assert_not_called()
        github.merge_pr.assert_not_called()
        saved = self.git("show", f"{final}:{PATHS[2]}")
        for line in ("private_fix=true", "private_fix_commit=6315d5dd9f215c29964d0f824b4e13e6980d7feb",
                     f"private_fix_paths={REG},{LOC}"):
            self.assertIn(line, saved.splitlines())

    # Scenario: Apply writes the registry, then the staged registry no longer matches outputSha256.
    # Purpose: The localization file is never published alone; the MOD stops without a PR.
    def test_InterT869_registry_failure_publishes_nothing(self):
        def tamper(loc, powershell, script, *args):
            result = powershell(loc, script, *args)
            if script == "Apply-LocalizationWorkset":
                staged = loc.stage / REG
                staged.write_bytes(staged.read_bytes() + b"-- tampered\n")
            return result

        github, pushed, calls, emit = self.run_process(
            {"AnotherScoreboard.mod": b"return {}\n", LOC: self.new_loc, REG: self.c2_reg}, wrap_powershell=tamper)
        self.assertEqual(pushed, [])
        github.write_pr.assert_not_called()
        self.assertNotIn("Test-LocalizationWorksetReceipt", [script for script, _ in calls])
        self.assertIn("outputSha256", github.needs_human.call_args.args[2])
        self.assertEqual(self.git("status", "--porcelain"), "")

    # Scenario: The upstream archive lacks the registry file.
    # Purpose: The pinned Skill blocks the workset with enemy_registry_source_unavailable.
    def test_InterT870_missing_registry_blocks_as_source_unavailable(self):
        loc = Localization(self.repo, self.repo / "localization-run", self.temp, self.skill, MOD, self.main,
                           "nexus-1203", self.temp / "cache")
        (self.repo / "localization-run").mkdir()
        with self.assertRaises(LocalizationBlocked) as blocked:
            # Without the registry in NEW the backfill never runs (SYP-942 scope), so NEW carries the loop line
            # itself; the block must still name the missing registry source.
            loc.generate({"AnotherScoreboard.mod": b"return {}\n",
                          LOC: self.new_loc.replace(LOOP_ZH_CN, LOOP_ZH_CN + LOOP_ZH_TW)})
        self.assertIn("enemy_registry_source_unavailable", [reason.code for reason in blocked.exception.block.reasons])
        self.assertFalse(loc.enemy_registry_staged)


if __name__ == "__main__":
    unittest.main()
