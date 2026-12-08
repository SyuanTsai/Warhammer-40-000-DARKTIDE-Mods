"""Offline proof guards. All constructed call counts are unit-test data only."""
import copy
from decimal import Decimal
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import shutil
import sys
import tempfile
import textwrap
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
                              ("path: ${{ steps.audit.outputs.staging_path }}", "path: .")]:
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


class WorkflowContextTests(unittest.TestCase):
    """Narrow job-env checks and isolated dispatch/initialization heredocs only."""
    def workflow(self):
        return (Path(__file__).resolve().parents[3] / ".github/workflows/syp-365-runner-proof.yml").read_text()

    def job_env_errors(self, text):
        start = text.index("    env:\n")
        end = text.index("    steps:\n", start)
        allowed = {"github", "needs", "strategy", "matrix", "vars", "secrets", "inputs"}
        errors = []
        offset = 0
        for line_number, line in enumerate(text.splitlines(keepends=True), 1):
            if start <= offset < end:
                for match in re.finditer(r"\$\{\{\s*([A-Za-z_]\w*)\b", line):
                    if match[1] not in allowed:
                        errors.append(f"{line_number}:{match.start() + 1} {match[1]}")
            offset += len(line)
        return errors

    def first_python(self, text):
        marker = "          python - <<'PY'\n"
        start = text.index(marker) + len(marker)
        end = text.index("          PY\n", start)
        return textwrap.dedent(text[start:end])

    def step(self, text, name):
        matches = re.findall(r"(?ms)^      - name: " + re.escape(name) + r"\n.*?(?=^      - |\Z)", text)
        self.assertEqual(len(matches), 1, "workflow must contain one " + name)
        return matches[0]

    def initialization_layout(self, text):
        dispatch = self.step(text, "Validate dispatch before executing checked-out code")
        initialization = self.step(text, "Initialize proof root for subsequent steps")
        self.assertEqual(hashlib.sha256(dispatch.encode()).hexdigest(),
                         "7bb7c9ca19e538236cab2bd0cf2748540cafa275936a465d03140a82f64b0df1")
        self.assertNotRegex(initialization, r"(?m)^        (if|continue-on-error):")
        self.assertLess(text.index(dispatch), text.index(initialization))
        self.assertLess(text.index(initialization), text.index("      - uses: actions/checkout@"))
        self.assertLess(text.index(initialization), text.index("snapshot initial"))
        return self.first_python(initialization)

    def execute_validation_and_initialization(self, root, overrides=None, missing=()):
        runner = root / "runner with space"
        runner.mkdir(exist_ok=True)
        output = root / "github-env.txt"
        environment = {key: os.environ[key] for key in
                       ("SystemRoot", "WINDIR", "ComSpec", "PATH", "PATHEXT", "TEMP", "TMP") if key in os.environ}
        environment.update(EXPECTED_MODS_SHA="a" * 40, EXPECTED_SOURCE_SHA="b" * 40,
                           EXPECTED_SKILL_SHA="c" * 40, ITEM_ID="darktide:blessing:test",
                           RUNNER_TEMP=str(runner), GITHUB_ENV=str(output), PYTHONDONTWRITEBYTECODE="1")
        environment.update(overrides or {})
        for name in missing:
            environment.pop(name, None)
        text = self.workflow()
        dispatch = self.step(text, "Validate dispatch before executing checked-out code")
        result = subprocess.run([sys.executable, "-B", "-c", self.first_python(dispatch)],
                                env=environment, capture_output=True, text=True)
        dispatch_exit = result.returncode
        if result.returncode == 0:
            initialization = self.step(text, "Initialize proof root for subsequent steps")
            result = subprocess.run([sys.executable, "-B", "-c", self.first_python(initialization)],
                                    env=environment, capture_output=True, text=True)
        result.dispatch_exit = dispatch_exit
        return result, output, runner

    # Scenario: Given the actual workflow, When checking job env contexts, Then reject runner there.
    # Purpose: Catch the native 41:19 parser failure without requiring a runner or paid dispatch.
    def test_UnitT10_job_env_uses_only_available_contexts(self):
        text = self.workflow()
        self.assertEqual(self.job_env_errors(text), [])
        bad = text.replace("      EXPECTED_MODS_SHA:", "      PROOF_ROOT: ${{ runner.temp }}/syp365-proof\n      EXPECTED_MODS_SHA:", 1)
        self.assertIn("41:19 runner", self.job_env_errors(bad))

    # Scenario: Given valid dispatch input and a normal runner directory, When initialization follows validation, Then export once.
    # Purpose: Subsequent steps must receive the unchanged runner-temp proof path before snapshot initial.
    def test_InterT20_initialization_exports_original_proof_path(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            output = root / "github-env.txt"
            output.write_text("EXISTING=kept\n", encoding="utf-8")
            result, output, runner = self.execute_validation_and_initialization(root)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(output.read_text(encoding="utf-8"), f"EXISTING=kept\nPROOF_ROOT={runner}/syp365-proof\n")
            self.assertFalse((runner / "syp365-proof").exists())

    # Scenario: Given missing or invalid runner temp, When running initialization, Then fail without export.
    # Purpose: Reject non-directory, relative and multiline/delimiter paths before any environment-file write.
    def test_InterT30_initialization_rejects_invalid_runner_temp(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            file = root / "ordinary-file"
            file.write_text("ordinary unit fixture")
            equals_directory = root / "runner=ordinary"
            equals_directory.mkdir()
            for kind, value in (("missing", None), ("empty", ""), ("relative", "relative"),
                                ("absent", str(root / "absent")), ("file", str(file)),
                                ("newline", str(root) + "\n"), ("carriage-return", str(root) + "\r"),
                                ("equals", str(equals_directory))):
                with self.subTest(kind=kind):
                    result, output, _ = self.execute_validation_and_initialization(root, {} if value is None else {"RUNNER_TEMP": value},
                                                                  ("RUNNER_TEMP",) if value is None else ())
                    self.assertEqual(result.dispatch_exit, 0)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertFalse(output.exists())

    # Scenario: Given invalid dispatch inputs and a valid runner directory, When validating, Then never export.
    # Purpose: Proof-root initialization cannot bypass the existing immutable SHA and item-ID guards.
    def test_InterT40_dispatch_failure_prevents_initialization_export(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            for key in ("EXPECTED_MODS_SHA", "EXPECTED_SOURCE_SHA", "EXPECTED_SKILL_SHA", "ITEM_ID"):
                for value in ("invalid", ""):
                    with self.subTest(key=key, value=value):
                        result, output, _ = self.execute_validation_and_initialization(root, {key: value})
                        self.assertNotEqual(result.dispatch_exit, 0)
                        self.assertNotEqual(result.returncode, 0)
                        self.assertFalse(output.exists())

    # Scenario: Given a dedicated initialization step, When checking order and gates, Then require default success before checkouts.
    # Purpose: Keep one initialization point and avoid unsupported job-level runner references.
    def test_UnitT50_export_occurs_after_dispatch_validation_before_snapshot(self):
        text = self.workflow()
        code = self.initialization_layout(text)
        job_env = text.split("    env:\n", 1)[1].split("    steps:\n", 1)[0]
        self.assertNotIn("PROOF_ROOT:", job_env)
        self.assertEqual(code.count("PROOF_ROOT="), 1)
        self.assertLess(text.index("GITHUB_ENV"), text.index("snapshot initial"))
        initialization = self.step(text, "Initialize proof root for subsequent steps")
        for field in ("if: always()", "continue-on-error: true"):
            with self.subTest(field=field), self.assertRaises(AssertionError):
                self.initialization_layout(text.replace(initialization, initialization.replace("        run:",
                    "        " + field + "\n        run:", 1), 1))
        moved = text.replace(initialization, "", 1).replace("      - name: Record initial checkout boundary",
                    initialization + "      - name: Record initial checkout boundary", 1)
        with self.assertRaises(AssertionError):
            self.initialization_layout(moved)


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
        (self.source / ".gitignore").write_text(".pipeline-work/\n")
        guard = self.source / "pipeline/ai-describe/lib/fixture.mjs"
        guard.parent.mkdir(parents=True)
        guard.write_text("// UNIT TEST ONLY: '--issues', 'off'; await outsideRepository(root, dirs[key])\n")
        (guard.parent.parent / "prove.mjs").write_text("// UNIT TEST ONLY: await outsideRepository(root, out); runVerifyExplicit({ root, dirs\n")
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
        self.assertEqual(self.recheck(stage)["baseline"]["count"], 67)
        (stage / "unlisted.json").write_text("{}")
        with self.assertRaisesRegex(ValueError, "artifact file set"):
            self.recheck(stage)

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
                 offlineCases={case: "passed" for case in proof.RUNNER_CASES}, unitTestFixture=True,
                 runId="12345", itemId=self.item_id, stagedFiles=sorted(payload["files"] + ["audit.json"]),
                 auditBoundary=dict(before="audit", after="post-audit", status="passed", dataUnchanged=True)))
        return stage

    def recheck(self, stage, source=None, **overrides):
        metadata = dict(source_sha=self.source_sha, mods_sha="c" * 40, skill_sha="d" * 40, run_id="12345")
        metadata.update(overrides)
        return proof.recheck_artifact(stage, source or self.source, **metadata)

    def scan_failure(self, directory):
        original = proof.os.scandir
        def scan(path):
            if Path(path) == directory:
                raise OSError("ordinary enumeration I/O failure")
            return original(path)
        return mock.patch.object(proof.os, "scandir", side_effect=scan)

    # Scenario: Given healthy fixture data, When a normal child cannot be enumerated, Then propagate the I/O error.
    # Purpose: Never compare a silently truncated data inventory as a complete snapshot.
    def test_UnitT31_data_inventory_requires_complete_enumeration(self):
        data = self.source / "data"
        self.assertGreater(proof.file_inventory(data)["count"], 0)
        with self.scan_failure(data / "1.13.4"):
            with self.assertRaisesRegex(OSError, "ordinary enumeration"):
                proof.file_inventory(data)

    # Scenario: Given a valid owned manifest, When any child enumeration fails, Then emit no upload capability.
    # Purpose: A matching partial listing cannot authorize staging publication.
    def test_UnitT32_upload_requires_complete_enumeration(self):
        artifact = self.make_artifact()
        owned = proof.create_staging(artifact, artifact / "owned-staging", (self.source,))
        stage = owned["path"]
        paths = proof.whitelist("1.13.4", "blessings")
        proof.stage_files(artifact, stage, paths + ["audit.json"], ownership=owned)
        report = proof.read_json(stage / "audit.json")
        report["stagedFiles"] = sorted(paths + ["audit.json"])
        proof.write_json(stage / "audit.json", report)
        proof.enable_upload(owned, paths)
        child = stage / "ordinary-empty-child"
        child.mkdir()
        output = self.root / "upload-output.txt"
        with mock.patch.dict(proof.os.environ, {"GITHUB_OUTPUT": str(output)}), self.scan_failure(child):
            with self.assertRaisesRegex(OSError, "ordinary enumeration"):
                proof.enable_upload(owned, paths)
        self.assertFalse(output.exists())

    # Scenario: Given a healthy 27-file download, When an ordinary child cannot be scanned, Then reject recheck.
    # Purpose: Preserve full downloaded-file-set verification even when unreadable directories contain no visible files.
    def test_UnitT33_recheck_requires_complete_enumeration(self):
        stage = self.make_artifact()
        self.assertEqual(self.recheck(stage)["baseline"]["count"], 67)
        child = stage / "ordinary-empty-child"
        child.mkdir()
        with self.scan_failure(child):
            with self.assertRaisesRegex(OSError, "ordinary enumeration"):
                self.recheck(stage)

    # Scenario: Given a valid downloaded fixture, When existing identity fields are absent or wrong, Then reject them.
    # Purpose: Audit item/version/category must agree with the authenticated input and independently recomputed payload.
    def test_UnitT34_recheck_authenticates_existing_audit_identity(self):
        stage = self.make_artifact()
        original = proof.read_json(stage / "audit.json")
        self.assertEqual(self.recheck(stage)["category"], "blessings")
        for field, wrong in (("itemId", "darktide:blessing:other"), ("version", "1.13.3"), ("category", "skills")):
            for kind, value in (("missing", None), ("null", None), ("wrong-type", []), ("boolean", True), ("wrong-value", wrong)):
                with self.subTest(field=field, kind=kind):
                    changed = copy.deepcopy(original)
                    if kind == "missing":
                        del changed[field]
                    else:
                        changed[field] = value
                    proof.write_json(stage / "audit.json", changed)
                    with self.assertRaisesRegex(ValueError, "artifact audit identity"):
                        self.recheck(stage)

    # Scenario: Given matching forged input/output hashes, When auditing, Then recompute from published bytes.
    # Purpose: Agreement across artifact fields cannot establish a trustworthy input hash.
    def test_UnitT35_common_hash_forgery_is_rejected(self):
        for run in ("success", "drill"):
            for name in ("ai-input", "ai-output"):
                self.change(f"{run}/{name}.json", lambda v: v.update(inputHash="0" * 64))
        with self.assertRaisesRegex(ValueError, "published inputHash"):
            proof.audit_payload(self.root, self.item_id, self.source)

    # Scenario: Given all 27 actual files, When the recorded manifest is absent, malformed or incomplete, Then reject it.
    # Purpose: Download recheck must authenticate the existing stagedFiles field, including duplicates and unexpected entries.
    def test_UnitT36_recheck_authenticates_complete_recorded_manifest(self):
        stage = self.make_artifact()
        original = proof.read_json(stage / "audit.json")
        paths = original["stagedFiles"]
        for kind, value in (("missing", None), ("null", None), ("string", "audit.json"), ("mapping", {}),
                            ("wrong-entry-type", paths[:-1] + [1]), ("duplicate", paths + [paths[0]]),
                            ("duplicate-replaces-file", paths[:-1] + [paths[0]]), ("omitted", paths[:-1]),
                            ("extra", paths + ["extra.json"]), ("empty", [])):
            with self.subTest(kind=kind):
                changed = copy.deepcopy(original)
                if kind == "missing":
                    del changed["stagedFiles"]
                else:
                    changed["stagedFiles"] = value
                proof.write_json(stage / "audit.json", changed)
                with self.assertRaisesRegex(ValueError, "artifact staged manifest"):
                    self.recheck(stage)
        original["stagedFiles"] = list(reversed(paths))
        proof.write_json(stage / "audit.json", original)
        self.assertEqual(self.recheck(stage)["baseline"]["count"], 67)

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
            self.recheck(stage, wrong)
        required = stage / "success/ai-output.json"
        required.unlink()
        with self.assertRaisesRegex(ValueError, "artifact file set"):
            self.recheck(stage)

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
            self.recheck(stage, wrong)

    # Scenario: Given a downloaded audit's forged binding, When rechecking, Then compare recomputed evidence.
    # Purpose: Source-binding metadata must agree with the independent calculation, like call counts and B.
    def test_UnitT55_recheck_rejects_forged_recorded_source_binding(self):
        stage = self.make_artifact()
        self.change("artifact/audit.json", lambda v: v.update(sourceBinding=dict(inputHash="0" * 64)))
        with self.assertRaisesRegex(ValueError, "artifact recorded/recomputed mismatch"):
            self.recheck(stage)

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

    def audit_runtime(self, suffix="unit"):
        mods, skill = self.root / ("mods-" + suffix), self.root / ("skill-" + suffix)
        workflow = mods / ".github/workflows/syp-365-runner-proof.yml"
        workflow.parent.mkdir(parents=True)
        shutil.copyfile(Path(__file__).resolve().parents[3] / ".github/workflows/syp-365-runner-proof.yml", workflow)
        skill.mkdir()
        (skill / "UNIT-TEST-ONLY.txt").write_text("Synthetic checkout; no model or real runner is executed.")
        mods_sha, skill_sha = self.commit_fixture(mods), self.commit_fixture(skill)
        runtime = self.root / ("runtime-" + suffix)
        proof.stage_files(self.root, runtime, proof.whitelist("1.13.4", "blessings"))
        environment = dict(MODS_DIR=str(mods), SOURCE_DIR=str(self.source), SKILL_DIR=str(skill),
                           EXPECTED_MODS_SHA=mods_sha, EXPECTED_SOURCE_SHA=self.source_sha,
                           EXPECTED_SKILL_SHA=skill_sha, ITEM_ID=self.item_id, PROOF_ROOT=str(runtime),
                           FORMAL_OUTCOME="success", DRILL_OUTCOME="success", GITHUB_RUN_ID="12345",
                           PRE_AUDIT_SNAPSHOT_EXIT="0")
        for name in ("offline", "formal", "drill"):
            (runtime / (name + ".exit")).write_text("0")
        (runtime / "offline.tap").write_text("\n".join(f"ok {n} - {case} unit fixture" for n, case in enumerate(proof.RUNNER_CASES, 1)))
        with mock.patch.object(proof.os, "environ", environment):
            for phase in proof.PHASES:
                if phase != "post-audit":
                    proof.snapshot(phase)
        return runtime, environment

    # Scenario: Given only the pre-audit snapshot set, When rechecking, Then require a distinct post-audit boundary.
    # Purpose: A successful payload cannot hide mutations made during independent audit or staging.
    def test_UnitT75_recheck_rejects_pre_audit_only_boundaries(self):
        stage = self.make_artifact()
        self.change("artifact/audit.json", lambda v: v.update(boundaries=[b for b in v["boundaries"] if b["phase"] != "post-audit"]))
        with self.assertRaisesRegex(ValueError, "artifact boundary phases"):
            self.recheck(stage)

    # Scenario: Given clean fixed fixture checkouts, When audit/staging completes, Then observe the post boundary outside them.
    # Purpose: The real audit entry point must collect and compare all three checkouts and data after staging.
    def test_InterT80_audit_staging_records_real_post_boundary(self):
        runtime, environment = self.audit_runtime()
        with mock.patch.object(proof.os, "environ", environment):
            self.assertEqual(proof.audit(), 0)
        audit = proof.read_json(runtime / "staging/audit.json")
        self.assertEqual(audit["status"], "passed")
        self.assertEqual(audit["boundaries"][-1]["phase"], "post-audit")
        self.assertEqual(set(audit["boundaries"][-1]["checkouts"]), {"mods", "source", "skill"})
        self.assertEqual(audit["boundaries"][0]["data"], audit["boundaries"][-1]["data"])
        self.assertIs(audit["auditBoundary"]["dataUnchanged"], True)
        post = runtime / "state/post-audit.json"
        self.assertTrue(post.is_file())
        self.assertTrue(all(not post.resolve().is_relative_to(Path(environment[k]).resolve())
                            for k in ("MODS_DIR", "SOURCE_DIR", "SKILL_DIR")))
        self.assertEqual(len(proof.file_inventory(runtime / "staging")["files"]), 27)
        result = proof.recheck_artifact(runtime / "staging", self.source, environment["EXPECTED_SOURCE_SHA"],
            mods_sha=environment["EXPECTED_MODS_SHA"], skill_sha=environment["EXPECTED_SKILL_SHA"], run_id="12345")
        self.assertEqual(result["baseline"]["count"], 67)

    # Scenario: Given a missing post observation, When audit finalizes, Then keep the available whitelist and a failed audit.
    # Purpose: Merely keeping the earlier audit snapshot cannot satisfy the after-boundary guard.
    def test_InterT81_missing_post_snapshot_preserves_failed_artifact(self):
        runtime, environment = self.audit_runtime()
        take = proof.snapshot
        def missing(phase):
            return None if phase == "post-audit" else take(phase)
        with mock.patch.object(proof.os, "environ", environment), mock.patch.object(proof, "snapshot", side_effect=missing):
            self.assertEqual(proof.audit(), 1)
        audit = proof.read_json(runtime / "staging/audit.json")
        self.assertEqual(audit["status"], "failed")
        self.assertIn("boundary post-audit", audit["failedChecks"])
        self.assertEqual(len(proof.file_inventory(runtime / "staging")["files"]), 27)

    # Scenario: Given a mutation during staging, When the post boundary is collected, Then detect it and retain failure evidence.
    # Purpose: Cover data bytes, ignored files beyond porcelain, and both other checkout status boundaries.
    def test_InterT82_staging_mutations_are_detected_after_pre_audit_snapshot(self):
        for target in ("data", "ignored", "mods", "skill"):
            with self.subTest(target=target):
                runtime, environment = self.audit_runtime(target)
                original_stage = proof.stage_files
                changed = None
                def mutate(*args):
                    nonlocal changed
                    copied = original_stage(*args)
                    if target == "data":
                        changed = self.source / "data/1.13.4/blessings.json"
                        changed.write_bytes(changed.read_bytes() + b" ")
                    elif target == "ignored":
                        changed = self.source / ".pipeline-work/post-marker"
                        changed.parent.mkdir(exist_ok=True)
                        changed.write_text("UNIT TEST ONLY: staging-side mutation")
                    else:
                        changed = Path(environment[target.upper() + "_DIR"]) / "post-marker"
                        changed.write_text("UNIT TEST ONLY: staging-side mutation")
                    return copied
                original_data = (self.source / "data/1.13.4/blessings.json").read_bytes()
                try:
                    with mock.patch.object(proof.os, "environ", environment), mock.patch.object(proof, "stage_files", side_effect=mutate):
                        self.assertEqual(proof.audit(), 1)
                    audit = proof.read_json(runtime / "staging/audit.json")
                    self.assertIn("boundary post-audit", audit["failedChecks"])
                    self.assertEqual(len(proof.file_inventory(runtime / "staging")["files"]), 27)
                    if target == "data":
                        self.assertIs(audit["auditBoundary"]["dataUnchanged"], False)
                    if target == "ignored":
                        self.assertEqual(audit["boundaries"][0]["checkouts"]["source"]["status"]["stdout"], "")
                        self.assertEqual(audit["boundaries"][-1]["checkouts"]["source"]["status"]["stdout"], "")
                finally:
                    (self.source / "data/1.13.4/blessings.json").write_bytes(original_data)
                    if changed is not None and target != "data":
                        changed.unlink()

    # Scenario: Given a snapshot path resolving into a checkout, When recording post-audit, Then refuse the write.
    # Purpose: A redirected output ancestor must not turn the audit's own metadata into a checkout mutation.
    def test_UnitT83_post_snapshot_refuses_resolved_checkout_destination(self):
        runtime, environment = self.audit_runtime()
        target = runtime / "state/post-audit.json"
        original = Path.resolve
        def redirected(path, *args, **kwargs):
            return self.source / "unsafe-post.json" if path == target else original(path, *args, **kwargs)
        with mock.patch.object(proof.os, "environ", environment), mock.patch.object(Path, "resolve", new=redirected):
            with self.assertRaisesRegex(ValueError, "snapshot output boundary"):
                proof.snapshot("post-audit")
        self.assertFalse((self.source / "unsafe-post.json").exists())

    # Scenario: Given artifact-only run metadata, When rechecking, Then refuse to claim native Actions identity.
    # Purpose: Independent run ID and all three SHAs must be supplied from outside the downloaded artifact.
    def test_UnitT85_recheck_requires_independent_actions_metadata(self):
        stage = self.make_artifact()
        with self.assertRaisesRegex(ValueError, "Actions metadata"):
            proof.recheck_artifact(stage, self.source)

    # Scenario: Given an independent run ID or SHA mismatch, When rechecking, Then reject artifact identity.
    # Purpose: Success cannot be transferred across Actions runs or any of the three revisions.
    def test_UnitT86_recheck_rejects_each_native_metadata_mismatch(self):
        stage = self.make_artifact()
        for field, value in (("run_id", "67890"), ("mods_sha", "e" * 40),
                             ("source_sha", "e" * 40), ("skill_sha", "e" * 40)):
            with self.subTest(field=field), self.assertRaises(ValueError):
                self.recheck(stage, **{field: value})
        for field in ("run_id", "mods_sha", "source_sha", "skill_sha"):
            with self.subTest(missing=field), self.assertRaisesRegex(ValueError, "Actions metadata"):
                self.recheck(stage, **{field: None})

    # Scenario: Given an existing or unresolved staging destination, When auditing, Then never write there or enable upload.
    # Purpose: Exercise rejection with sentinels and denial substitutes, without reproducing an unsafe write.
    def test_UnitT87_rejected_staging_never_writes_or_enables_upload(self):
        for mode in ("existing", "redirected"):
            with self.subTest(mode=mode):
                runtime, environment = self.audit_runtime(mode)
                stage = runtime / "staging"
                sentinel_dir = stage if mode == "existing" else self.root / "sentinel-directory"
                sentinel_dir.mkdir()
                sentinel = sentinel_dir / "sentinel.txt"
                sentinel.write_bytes(b"owned test sentinel, unchanged")
                output = runtime / "github-output.txt"
                environment["GITHUB_OUTPUT"] = str(output)
                original_resolve, original_mkdir = Path.resolve, Path.mkdir
                mkdir_attempts = []
                def resolve(path, *args, **kwargs):
                    if mode == "redirected" and path == stage:
                        return sentinel_dir
                    return original_resolve(path, *args, **kwargs)
                def mkdir(path, *args, **kwargs):
                    if path == stage:
                        mkdir_attempts.append(str(path))
                        raise OSError("Denied test substitute: no destination creation during rejection")
                    return original_mkdir(path, *args, **kwargs)
                with mock.patch.object(proof.os, "environ", environment), mock.patch.object(Path, "resolve", new=resolve), \
                     mock.patch.object(Path, "mkdir", new=mkdir), \
                     mock.patch.object(proof, "write_json", side_effect=OSError("Denied test substitute: no writes")) as writer:
                    try:
                        code = proof.audit()
                    except OSError:
                        code = 1
                self.assertEqual(code, 1)
                writer.assert_not_called()
                self.assertEqual(mkdir_attempts, [])
                self.assertEqual(sentinel.read_bytes(), b"owned test sentinel, unchanged")
                self.assertEqual([p.name for p in sentinel_dir.iterdir()], ["sentinel.txt"])
                self.assertFalse(output.exists())

    # Scenario: Given a newly owned safe staging root, When auditing, Then publish only that verified path.
    # Purpose: Upload capability must be emitted by successful destination and whitelist validation, including safe failed runs.
    def test_InterT88_owned_staging_enables_upload_after_manifest_validation(self):
        runtime, environment = self.audit_runtime()
        output = runtime / "github-output.txt"
        environment["GITHUB_OUTPUT"] = str(output)
        with mock.patch.object(proof.os, "environ", environment):
            self.assertEqual(proof.audit(), 0)
        text = output.read_text()
        self.assertIn("upload_ready=true\n", text)
        self.assertIn("staging_path=" + str((runtime / "staging").resolve()) + "\n", text)
        self.assertEqual(len(proof.file_inventory(runtime / "staging")["files"]), 27)

    # Scenario: Given the upload step, When removing its validated-output guard, Then reject the workflow.
    # Purpose: always() alone must not upload a rejected or unknown staging destination.
    def test_UnitT89_workflow_upload_requires_owned_staging_output(self):
        workflow = (Path(__file__).resolve().parents[3] / ".github/workflows/syp-365-runner-proof.yml").read_text()
        guarded = "if: always() && steps.audit.outputs.upload_ready == 'true'"
        self.assertIn(guarded, workflow)
        self.assertIn("path: ${{ steps.audit.outputs.staging_path }}", workflow)
        for altered in (workflow.replace(guarded, "if: always()"),
                        workflow.replace("path: ${{ steps.audit.outputs.staging_path }}", "path: ${{ runner.temp }}/syp365-proof/staging")):
            with self.assertRaises(ValueError):
                proof.workflow_guard(altered)

    # Scenario: Given an earlier clean pre-audit record but a failed current capture, When auditing, Then preserve failure.
    # Purpose: A same-SHA file cannot substitute for this invocation's unsuccessful pre-boundary.
    def test_InterT90_current_pre_snapshot_failure_cannot_reuse_clean_record(self):
        runtime, environment = self.audit_runtime()
        environment["PRE_AUDIT_SNAPSHOT_EXIT"] = "1"
        with mock.patch.object(proof.os, "environ", environment):
            with self.assertRaises(ValueError):
                proof.snapshot("audit")
            self.assertEqual(proof.audit(), 1)
        value = proof.read_json(runtime / "staging/audit.json")
        self.assertIn("pre-audit snapshot outcome", value["failedChecks"])
        self.assertEqual(value["status"], "failed")
        self.assertEqual(len(proof.file_inventory(runtime / "staging")["files"]), 27)

    # Scenario: Given a wrong phase or another run's private record, When auditing, Then reject both.
    # Purpose: Apply the same ordered-phase checks as recheck and bind private snapshots to the current run.
    def test_InterT91_private_boundary_phase_and_run_identity_are_checked(self):
        for field, invalid in (("phase", "formal"), ("runId", "67890")):
            with self.subTest(field=field):
                runtime, environment = self.audit_runtime(field)
                path = runtime / "state/offline.json"
                value = proof.read_json(path)
                value[field] = invalid
                proof.write_json(path, value)
                with mock.patch.object(proof.os, "environ", environment):
                    self.assertEqual(proof.audit(), 1)
                audit = proof.read_json(runtime / "staging/audit.json")
                self.assertIn("boundary offline", audit["failedChecks"])
                self.assertTrue(all("runId" not in b for b in audit["boundaries"]))

    # Scenario: Given the audit step shell, When inspecting it, Then require propagation of the current capture's exit.
    # Purpose: The pre-audit failure flag must be consumed, not merely assigned and ignored.
    def test_UnitT92_workflow_passes_current_pre_snapshot_exit_to_audit(self):
        text = (Path(__file__).resolve().parents[3] / ".github/workflows/syp-365-runner-proof.yml").read_text()
        self.assertIn('PRE_AUDIT_SNAPSHOT_EXIT="$snapshot_exit"', text)
        with self.assertRaises(ValueError):
            proof.workflow_guard(text.replace('PRE_AUDIT_SNAPSHOT_EXIT="$snapshot_exit"', 'UNUSED_EXIT="$snapshot_exit"'))

    # Scenario: Given one unreadable, rejected-link or failed-copy payload, When staging, Then retain safe files on both sides.
    # Purpose: Per-file errors must neither stop later collection nor publish a partial file or fictional manifest.
    def test_InterT93_per_file_failure_preserves_complete_safe_whitelist_files(self):
        paths = proof.whitelist("1.13.4", "blessings")
        fault = "success/ai-output.json"
        for mode in ("read", "copy", "link-rejection"):
            with self.subTest(mode=mode):
                runtime, environment = self.audit_runtime(mode)
                environment["GITHUB_OUTPUT"] = str(runtime / "github-output.txt")
                original_read, original_copy, original_safe = Path.read_bytes, proof.shutil.copyfile, proof.safe_file
                before = proof.file_inventory(runtime, paths)
                def read(path):
                    if mode == "read" and path == runtime / fault:
                        raise OSError("unit-only source read failure")
                    return original_read(path)
                def copy(source, destination):
                    if mode == "copy" and Path(source) == runtime / fault:
                        # Do not reproduce a direct partial-file publication in the old implementation.
                        self.assertTrue(Path(destination).name.startswith(".syp365-"), "copy must use a private temporary file")
                        Path(destination).write_bytes(b"UNIT ONLY: incomplete temporary copy")
                        raise OSError("unit-only interrupted copy")
                    return original_copy(source, destination)
                def safe(root, relative):
                    if mode == "link-rejection" and Path(root) == runtime and relative == fault:
                        raise ValueError("unit-only linked source rejection")
                    return original_safe(root, relative)
                with mock.patch.object(proof.os, "environ", environment), mock.patch.object(Path, "read_bytes", new=read), \
                     mock.patch.object(proof.shutil, "copyfile", side_effect=copy), mock.patch.object(proof, "safe_file", side_effect=safe):
                    self.assertEqual(proof.audit(), 1)
                stage = runtime / "staging"
                value = proof.read_json(stage / "audit.json")
                self.assertEqual(value["status"], "failed")
                self.assertTrue(any(fault in check for check in value["failedChecks"]))
                self.assertTrue((stage / paths[0]).is_file())
                self.assertTrue((stage / paths[-1]).is_file())
                self.assertFalse((stage / fault).exists())
                actual = [entry["path"] for entry in proof.file_inventory(stage)["files"]]
                self.assertEqual(sorted(value["stagedFiles"]), actual)
                self.assertEqual(len(actual), 26)
                for relative in actual:
                    if relative != "audit.json":
                        self.assertEqual((stage / relative).read_bytes(), (runtime / relative).read_bytes())
                self.assertFalse(any(".syp365-" in path for path in actual))
                self.assertEqual(proof.file_inventory(runtime, paths), before)
                self.assertIn("upload_ready=true", (runtime / "github-output.txt").read_text())

    # Scenario: Given a normal summary path with open/write failures, When finalizing, Then preserve a failed audit and exit.
    # Purpose: Summary errors must never leave an uploadable passed audit beside a failed native step.
    def test_InterT94_summary_open_or_write_failure_keeps_audit_failed(self):
        import builtins
        for mode in ("open", "write", "normal"):
            with self.subTest(mode=mode):
                runtime, environment = self.audit_runtime(mode)
                summary = runtime / "step-summary.md"
                summary.write_text("UNIT TEST ONLY\n")
                environment.update(GITHUB_STEP_SUMMARY=str(summary), GITHUB_OUTPUT=str(runtime / "github-output.txt"))
                original_open = builtins.open
                def open_file(path, *args, **kwargs):
                    if Path(path) == summary and mode != "normal":
                        if mode == "open":
                            raise OSError("unit-only summary open error")
                        handle = mock.MagicMock()
                        handle.__enter__.return_value.write.side_effect = OSError("unit-only summary write error")
                        handle.__exit__.return_value = False
                        return handle
                    return original_open(path, *args, **kwargs)
                with mock.patch.object(proof.os, "environ", environment), mock.patch.object(builtins, "open", side_effect=open_file):
                    try:
                        code = proof.audit()
                    except OSError:
                        code = 1
                value = proof.read_json(runtime / "staging/audit.json")
                if mode == "normal":
                    self.assertEqual(code, 0)
                    self.assertEqual(value["status"], "passed")
                    self.assertIn("native audit step outcome", summary.read_text())
                else:
                    self.assertEqual(code, 1)
                    self.assertEqual(value["status"], "failed")
                    self.assertIn("step summary", value["failedChecks"])
                self.assertIn("audit_status=" + value["status"], (runtime / "github-output.txt").read_text())

    # Scenario: Given an interrupted final serialization, When publishing metadata, Then keep the provisional failed version.
    # Purpose: An in-progress final write must never replace the valid failure audit or enter an upload manifest.
    def test_InterT95_final_audit_write_failure_preserves_provisional_failure(self):
        runtime, environment = self.audit_runtime()
        environment["GITHUB_OUTPUT"] = str(runtime / "github-output.txt")
        original_write = proof.write_json
        def write(path, value):
            if isinstance(value, dict) and value.get("status") == "passed":
                self.assertTrue(Path(path).name.startswith(".syp365-"), "metadata must use a private temporary file")
                Path(path).write_bytes(b"{")
                raise OSError("unit-only final metadata write failure")
            return original_write(path, value)
        with mock.patch.object(proof.os, "environ", environment), mock.patch.object(proof, "write_json", side_effect=write):
            self.assertEqual(proof.audit(), 1)
        stage = runtime / "staging"
        value = proof.read_json(stage / "audit.json")
        self.assertEqual(value["status"], "failed")
        self.assertEqual(sorted(value["stagedFiles"]), [e["path"] for e in proof.file_inventory(stage)["files"]])
        self.assertEqual(len(proof.file_inventory(stage)["files"]), 27)
        self.assertIn("audit_status=failed", (runtime / "github-output.txt").read_text())

    # Scenario: Given an uploadable path, When native audit failed, Then permit only a verified failed diagnostic audit.
    # Purpose: A partial output-file failure cannot publish passed metadata from an unsuccessful native step.
    def test_UnitT96_workflow_requires_native_success_or_verified_failed_audit(self):
        text = (Path(__file__).resolve().parents[3] / ".github/workflows/syp-365-runner-proof.yml").read_text()
        condition = "(steps.audit.outcome == 'success' || steps.audit.outputs.audit_status == 'failed')"
        self.assertIn(condition, text)
        with self.assertRaises(ValueError):
            proof.workflow_guard(text.replace(condition, "true"))
