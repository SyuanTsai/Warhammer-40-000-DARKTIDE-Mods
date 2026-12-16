"""SYP-738: a Skill result without document-proof-v2 coverage is rejected at every New, Apply and Receipt site."""

import hashlib
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from scripts import test_env
from scripts.mod_update_orchestrate.localization import (
    COVERAGE_ASSURANCE_V2, Localization, LocalizationError, read_json, require_coverage_v2,
)
from scripts.mod_update_orchestrate.pr import run_git
from scripts.mod_update_orchestrate.private_fix import translate_private
from scripts.mod_update_orchestrate.tree import MODS

MOD = "mods/Example"
LOC = "Example_localization.lua"
NEW = b'return { stable = { en = "Stable" }, added = { en = "Activate" } }\n'
APPLIED = NEW.replace(b'en = "Stable" }', 'en = "Stable", ["zh-tw"] = "穩定" }'.encode("utf-8"))
LEGACY = "legacy-no-document-proof"
REJECTED = "coverage_assurance_not_v2: .*regenerate the workset"
# The four fields the pinned Skill uses as coverage evidence (see its InterT99 counter-example).
COVERAGE_FIELDS = (("old", "coverage"), ("new", "coverage"), ("new", "coverageInputBase64"), ("new", "zhTwSurvival"))
NEW_SCRIPT, APPLY_SCRIPT, RECEIPT_SCRIPT = (
    "New-LocalizationWorkset", "Apply-LocalizationWorkset", "Test-LocalizationWorksetReceipt")


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def contract_sha256(workset):
    """Stand-in for the Skill's Get-ImmutableWorksetContractSha256 over everything except Apply evidence."""
    body = {key: value for key, value in workset.items() if key not in ("apply", "immutableContractSha256")}
    return sha256(json.dumps(body, sort_keys=True, ensure_ascii=False).encode("utf-8"))


def strip_coverage(path):
    """Remove all coverage evidence and recompute the contract hash, as a forged rehashed workset would."""
    workset = json.loads(path.read_text(encoding="utf-8"))
    for side, field in COVERAGE_FIELDS:
        del workset[side][field]
    workset["immutableContractSha256"] = contract_sha256(workset)
    path.write_text(json.dumps(workset, ensure_ascii=False), encoding="utf-8")


def v2_workset(loc):
    workset = {
        "status": "ready", "sourceId": loc.source_id,
        "translationBinding": {"rulesSha256": "rules", "glossarySha256": "terms"},
        "old": {"repositoryRoot": str(loc.root), "coverage": {"version": 2, "keyPathsProven": True}},
        "new": {"sha256": sha256(NEW), "coverage": {"version": 2, "keyPathsProven": True},
                "coverageInputBase64": "cmV0dXJuIHt9", "zhTwSurvival": [{"key": "stable"}]},
        "units": [{"unitId": "$:stable", "containerPath": "$", "key": "stable", "changeType": "zh_tw_restore",
                   "action": "RESTORE_OLD_ZH_TW", "reviewStatus": "approved"}],
    }
    workset["immutableContractSha256"] = contract_sha256(workset)
    return workset


class CoverageSkill:
    """Stub of the pinned Skill entry points.

    Like the real scripts it verifies the workset contract hash and derives coverageAssurance from
    whether ``new.coverage`` is present. ``strip`` names the stage at which the workset loses its
    coverage evidence: after New, before Apply, or between Apply and Receipt.
    """

    def __init__(self, loc, strip=None, override=None):
        self.loc = loc
        self.strip = strip
        self.override = override or {}
        self.calls = []

    def assurance(self):
        workset = json.loads(self.loc.workset.read_text(encoding="utf-8"))
        if workset.get("immutableContractSha256") != contract_sha256(workset):
            return None
        return COVERAGE_ASSURANCE_V2 if "coverage" in workset["new"] else LEGACY

    def result(self, script, value):
        if script in self.override:
            value = {key: item for key, item in value.items() if key != "coverageAssurance"}
            if self.override[script] is not ...:
                value["coverageAssurance"] = self.override[script]
        return value

    def __call__(self, script, *args):
        self.calls.append(script)
        loc = self.loc
        if script == NEW_SCRIPT:
            loc.workset.write_text(json.dumps(v2_workset(loc), ensure_ascii=False), encoding="utf-8")
            if self.strip == "New":
                strip_coverage(loc.workset)
            assurance = self.assurance()
            if assurance is None:
                return {"result": "failed", "status": "failed"}
            return self.result(script, {"result": "passed", "status": "ready", "coverageAssurance": assurance})
        if script == APPLY_SCRIPT:
            if self.strip == "Apply":
                strip_coverage(loc.workset)
            assurance = self.assurance()
            if assurance is None:
                return {"result": "failed"}
            (loc.stage / loc.relative).write_bytes(APPLIED)
            workset = json.loads(loc.workset.read_text(encoding="utf-8"))
            workset["apply"] = {"outputSha256": sha256(APPLIED)}
            loc.workset.write_text(json.dumps(workset, ensure_ascii=False), encoding="utf-8")
            if self.strip == "Receipt":
                strip_coverage(loc.workset)
            return self.result(script, {"result": "passed", "coverageAssurance": assurance})
        if script == RECEIPT_SCRIPT:
            assurance = self.assurance()
            if assurance is None:
                return {"result": "failed"}
            return self.result(script, {
                "result": "passed", "coverageAssurance": assurance, "worksetPath": str(loc.workset.resolve()),
                "outputSha256": sha256(APPLIED)})
        raise AssertionError(script)


class RequireCoverageV2Tests(unittest.TestCase):
    # Scenario: A Skill result reports document-proof-v2.
    # Purpose: The helper passes the result through unchanged.
    def test_UnitT738_v2_result_passes_unchanged(self):
        result = {"result": "passed", "coverageAssurance": COVERAGE_ASSURANCE_V2, "status": "ready"}
        self.assertIs(require_coverage_v2(result, "New"), result)
        self.assertEqual(result, {"result": "passed", "coverageAssurance": "document-proof-v2", "status": "ready"})

    # Scenario: coverageAssurance is missing, null, legacy, superseded or any other string.
    # Purpose: Only the exact v2 value is accepted; the error asks for a regenerated workset.
    def test_UnitT738_missing_or_other_assurance_is_rejected(self):
        for value in (..., None, "", LEGACY, "document-proof-v1", "DOCUMENT-PROOF-V2", " document-proof-v2",
                      "document-proof-v2 ", 2, True):
            result = {"result": "passed"}
            if value is not ...:
                result["coverageAssurance"] = value
            with self.subTest(value=value), self.assertRaisesRegex(LocalizationError, REJECTED):
                require_coverage_v2(result, "Receipt")
        for result in (None, [], "document-proof-v2"):
            with self.subTest(result=result), self.assertRaisesRegex(LocalizationError, REJECTED):
                require_coverage_v2(result, "Apply")

    def test_UnitT738_error_names_the_stage_and_reported_value(self):
        with self.assertRaises(LocalizationError) as raised:
            require_coverage_v2({"coverageAssurance": LEGACY}, "terminology Receipt")
        message = str(raised.exception)
        self.assertTrue(message.startswith("coverage_assurance_not_v2: "))
        self.assertIn("terminology Receipt", message)
        self.assertIn(LEGACY, message)
        self.assertIn("regenerate the workset", message)


class CoverageCallSiteTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))

    def localization(self, **skill):
        loc = Localization(self.root, self.root / "run", self.root, self.root / "skill", MOD, "base",
                           "nexus-123", self.root / "cache")
        (self.root / "run").mkdir()
        self.fake = CoverageSkill(loc, **skill)
        self.enterContext(patch.object(loc, "powershell", side_effect=self.fake))
        return loc, self.fake

    def run_flow(self, **skill):
        loc, fake = self.localization(**skill)
        document = loc.generate({LOC: NEW})
        return loc, fake, document, loc.apply(document, {})

    # Scenario: The Skill produces a v2 workset and every stage reports document-proof-v2.
    # Purpose: The positive path is unchanged and still reaches Receipt.
    def test_InterT738_v2_flow_passes_unchanged(self):
        loc, fake, document, (merged, unquoted) = self.run_flow()
        self.assertEqual(fake.calls, [NEW_SCRIPT, APPLY_SCRIPT, RECEIPT_SCRIPT])
        self.assertEqual((merged, unquoted), (APPLIED, []))
        self.assertIn("coverage", document["new"])
        self.assertEqual(loc.localized_source_lint_keys, frozenset())

    # Scenario: A v2 workset loses old.coverage, new.coverage, new.coverageInputBase64 and new.zhTwSurvival
    # and its contract hash is recomputed, so the Skill accepts it and reports legacy-no-document-proof.
    # Purpose: New, Apply and Receipt each stop the run; nothing after the rejecting stage runs.
    def test_InterT738_stripped_rehashed_workset_is_rejected_at_each_stage(self):
        for stage, expected_calls in (("New", [NEW_SCRIPT]), ("Apply", [NEW_SCRIPT, APPLY_SCRIPT]),
                                      ("Receipt", [NEW_SCRIPT, APPLY_SCRIPT, RECEIPT_SCRIPT])):
            with self.subTest(stage=stage):
                self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
                with self.assertRaisesRegex(LocalizationError, REJECTED) as raised:
                    self.run_flow(strip=stage)
                self.assertIn(f"Skill {stage} reported coverageAssurance='{LEGACY}'", str(raised.exception))
                self.assertEqual(self.fake.calls, expected_calls)
                merged = self.root / "run" / "review-artifacts" / "merged.lua"
                self.assertEqual(merged.exists(), stage == "Receipt")

    # Scenario: A stage omits coverageAssurance or reports any value other than document-proof-v2.
    # Purpose: Each of New, Apply and Receipt rejects it independently.
    def test_InterT738_missing_or_unknown_assurance_is_rejected_per_stage(self):
        for script, stage in ((NEW_SCRIPT, "New"), (APPLY_SCRIPT, "Apply"), (RECEIPT_SCRIPT, "Receipt")):
            for value in (..., None, LEGACY, "document-proof-v1", "unknown"):
                with self.subTest(stage=stage, value=value):
                    self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
                    with self.assertRaisesRegex(LocalizationError, REJECTED) as raised:
                        self.run_flow(override={script: value})
                    self.assertIn(f"Skill {stage} ", str(raised.exception))
                    self.assertEqual(self.fake.calls[-1], script)

    # Scenario: Receipt reports legacy after a successful Apply.
    # Purpose: No lint exemption or Apply output survives the rejected Receipt.
    def test_InterT738_legacy_receipt_leaves_no_verified_output(self):
        loc, _ = self.localization(strip="Receipt")
        document = loc.generate({LOC: NEW})
        loc.localized_source_lint_keys = frozenset({"stale"})
        with self.assertRaisesRegex(LocalizationError, REJECTED):
            loc.apply(document, {})
        self.assertEqual(loc.localized_source_lint_keys, frozenset())
        self.assertIsNone(loc.enemy_registry_output)

    # Scenario: The private-fix route generates a legacy workset that still has AI_REQUIRED units.
    # Purpose: The run stops before the paid translation adapter is reached.
    def test_InterT738_private_fix_legacy_new_never_reaches_translation(self):
        def generate_ai_required(loc, script, *args):
            result = fake(script, *args)
            workset = json.loads(loc.workset.read_text(encoding="utf-8"))
            workset["units"].append({"unitId": "$:added", "key": "added", "action": "AI_REQUIRED"})
            loc.workset.write_text(json.dumps(workset, ensure_ascii=False), encoding="utf-8")
            return result

        fake = None
        calls = []

        def powershell(loc, script, *args):
            nonlocal fake
            if fake is None:
                fake = CoverageSkill(loc, strip="New")
            calls.append(script)
            return generate_ai_required(loc, script, *args)

        with (patch.object(Localization, "powershell", autospec=True, side_effect=powershell),
              patch.object(Localization, "translate") as translate, patch.object(Localization, "apply") as apply):
            name, merged, _, blocked = translate_private(
                self.root, self.root, self.root / "skill", MOD, {LOC: NEW}, "base", 123, adapter=translate)
        self.assertEqual((name, merged), (None, None))
        self.assertRegex("\n".join(blocked), REJECTED)
        self.assertEqual(calls, [NEW_SCRIPT])
        translate.assert_not_called()
        apply.assert_not_called()


# Strip the four coverage fields and recompute the contract hash with the pinned Skill's own function,
# exactly like the Skill's InterT99 counter-example.
STRIP_COVERAGE = r"""
param([string] $Module, [string] $Path)
$ErrorActionPreference = 'Stop'
Import-Module -Name $Module -Force
$workset = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json -AsHashtable
$workset.old.Remove('coverage'); $workset.new.Remove('coverage')
$workset.new.Remove('coverageInputBase64'); $workset.new.Remove('zhTwSurvival')
$workset.immutableContractSha256 = Get-ImmutableWorksetContractSha256 -Workset $workset
$workset | ConvertTo-Json -Depth 40 | Set-Content -LiteralPath $Path -Encoding utf8
"""


class PinnedSkillCoverageTests(unittest.TestCase):
    """Runs the pinned Skill's New, Apply and Receipt scripts (no translation adapter is needed)."""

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
        self.temp = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.repo = self.temp / "repo"
        self.repo.mkdir()
        self.git("init", "-q")
        self.git("config", "core.autocrlf", "false")
        self.git("config", "core.longpaths", "true")
        self.mod = (MODS / "Example").as_posix()
        self.file = self.repo / self.mod / LOC
        self.file.parent.mkdir(parents=True)
        self.file.write_text('return { stable = { en = "Stable", ["zh-tw"] = "穩定" } }\n',
                             encoding="utf-8", newline="\n")
        for name in ("zh-tw_localization_base_rules", "zh-tw_initial_translation_rules",
                     "zh-tw_revision_rules", "enhanced_descriptions_zh-tw_special_rules"):
            path = self.repo / "Darktide Translation Workspace" / "Rules" / (name + ".md")
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("合成規則\n", encoding="utf-8")
        glossary = self.repo / "Referneces" / "Translation.md"
        glossary.parent.mkdir()
        glossary.write_text("合成詞彙表\n", encoding="utf-8")
        self.git("add", "--all")
        self.oid = self.git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                            "commit-tree", self.git("write-tree"), "-m", "Synthetic fixture")

    def git(self, *args, **kwargs):
        return run_git(self.repo, *args, **kwargs)

    def strip_coverage(self, loc):
        script = self.temp / "strip-coverage.ps1"
        script.write_text(STRIP_COVERAGE, encoding="utf-8")
        module = self.skill / "skills/auto-update-darktide-mod/scripts/LocalizationWorksetContract.psm1"
        workset = read_json(loc.workset)
        for side, field in COVERAGE_FIELDS:
            self.assertIn(field, workset[side])
        subprocess.run(["pwsh", "-NoProfile", "-NonInteractive", "-File", str(script),
                        "-Module", str(module), "-Path", str(loc.workset)], check=True, capture_output=True)
        stripped = read_json(loc.workset)
        for side, field in COVERAGE_FIELDS:
            self.assertNotIn(field, stripped[side])
        self.assertNotEqual(stripped["immutableContractSha256"], workset["immutableContractSha256"])

    def localization(self, name):
        return Localization(self.repo, self.repo / name, self.temp, self.skill, self.mod, self.oid,
                            "nexus-123", self.temp / "cache")

    # Scenario: The pinned Skill builds, applies and receipts an untouched workset.
    # Purpose: Every real result reports document-proof-v2 and the flow passes unchanged.
    def test_InterT738_v2_workset_passes_with_the_pinned_skill(self):
        loc = self.localization("run-v2")
        real = Localization.powershell
        results = []

        def skill(script, *args):
            result = real(loc, script, *args)
            results.append((script, result.get("coverageAssurance")))
            return result

        with patch.object(loc, "powershell", side_effect=skill):
            merged, _ = loc.apply(loc.generate({LOC: b'return { stable = { en = "Stable" } }\n'}), {})
        self.assertIn("穩定".encode("utf-8"), merged)
        self.assertEqual(results, [(NEW_SCRIPT, COVERAGE_ASSURANCE_V2), (APPLY_SCRIPT, COVERAGE_ASSURANCE_V2),
                                   (RECEIPT_SCRIPT, COVERAGE_ASSURANCE_V2)])

    # Scenario: Counter-example with the pinned Skill: a v2 workset loses old.coverage, new.coverage,
    # new.coverageInputBase64 and new.zhTwSurvival and its contract hash is recomputed, so the Skill accepts it
    # and reports legacy-no-document-proof at New, Apply or Receipt.
    # Purpose: The orchestrator rejects each of those results and the repository's OLD zh-TW is untouched.
    def test_InterT738_stripped_rehashed_workset_is_rejected_by_the_pinned_skill(self):
        # New still reports legacy-no-document-proof for an existing pre-coverage workset, so the
        # orchestrator's own coverage_assurance_not_v2 check stops it. From Skill 6914497 (SYP-738)
        # Apply and Receipt refuse a stripped workset themselves, before reporting any result, so the
        # refusal is the Skill's own regenerate message in that script's run log.
        old = self.file.read_bytes()
        real = Localization.powershell
        expected = {"New": [NEW_SCRIPT, APPLY_SCRIPT, NEW_SCRIPT], "Apply": [NEW_SCRIPT, APPLY_SCRIPT],
                    "Receipt": [NEW_SCRIPT, APPLY_SCRIPT, RECEIPT_SCRIPT]}
        skill_refusal = "Legacy localization coverage: regenerate the workset for document proof v2."
        for stage, scripts in expected.items():
            with self.subTest(stage=stage):
                loc = self.localization(f"run-{stage}")
                calls = []
                logged = []

                def skill(script, *args):
                    if script == APPLY_SCRIPT and stage == "Apply":
                        self.strip_coverage(loc)
                    calls.append(script)
                    result = real(loc, script, *args)
                    if script == NEW_SCRIPT and stage == "New":
                        # A resumed workset: already applied, then stripped and rehashed. The pinned Skill
                        # re-validates it on a repeated New and reports legacy-no-document-proof.
                        self.assertEqual(result["coverageAssurance"], COVERAGE_ASSURANCE_V2)
                        calls.append(APPLY_SCRIPT)
                        applied = real(loc, APPLY_SCRIPT, "-WorksetPath", loc.workset)
                        self.assertEqual(applied["coverageAssurance"], COVERAGE_ASSURANCE_V2)
                        self.strip_coverage(loc)
                        calls.append(script)
                        result = real(loc, script, *args)
                        self.assertEqual(result["coverageAssurance"], LEGACY)
                    if script == APPLY_SCRIPT and stage == "Receipt":
                        self.strip_coverage(loc)
                    return result

                if stage == "New":
                    pattern = (f"coverage_assurance_not_v2: Skill New reported "
                               f"coverageAssurance='{LEGACY}'.*regenerate the workset")
                else:
                    pattern = f"Skill {scripts[-1]} 執行或驗證失敗"
                with patch.object(loc, "powershell", side_effect=skill), \
                        patch("scripts.mod_update_orchestrate.localization._log", side_effect=logged.append):
                    with self.assertRaisesRegex(LocalizationError, pattern):
                        # A resumed legacy retry needs Apply to leave raw NEW intact (no archived raw NEW).
                        raw = old if stage == "New" else b'return { stable = { en = "Stable" } }\n'
                        loc.apply(loc.generate({LOC: raw}), {})
                self.assertEqual(calls, scripts)
                if stage != "New":
                    self.assertTrue(any(line.startswith(f"Skill {scripts[-1]} [stderr]") and skill_refusal in line
                                        for line in logged), logged[-5:])
                self.assertEqual(self.file.read_bytes(), old)
                self.assertEqual(loc.localized_source_lint_keys, frozenset())


if __name__ == "__main__":
    unittest.main()
