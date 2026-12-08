"""Offline proof guards. All constructed call counts are unit-test data only."""
import copy
from decimal import Decimal
import hashlib
import json
from pathlib import Path
import subprocess
import shutil
import tempfile
import unittest
from unittest import mock

from scripts import syp365_proof_audit as proof


class ProofGuardTests(unittest.TestCase):
    # Scenario: Given a successful offline drill, When gating, Then permit the formal step.
    # Purpose: Preserve the pre-secret contract without accepting truthy substitutes.
    def test_UnitT10_drill_gate_requires_every_field(self):
        summary = dict(status="passed", verifyResult="degraded", keptPrevious=True,
                       apiCallsStatus="known", apiCalls=0)
        proof.drill_gate(summary, 0)
        for key, value in [("keptPrevious", False), ("keptPrevious", 1),
                           ("apiCalls", False), ("apiCalls", 1),
                           ("apiCallsStatus", "unknown"), ("status", "failed"),
                           ("verifyResult", "not-run")]:
            with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                proof.drill_gate(dict(summary, **{key: value}), 0)
        for key in summary:
            broken = dict(summary)
            del broken[key]
            with self.subTest(missing=key), self.assertRaises(ValueError):
                proof.drill_gate(broken, 0)
        with self.assertRaises(ValueError):
            proof.drill_gate(summary, 1)

    # Scenario: Given trusted step outcomes and summaries, When counting, Then retain uncertainty.
    # Purpose: Never infer a skipped call from a missing or malformed summary.
    def test_UnitT20_call_evidence_distinguishes_started_and_skipped(self):
        known = dict(apiCallsStatus="known", apiCalls=1)
        self.assertEqual(proof.call_evidence(known, "success"), {"status": "known", "count": 1})
        self.assertEqual(proof.call_evidence(None, "skipped"), {"status": "known", "count": 0})
        for value in [None, {}, dict(apiCallsStatus="unknown"),
                      dict(known, apiCalls=True), dict(known, apiCalls=1.0),
                      dict(known, apiCalls=2), dict(known, apiCalls=None)]:
            with self.subTest(summary=value):
                self.assertEqual(proof.call_evidence(value, "failure"),
                                 {"status": "unknown", "upperBound": 1})

    # Scenario: Given TAP output, When checking runner coverage, Then reject skips and omissions.
    # Purpose: Setting a Skill path alone cannot prove D1/F1/O1 ran.
    def test_UnitT30_offline_runner_cases_must_execute(self):
        tap = "\n".join(f"ok {i} - {case} description" for i, case in
                        enumerate(proof.RUNNER_CASES, 1))
        self.assertEqual(len(proof.offline_cases(tap, 0)), 3)
        for broken in [tap.replace("InterT10_D1", "missing"), tap + "\n# fail 1",
                       tap.replace(" description", " description # SKIP unavailable", 1),
                       tap.replace("ok 1", "not ok 1")]:
            with self.subTest(tap=broken), self.assertRaises(ValueError):
                proof.offline_cases(broken, 0)

    # Scenario: Given the workflow, When removing either offline Skill binding, Then reject it.
    # Purpose: Validate secret isolation, immutable refs, ordering and stage boundaries statically.
    def test_UnitT40_workflow_guards_and_independent_mutations(self):
        text = (Path(__file__).resolve().parents[3] / ".github/workflows/syp-365-runner-proof.yml").read_text()
        proof.workflow_guard(text)
        for before, after in [("SYP365_SKILL_DIR: ${{ env.SKILL_DIR }}", "REMOVED: x"),
                              ("if: steps.drill_gate.outcome == 'success'", "if: always()"),
                              ("persist-credentials: false", "persist-credentials: true"),
                              ("contents: read", "contents: write"),
                              ("--max-tokens 8192", "--max-tokens 9999"),
                              ("path: ${{ runner.temp }}/syp365-proof/staging", "path: .")]:
            with self.subTest(before=before), self.assertRaises(ValueError):
                proof.workflow_guard(text.replace(before, after, 1))
        second = text.rfind("SYP365_SKILL_DIR: ${{ env.SKILL_DIR }}")
        with self.assertRaises(ValueError):
            proof.workflow_guard(text[:second] + text[second:].replace("SYP365_SKILL_DIR:", "REMOVED:", 1))

    # Scenario: Given failure rows, When deriving B, Then sort IDs and deduplicate codes only.
    # Purpose: Detect repeated report items and independently recompute the LF hash.
    def test_UnitT50_baseline_recomputation_rejects_duplicate_rows(self):
        report = {"items": [{"id": "b", "failures": [{"code": "T_NUMBER"}]},
                            {"id": "a", "failures": [{"code": "T_NUMBER"}, {"code": "T_NUMBER"}]}]}
        actual = proof.failure_set(report)
        self.assertEqual(actual["ids"], ["a", "b"])
        self.assertEqual(actual["items"][0]["codes"], ["T_NUMBER"])
        with self.assertRaises(ValueError):
            proof.failure_set({"items": report["items"] + report["items"][:1]})

    # Scenario: Given unsafe/missing files, When staging, Then retain only safe available whitelist files.
    # Purpose: Failure artifacts must not expose arbitrary runner output or symlink targets.
    def test_UnitT60_staging_excludes_unlisted_files_and_rejects_links(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "success").mkdir()
            (root / "success/ai-input.json").write_text("{}")
            (root / "secret.txt").write_text("unit test only")
            stage = root / "stage"
            copied = proof.stage_files(root, stage, ["success/ai-input.json", "success/missing.json"])
            self.assertEqual(copied, ["success/ai-input.json"])
            self.assertFalse((stage / "secret.txt").exists())
            with self.assertRaises(ValueError):
                proof.stage_files(root, root / "other", ["../secret.txt"])

    # Scenario: Given a malformed summary, When loading call evidence, Then preserve unknown.
    # Purpose: Missing, unreadable and invalid JSON follow the same conservative boundary.
    def test_UnitT70_unreadable_summaries_and_json_booleans(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "summary.json"
            self.assertIsNone(proof.optional_json(path))
            path.write_text("{")
            self.assertIsNone(proof.optional_json(path))
            for value in [True, False, -1, 1.5, None]:
                self.assertFalse(proof.nonnegative_integer(value))

    # Scenario: Given a clean Git fixture, When ignored content changes, Then boundary audit fails.
    # Purpose: Real Git proves porcelain misses persistent ignored files and content mutations.
    def test_InterT80_ignored_files_are_observed_beyond_porcelain(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            def git(*args):
                return subprocess.run(["git", "-C", str(root), *args], check=True,
                                      capture_output=True, text=True).stdout
            git("init")
            (root / ".gitignore").write_text(".pipeline-work/\n")
            git("add", ".gitignore")
            git("-c", "user.name=Proof Test", "-c", "user.email=proof@example.invalid", "commit", "-m", "fixture")
            first = proof.checkout_snapshot(root)
            marker = root / ".pipeline-work/proof-marker"
            marker.parent.mkdir()
            marker.write_text("first")
            second = proof.checkout_snapshot(root)
            self.assertEqual(git("status", "--porcelain=v1"), "")
            with self.assertRaises(ValueError):
                proof.compare_snapshots(first, second, first["head"]["stdout"].strip())
            marker.write_text("second")
            third = proof.checkout_snapshot(root)
            with self.assertRaises(ValueError):
                proof.compare_snapshots(second, third, first["head"]["stdout"].strip())
            proof.compare_snapshots(third, copy.deepcopy(third), first["head"]["stdout"].strip())

    # Scenario: Given a rejected drill, When using a formal substitute, Then no secret or call occurs.
    # Purpose: The pre-secret gate must be executable, rather than just workflow text.
    def test_UnitT90_failed_gate_never_enters_formal_substitute(self):
        calls = []
        injected = {}
        summary = dict(status="passed", verifyResult="degraded", keptPrevious=False,
                       apiCallsStatus="known", apiCalls=0)
        try:
            proof.drill_gate(summary, 0)
            injected["ANTHROPIC_API_KEY"] = "unit-test-placeholder"
            calls.append(1)
        except ValueError:
            pass
        self.assertEqual(calls, [])
        self.assertEqual(injected, {})


class PayloadTests(unittest.TestCase):
    """Synthetic fixtures, including known 1, never represent a real model call."""
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        self.source = self.root / "source"
        self.item_id = "darktide:blessing:test"
        explanation = dict(effect="official 10%", conditions="10 shots", calculation="", notes="", extra="", effectOrigin="official")
        self.item = dict(id=self.item_id, key="test", name=dict(en="Test", zh="測試", origin="official"),
                         official=dict(en="10%", zh="10%"), values={"params": {"power": {"value": 10}}},
                         source={"commit": "a" * 40, "files": [{"path": "scripts/test.lua", "line": 3}],
                                 "codeRefs": {"scripts/test.lua#power": {"path": "scripts/test.lua", "symbol": "power", "sha256": "d" * 64}},
                                 "valueSources": {"/params/power": [{"path": "scripts/test.lua", "line": 3}]}},
                         explanation=explanation, errata=[])
        self.metadata = dict(schemaVersion="1.2.0", gameVersion="1.13.4", sourceCommit="a" * 40, textBatch="test")
        # Independent, literal contract construction for this integer-only synthetic fixture.
        material = dict(category="blessings", **{k: self.item[k] for k in ("key", "name", "official", "values")},
                        codeRefs={k: v["sha256"] for k, v in self.item["source"]["codeRefs"].items()})
        def hash_json(value):
            return hashlib.sha256((json.dumps(value, sort_keys=True, ensure_ascii=False, separators=(",", ":")) + "\n").encode()).hexdigest()
        self.input_hash = hash_json(dict(contentHash=hash_json(material), effectPolicy="official-effect-v1", lockedEffect="official 10%"))
        self.base_rows = [dict(id=f"darktide:skill:old_{i:02}", decision="kept-previous", failures=[dict(code="T_NUMBER")]) for i in range(67)]
        self.base_report = dict(result="degraded", issues=[], gates=dict(output=dict(errors=[])),
                                items=self.base_rows + [dict(id=self.item_id, decision="pass", failures=[])])
        base = proof.failure_set(self.base_report)
        patcher = mock.patch.object(proof, "BASELINE_HASH", base["sha256"])
        patcher.start()
        self.addCleanup(patcher.stop)
        self.put("success/baseline/verify-report.json", self.base_report)
        previous = dict(self.metadata, gameVersion="1.13.3", category="blessings", items=[self.item])
        self.put("success/simulated-previous/blessings.json", previous)
        schema = dict(type="object", required=["schemaVersion", "id", "inputHash", "explanation", "errata"],
                      properties=dict(explanation=dict(type="object", required=list(proof.SECTIONS))))
        proof.write_json(self.source / "pipeline/schema/ai-output.schema.json", schema)
        proof.write_json(self.source / "pipeline/schema/common.schema.json", {})
        for run in ("success", "drill"):
            candidate = copy.deepcopy(self.item)
            candidate["explanation"]["conditions"] = "10 shots new" if run == "success" else "987654321 shots"
            final = candidate if run == "success" else self.item
            report = copy.deepcopy(self.base_report)
            if run == "drill":
                report["items"][-1].update(decision="kept-previous", failures=[dict(code="T_NUMBER")])
            self.put(f"{run}/verify-report.json", report)
            input_item = {k: self.item[k] for k in ("id", "key", "name", "official", "values", "source")}
            prior = dict(gameVersion="1.13.4", **{k: self.item[k] for k in ("name", "official", "values", "explanation", "errata")})
            input_value = dict(schemaVersion="1.0.0", dataSchemaVersion="1.2.0", change="changed",
                               id=self.item_id, gameVersion="1.13.4", sourceCommit="a" * 40, textBatch="test",
                               category="blessings", inputHash=self.input_hash,
                               item=input_item, previous=prior, lockedEffect="official 10%")
            self.put(f"{run}/ai-input.json", input_value)
            self.put(f"{run}/input-provenance.json", dict(id=self.item_id, category="blessings", gameVersion="1.13.4",
                     inputSource="published-data@1.13.4", simulatedPrevious=True, simulatedPreviousGameVersion="1.13.3",
                     publishedPath="data/1.13.4/blessings.json", sourceCommit="a" * 40, textBatch="test"))
            self.put(f"{run}/ai-output.json", dict(schemaVersion="1.0.0", id=self.item_id, inputHash=self.input_hash,
                     explanation={k: v for k, v in candidate["explanation"].items() if k != "effectOrigin"}, errata=[]))
            self.put(f"{run}/run-summary.json", dict(status="passed", itemId=self.item_id, model="claude-sonnet-5-5",
                     inputSource="published-data@1.13.4", verifyResult="degraded", inputTokens=0, outputTokens=0,
                     apiCallsStatus="known", apiCalls=1 if run == "success" else 0,
                     baseline=dict(base, result="degraded"), **({"keptPrevious": True} if run == "drill" else {})))
            self.put(f"{run}/candidate/blessings.json", dict(previous, gameVersion="1.13.4", items=[candidate]))
            for category in proof.CATEGORIES:
                self.put(f"{run}/verify/out/data/1.13.4/{category}.json",
                         dict(self.metadata, category=category, items=[final] if category == "blessings" else []))
        for category in proof.CATEGORIES:
            self.put(f"success/baseline/verify/out/data/1.13.4/{category}.json",
                     dict(self.metadata, category=category, items=[self.item] if category == "blessings" else []))
            proof.write_json(self.source / f"data/1.13.4/{category}.json",
                             dict(self.metadata, category=category, items=[self.item] if category == "blessings" else []))
        proof.write_json(self.source / "data/current.json", dict(self.metadata, path="data/1.13.4", versions=["1.13.4"]))
        # Match the fixed repository's LF policy before creating its Git objects.
        for path in (self.source / "data").rglob("*.json"):
            path.write_bytes(path.read_bytes().replace(b"\r\n", b"\n"))
        self.source_sha = self.commit_fixture(self.source)
        pin = mock.patch.object(proof, "DEFAULT_SOURCE_SHA", self.source_sha, create=True)
        pin.start()
        self.addCleanup(pin.stop)

    def commit_fixture(self, root):
        def git(*args):
            return subprocess.run(["git", "-C", str(root), *args], check=True, capture_output=True, text=True).stdout.strip()
        git("init")
        git("add", ".")
        git("-c", "user.name=Proof Test", "-c", "user.email=proof@example.invalid", "commit", "-m", "unit-test fixture only")
        return git("rev-parse", "HEAD")

    def put(self, path, value):
        proof.write_json(self.root / path, value)

    def change(self, path, mutate):
        value = proof.read_json(self.root / path)
        mutate(value)
        self.put(path, value)

    # Scenario: Given synthetic known 1, When independently auditing, Then pass all payload checks.
    # Purpose: Exercise the complete contract without claiming API evidence.
    def test_UnitT10_synthetic_known_one_and_twenty_seven_file_contract(self):
        result = proof.audit_payload(self.root, self.item_id, self.source)
        self.assertEqual(len(result["files"]) + 1, 27)
        self.assertEqual(result["baseline"]["count"], 67)
        self.assertEqual(result["calls"]["success"], dict(status="known", count=1))

    # Scenario: Given one mutated guard at a time, When auditing, Then reject that payload.
    # Purpose: Preserve positive coverage while proving individual safety gates reject invalid evidence.
    def test_UnitT20_payload_single_fault_matrix(self):
        mutations = [
            ("success/run-summary.json", lambda v: v.update(apiCalls=0)),
            ("success/run-summary.json", lambda v: v.update(apiCalls=2)),
            ("success/run-summary.json", lambda v: v.update(apiCalls=True)),
            ("success/run-summary.json", lambda v: v.update(apiCallsStatus="unknown")),
            ("success/run-summary.json", lambda v: v.update(inputTokens=None)),
            ("success/run-summary.json", lambda v: v["baseline"].update(sha256="0" * 64)),
            ("success/verify-report.json", lambda v: v.update(result="halted")),
            ("success/verify-report.json", lambda v: v["items"][-1].update(decision="kept-previous")),
            ("success/verify-report.json", lambda v: v["gates"]["output"].update(errors=["bad"])),
            ("success/verify-report.json", lambda v: v["items"][0]["failures"][0].update(code="OTHER")),
            ("success/baseline/verify-report.json", lambda v: v["items"].pop(0)),
            ("success/baseline/verify-report.json", lambda v: v["items"].append(v["items"][0])),
            ("success/verify/out/data/1.13.4/skills.json", lambda v: v["items"].append(dict(id="changed"))),
            ("success/candidate/blessings.json", lambda v: v["items"][0]["explanation"].update(effect="changed")),
            ("success/candidate/blessings.json", lambda v: v["items"][0]["explanation"].update(effectOrigin="unofficial-translation")),
            ("drill/run-summary.json", lambda v: v.update(keptPrevious=False)),
            ("drill/run-summary.json", lambda v: v.pop("apiCallsStatus")),
            ("drill/verify-report.json", lambda v: v["items"][-1]["failures"].append(dict(code="OTHER"))),
            ("drill/verify/out/data/1.13.4/blessings.json", lambda v: v["items"][0]["explanation"].update(notes="changed")),
            ("drill/candidate/blessings.json", lambda v: v["items"][0]["explanation"].update(notes="changed")),
        ]
        for path, mutation in mutations:
            original = (self.root / path).read_bytes()
            with self.subTest(path=path):
                try:
                    self.change(path, mutation)
                    with self.assertRaises((ValueError, KeyError)):
                        proof.audit_payload(self.root, self.item_id, self.source)
                finally:
                    (self.root / path).write_bytes(original)
        missing = self.root / "success/ai-output.json"
        original = missing.read_bytes()
        missing.unlink()
        with self.assertRaises(FileNotFoundError):
            proof.audit_payload(self.root, self.item_id, self.source)
        missing.write_bytes(original)

    # Scenario: Given a downloaded artifact, When adding an unlisted file, Then fail reinspection.
    # Purpose: The upload whitelist is also enforced when consuming artifacts.
    def test_UnitT30_download_reinspection_rejects_extra_file(self):
        stage = self.make_artifact()
        self.assertEqual(len(proof.file_inventory(stage)["files"]), 27)
        self.assertEqual(proof.recheck_artifact(stage, self.source)["baseline"]["count"], 67)
        (stage / "unlisted.json").write_text("{}")
        with self.assertRaisesRegex(ValueError, "artifact file set"):
            proof.recheck_artifact(stage, self.source)

    def make_artifact(self):
        stage = self.root / "artifact"
        payload = proof.audit_payload(self.root, self.item_id, self.source)
        proof.stage_files(self.root, stage, payload["files"])
        expected = dict(mods="c" * 40, source=self.source_sha, skill="d" * 40)
        empty = dict(count=0, files=[], sha256=proof.digest(proof.canonical([]).encode()))
        checkouts = {name: dict(head=dict(exit=0, stdout=sha + "\n", stderr=""),
                    status=dict(exit=0, stdout="", stderr=""), ignoredCommand=dict(exit=0, stderr=""),
                    ignored=empty) for name, sha in expected.items()}
        # Synthetic boundary records are explicitly unit-only, never an Actions execution claim.
        boundaries = [dict(phase=phase, checkouts=checkouts, data=proof.file_inventory(self.source / "data"),
                           errors=[], unitTestFixture=True) for phase in proof.PHASES]
        self.put("artifact/audit.json", dict(payload, status="passed", failedChecks=[], permissions="passed",
                 temporaryBoundary=True, expectedSha=expected, boundaries=boundaries,
                 offlineCases={case: "passed" for case in proof.RUNNER_CASES}, unitTestFixture=True))
        return stage

    # Scenario: Given matching forged input/output hashes, When auditing, Then recompute from published bytes.
    # Purpose: Agreement across artifact fields cannot establish a trustworthy input hash.
    def test_UnitT35_common_hash_forgery_is_rejected(self):
        for run in ("success", "drill"):
            for name in ("ai-input", "ai-output"):
                self.change(f"{run}/{name}.json", lambda v: v.update(inputHash="0" * 64))
        with self.assertRaisesRegex(ValueError, "published inputHash"):
            proof.audit_payload(self.root, self.item_id, self.source)

    # Scenario: Given coordinated changes in every artifact copy, When auditing, Then trust fixed data only.
    # Purpose: Bind both official languages, script values, code hashes and value-source locations.
    def test_UnitT40_common_artifact_mutations_cannot_replace_published_truth(self):
        paths = proof.whitelist("1.13.4", "blessings")
        originals = {path: (self.root / path).read_bytes() for path in paths}
        for field, mutate in [
            ("official", lambda v: v.update(en="forged English")),
            ("official", lambda v: v.update(zh="假中文")),
            ("values", lambda v: v["params"]["power"].update(value=99)),
            ("source", lambda v: v["codeRefs"]["scripts/test.lua#power"].update(sha256="0" * 64)),
            ("source", lambda v: v["valueSources"]["/params/power"][0].update(line=999)),
        ]:
            def visit(value):
                if isinstance(value, dict):
                    if field in value:
                        mutate(value[field])
                    for child in value.values():
                        visit(child)
                elif isinstance(value, list):
                    for child in value:
                        visit(child)
            with self.subTest(field=field):
                try:
                    for path in paths:
                        self.change(path, visit)
                    with self.assertRaisesRegex(ValueError, "published"):
                        proof.audit_payload(self.root, self.item_id, self.source)
                finally:
                    for path, data in originals.items():
                        (self.root / path).write_bytes(data)

    # Scenario: Given a valid 27-file unit artifact, When changing the supplied Source repo, Then reject it.
    # Purpose: Downloaded evidence cannot choose a different Source checkout or modified published bytes.
    def test_UnitT50_recheck_rejects_wrong_source_and_missing_file(self):
        stage = self.make_artifact()
        wrong = self.root / "wrong-source"
        shutil.copytree(self.source, wrong, ignore=shutil.ignore_patterns(".git"))
        (wrong / "unit-only.txt").write_text("wrong revision")
        self.commit_fixture(wrong)
        with self.assertRaisesRegex(ValueError, "published Source SHA"):
            proof.recheck_artifact(stage, wrong)
        required = stage / "success/ai-output.json"
        required.unlink()
        with self.assertRaisesRegex(ValueError, "artifact file set"):
            proof.recheck_artifact(stage, self.source)

    # Scenario: Given a different Source plus forged audit SHA records, When rechecking, Then use the external pin.
    # Purpose: Artifact metadata cannot authenticate its own replacement Source revision.
    def test_UnitT52_recheck_requires_independently_expected_source_sha(self):
        stage = self.make_artifact()
        wrong = self.root / "wrong-source"
        shutil.copytree(self.source, wrong, ignore=shutil.ignore_patterns(".git"))
        (wrong / "unit-only.txt").write_text("different revision, same published payload")
        wrong_sha = self.commit_fixture(wrong)
        value = proof.read_json(stage / "audit.json")
        value["expectedSha"]["source"] = wrong_sha
        value["sourceBinding"]["sha"] = wrong_sha
        for boundary in value["boundaries"]:
            boundary["checkouts"]["source"]["head"]["stdout"] = wrong_sha + "\n"
        proof.write_json(stage / "audit.json", value)
        with self.assertRaisesRegex(ValueError, "published Source SHA"):
            proof.recheck_artifact(stage, wrong)

    # Scenario: Given a downloaded audit's forged binding, When rechecking, Then compare recomputed evidence.
    # Purpose: Source-binding metadata must agree with the independent calculation, like call counts and B.
    def test_UnitT55_recheck_rejects_forged_recorded_source_binding(self):
        stage = self.make_artifact()
        self.change("artifact/audit.json", lambda v: v.update(sourceBinding=dict(inputHash="0" * 64)))
        with self.assertRaisesRegex(ValueError, "artifact recorded/recomputed mismatch"):
            proof.recheck_artifact(stage, self.source)

    # Scenario: Given published numeric lexemes, When canonicalizing, Then follow the existing JS hash contract.
    # Purpose: Preserve integer/decimal/exponent spelling, LF, UTF-16 key ordering and numeric object keys.
    def test_UnitT60_ecma_hash_numbers_and_property_order(self):
        value = {"10": 1, "2": Decimal("1.0"), "z": Decimal("0.0000001"), "a": Decimal("1E+21"),
                 "tiny": Decimal("0.000001"), "negativeZero": Decimal("-0"),
                 "\ue000": "BMP", "\U0001f600": "astral"}
        self.assertEqual(proof.ecma_json(value),
                         '{"2":1,"10":1,"a":1e+21,"negativeZero":0,"tiny":0.000001,"z":1e-7,"😀":"astral","":"BMP"}')
        self.assertEqual(proof.input_hash("blessings", self.item, "official 10%"), self.input_hash)

    # Scenario: Given the correct Source HEAD but dirty published bytes, When auditing, Then reject them.
    # Purpose: A matching commit string must not authenticate filesystem tampering.
    def test_UnitT70_dirty_published_data_is_rejected(self):
        path = self.source / "data/1.13.4/blessings.json"
        value = proof.read_json(path)
        value["items"][0]["official"]["zh"] = "modified source"
        proof.write_json(path, value)
        with self.assertRaisesRegex(ValueError, "published bytes"):
            proof.audit_payload(self.root, self.item_id, self.source)
