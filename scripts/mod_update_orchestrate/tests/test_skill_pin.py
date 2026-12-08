import ast
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import textwrap
from types import SimpleNamespace
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[3]
PIN_PATH = ROOT / "config/skill-pin.json"
REPOSITORY = "SyuanTsai/Skill-Darktide-Translate"

# SYP-419 intentionally smoke-tests this specific historical runner snapshot.
HISTORICAL_SMOKE = "claude-runner-smoke.yml"
HISTORICAL_SMOKE_SHA = "566acf556751903ebd0a536dd77f1b67bef6deaa"
PROOF_CHECKOUT = ("syp-365-runner-proof.yml", "proof")
EXPECTED_CHECKOUTS = {
    (HISTORICAL_SMOKE, "smoke"),
    ("mod-private-fix.yml", "detect"),
    ("mod-update-localization-lint.yml", "lint"),
    ("mod-update-orchestrate.yml", "discover"),
    ("mod-update-orchestrate.yml", "process"),
    ("mod-update-tests.yml", "test"),
    PROOF_CHECKOUT,
}


def _step_field(step, field):
    key = re.escape(field)
    match = re.search(rf'''(?m)^[ \t]*(?:-[ \t]+)?(?:{key}|"{key}"|'{key}'):[ \t]*(.+?)[ \t]*$''', step)
    return match.group(1).strip("\"'") if match else None


def _workflow_files(directory):
    return sorted(path for path in directory.iterdir() if path.is_file() and path.suffix in (".yml", ".yaml"))


class SkillPinTests(unittest.TestCase):
    def _assert_proof_permissions(self, content, indent):
        spaces = " " * indent
        matches = re.findall(rf"(?m)^{spaces}permissions:[ \t]*\n((?:^{spaces} [^\n]*\n|^[ \t]*\n)*)", content)
        self.assertEqual(len(matches), 1, "proof permissions must be explicit and unique")
        entries = [line.strip() for line in matches[0].splitlines() if line.strip() and not line.lstrip().startswith("#")]
        self.assertEqual(entries, ["contents: read"], "proof permissions must be contents: read only")

    def _assert_proof_gate(self, producer):
        self.assertIsNone(_step_field(producer, "if"), "proof gate must not be conditional")
        self.assertIsNone(_step_field(producer, "continue-on-error"), "proof gate must fail closed")
        self.assertIn(_step_field(producer, "shell"), (None, "bash"))
        body = re.split(r"(?m)^        run: \|[ \t]*\n", producer)
        self.assertEqual(len(body), 2, "proof gate must have one literal run block")
        script = textwrap.dedent(body[1]).strip()
        match = re.fullmatch(r"python - <<'PY'\n(.*)\nPY", script, re.S)
        self.assertIsNotNone(match, "proof gate must propagate Python failure without shell wrappers")
        try:
            tree = ast.parse(match.group(1))
        except SyntaxError as error:
            self.fail(f"proof gate Python syntax: {error}")
        # Execute only a bounded, read-only subset, with an environment containing no credentials.
        allowed = (ast.Module, ast.Import, ast.alias, ast.For, ast.Tuple, ast.Constant,
                   ast.If, ast.UnaryOp, ast.Not, ast.Call, ast.Attribute, ast.Subscript,
                   ast.Name, ast.Load, ast.Store, ast.Raise)
        names = ("EXPECTED_MODS_SHA", "EXPECTED_SOURCE_SHA", "EXPECTED_SKILL_SHA")
        loops = [node for node in ast.walk(tree) if isinstance(node, ast.For)]
        self.assertEqual(len(loops), 1, "proof gate must check the three fixed SHA bindings")
        self.assertEqual(ast.literal_eval(loops[0].iter), names)
        self.assertEqual(ast.dump(loops[0].target), "Name(id='name', ctx=Store())")
        for node in ast.walk(tree):
            self.assertIsInstance(node, allowed, "proof gate contains unsupported executable syntax")
            if isinstance(node, ast.Import):
                self.assertTrue(all(alias.name in ("os", "re") and alias.asname is None for alias in node.names))
            if isinstance(node, ast.Name):
                self.assertIn(node.id, ("os", "re", "name", "SystemExit"))
            if isinstance(node, ast.Attribute):
                self.assertIsInstance(node.value, ast.Name)
                self.assertIn((node.value.id, node.attr), (("os", "environ"), ("re", "fullmatch")))
            if isinstance(node, ast.Call):
                function = ast.unparse(node.func)
                self.assertIn(function, ("re.fullmatch", "SystemExit"))
                self.assertEqual(node.keywords, [])
                if function == "re.fullmatch":
                    self.assertEqual(len(node.args), 2)
                    self.assertIsInstance(node.args[0], ast.Constant)
                    self.assertIn(node.args[0].value, (r"[0-9a-f]{40}", r"darktide:(skill|blessing):[a-z0-9_.:-]+"))
        code = compile(tree, "<proof-sha-gate-unit-test>", "exec")
        valid = {name: "a" * 40 for name in names}
        valid["ITEM_ID"] = "darktide:blessing:unit_test"
        def execute(environment):
            # Never clear native environment variables: Windows can lose empty
            # values when restoring os.environ (including Git's injected config).
            modules = {"os": SimpleNamespace(environ=dict(environment)), "re": re}
            exec(code, {"__builtins__": {"__import__": lambda name, *args: modules[name], "SystemExit": SystemExit}})
        try:
            execute(valid)
        except SystemExit:
            self.fail("proof gate rejects canonical SHA inputs")
        for name in names:
            for bad in ("", "a" * 39, "a" * 41, "A" * 40, "g" * 40, "a" * 40 + "\n", "main"):
                with self.subTest(binding=name, bad=bad), self.assertRaises(SystemExit):
                    execute(dict(valid, **{name: bad}))

    def _assert_proof_policy(self, content, job, steps, index, step):
        def unique(field, text=step):
            key = re.escape(field)
            self.assertEqual(len(re.findall(rf'''(?m)^[ \t]*(?:{key}|"{key}"|'{key}'):''', text)), 1,
                             "proof checkout field must be unique: " + field)
            return _step_field(text, field)
        self.assertEqual(unique("repository"), REPOSITORY)
        self.assertEqual(unique("ref"), "${{ inputs.skill_sha }}")
        self.assertEqual(unique("persist-credentials"), "false")
        self.assertEqual(unique("EXPECTED_SKILL_SHA", job), "${{ inputs.skill_sha }}")
        self.assertEqual(unique("EXPECTED_SOURCE_SHA", job), "${{ inputs.source_sha }}")
        self.assertEqual(unique("EXPECTED_MODS_SHA", job), "${{ github.sha }}")
        self.assertEqual(_step_field(job, "shell"), "bash")
        self.assertNotIn("config/skill-pin.json", content)
        self.assertNotIn("skill_pin.py", content)
        events = re.findall(r"(?ms)^on:[ \t]*\n(.*?)(?=^[^ \t\r\n#]|\Z)", content)
        self.assertEqual(len(events), 1, "proof must have one explicit trigger mapping")
        event_lines = [line.strip() for line in events[0].splitlines()
                       if line.startswith("  ") and not line.startswith("   ") and line.strip()
                       and not line.lstrip().startswith("#")]
        self.assertEqual(event_lines, ["workflow_dispatch:"])
        self._assert_proof_permissions(content, 0)
        self._assert_proof_permissions(job, 4)
        gates = [(i, value) for i, value in enumerate(steps)
                 if _step_field(value, "name") == "Validate dispatch before executing checked-out code"]
        self.assertEqual(len(gates), 1, "proof must have one SHA preflight gate")
        gate_index, producer = gates[0]
        self.assertLess(gate_index, index, "proof gate must precede the Skill checkout")
        first_checkout = next(i for i, value in enumerate(steps) if (_step_field(value, "uses") or "").startswith("actions/checkout@"))
        self.assertLess(gate_index, first_checkout, "proof gate must precede every checkout")
        self._assert_proof_gate(producer)

    def _proof_fixture(self):
        return (ROOT / ".github/workflows/syp-365-runner-proof.yml").read_text(encoding="utf-8")

    # Scenario: Given the named proof job, When its input-SHA policy is checked, Then allow that job only.
    # Purpose: Keep the proof's independently supplied Skill revision separate from the shared pin.
    def test_UnitT18_proof_job_accepts_validated_input_sha_only(self):
        self.assertEqual(self._assert_workflow("syp-365-runner-proof.yml", self._proof_fixture()),
                         [("syp-365-runner-proof.yml", "proof")])

    # Scenario: Given one invalid checkout field, When inspecting proof, Then reject it.
    # Purpose: A dedicated policy must still require the fixed repository, input ref and credential boundary.
    def test_UnitT19_proof_rejects_literal_ref_wrong_repository_and_credentials(self):
        valid = self._proof_fixture()
        checkout = "repository: SyuanTsai/Skill-Darktide-Translate\n          ref: ${{ inputs.skill_sha }}\n          path: skill\n          persist-credentials: false"
        self.assertIn(checkout, valid)
        for replacement in [checkout.replace("${{ inputs.skill_sha }}", "a" * 40),
                            checkout.replace("SyuanTsai/Skill-Darktide-Translate", "someone/other"),
                            checkout.replace("persist-credentials: false", "persist-credentials: true"),
                            checkout + "\n          ref: main"]:
            with self.subTest(replacement=replacement), self.assertRaises(AssertionError):
                self._assert_workflow("syp-365-runner-proof.yml", valid.replace(checkout, replacement))

    # Scenario: Given a weakened or misplaced preflight, When inspecting proof, Then reject before checkout.
    # Purpose: Validate actual fail-closed handling of canonical full SHAs, including trailing newline and uppercase.
    def test_UnitT20_proof_requires_prior_executable_fail_closed_sha_gate(self):
        valid = self._proof_fixture()
        start = valid.index("      - name: Validate dispatch before executing checked-out code")
        end = valid.index("      - uses: actions/checkout@v4", start)
        gate = valid[start:end]
        altered = [valid.replace(gate, ""),
                   valid.replace("[0-9a-f]{40}", "[0-9a-f]{39}", 1),
                   valid.replace("not re.fullmatch", "re.fullmatch", 1),
                   valid.replace("raise SystemExit('Invalid full SHA')", "pass", 1),
                   valid.replace("'EXPECTED_SKILL_SHA')", "'EXPECTED_SOURCE_SHA')", 1),
                   valid.replace(gate, gate.replace("        run:", "        if: false\n        run:")),
                   valid.replace(gate, gate.replace("        run:", "        continue-on-error: true\n        run:")),
                   valid.replace(gate, "").replace("      - name: Record initial checkout boundary", gate + "      - name: Record initial checkout boundary")]
        for content in altered:
            with self.subTest(content=content[:300]), self.assertRaises(AssertionError):
                self._assert_workflow("syp-365-runner-proof.yml", content)

    # Scenario: Given broader triggers, permissions or a shared-pin read, When inspecting proof, Then fail.
    # Purpose: The sole exception does not grant automated execution, write permission or shared pin access.
    def test_UnitT21_proof_requires_manual_read_only_policy_without_shared_pin(self):
        valid = self._proof_fixture()
        for content in [valid.replace("workflow_dispatch:", "pull_request:", 1),
                        valid.replace("  workflow_dispatch:", "  schedule: []\n  workflow_dispatch:", 1),
                        valid.replace("contents: read", "contents: write", 1),
                        valid.replace("  contents: read", "  contents: read\n  issues: write", 1),
                        valid.replace("      contents: read", "      contents: read\n      issues: write", 1),
                        valid.replace("EXPECTED_SKILL_SHA: ${{ inputs.skill_sha }}", "EXPECTED_SKILL_SHA: " + "a" * 40),
                        valid + "\n# reads config/skill-pin.json\n"]:
            with self.subTest(content=content[:300]), self.assertRaises(AssertionError):
                self._assert_workflow("syp-365-runner-proof.yml", content)

    # Scenario: Given an unlisted workflow or job with the same checkout, When scanned, Then reject it.
    # Purpose: Keep exact global checkout set/count assertions and the generic policy for every other job.
    def test_UnitT22_proof_exception_does_not_cover_unknown_names_or_duplicate_checkouts(self):
        valid = self._proof_fixture()
        with self.assertRaises(AssertionError):
            self._assert_workflow("unknown.yml", valid)
        with self.assertRaises(AssertionError):
            self._assert_workflow("syp-365-runner-proof.yml", valid.replace("  proof:\n", "  other:\n", 1))
        checkout_start = valid.index("      - uses: actions/checkout@v4\n        with:\n          repository: SyuanTsai/Skill-Darktide-Translate")
        checkout_end = valid.index("      - name: Record initial checkout boundary", checkout_start)
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)
            (path / "syp-365-runner-proof.yml").write_text(valid[:checkout_end] + valid[checkout_start:checkout_end] + valid[checkout_end:])
            with self.assertRaisesRegex(AssertionError, "multiple Skill checkouts"):
                self._assert_checkouts(path, {("syp-365-runner-proof.yml", "proof")})

    # Scenario: Given removal of the named policy, When scanning the actual workflow, Then fail again.
    # Purpose: A mutation counterexample proves that the B1 rule, rather than suppressed enumeration, makes UnitT02 green.
    def test_UnitT23_removing_proof_policy_restores_original_red(self):
        with patch.dict(self._assert_workflow.__globals__, PROOF_CHECKOUT=("not-the-proof.yml", "proof")):
            with self.assertRaises(AssertionError):
                self._assert_workflow("syp-365-runner-proof.yml", self._proof_fixture())

    # Scenario: Given quoted YAML keys, When they add an event or override the checkout, Then reject them.
    # Purpose: Alternate key spelling cannot evade the exact manual trigger or validated ref policy.
    def test_UnitT24_quoted_events_and_duplicate_bindings_cannot_evade_proof_policy(self):
        valid = self._proof_fixture()
        for content in [
            valid.replace("  workflow_dispatch:", "  'schedule': []\n  workflow_dispatch:", 1),
            valid.replace("          ref: ${{ inputs.skill_sha }}", "          ref: ${{ inputs.skill_sha }}\n          'ref': main", 1),
            valid.replace("      EXPECTED_SKILL_SHA: ${{ inputs.skill_sha }}",
                          "      EXPECTED_SKILL_SHA: ${{ inputs.skill_sha }}\n      'EXPECTED_SKILL_SHA': main", 1),
        ]:
            with self.subTest(content=content[:300]), self.assertRaises(AssertionError):
                self._assert_workflow("syp-365-runner-proof.yml", content)

    def _assert_checkouts(self, directory, expected):
        found = []
        for workflow in _workflow_files(directory):
            found.extend(self._assert_workflow(workflow.name, workflow.read_text(encoding="utf-8")))
        self.assertEqual(set(found), expected, "Skill checkout set does not match the expected workflows and jobs")
        self.assertEqual(len(found), len(expected), "a workflow job has multiple Skill checkouts")

    def _assert_workflow(self, workflow_name, content):
        found = []
        jobs_text = content.split("\njobs:\n", 1)
        if len(jobs_text) != 2:
            return found
        jobs = re.split(r"(?m)^  ([A-Za-z0-9_-]+):[ \t]*$", jobs_text[1])
        for job_name, job in zip(jobs[1::2], jobs[2::2]):
            steps = re.split(r"(?m)(?=^      - [^:\r\n]+:)", job)
            for index, step in enumerate(steps):
                uses = _step_field(step, "uses") or ""
                if not uses.startswith("actions/checkout@"):
                    continue
                repository = _step_field(step, "repository")
                path = _step_field(step, "path")
                dynamic_repository = re.fullmatch(
                    r"\$\{\{\s*steps\.[\w-]+\.outputs\.repository\s*\}\}", repository or ""
                )
                if repository != REPOSITORY and path not in (".skill", "skill") and not dynamic_repository:
                    continue
                found.append((workflow_name, job_name))
                ref = _step_field(step, "ref")
                if workflow_name == HISTORICAL_SMOKE and job_name == "smoke":
                    self.assertEqual(repository, REPOSITORY)
                    self.assertEqual(ref, HISTORICAL_SMOKE_SHA)
                    self.assertEqual(_step_field(job, "SKILL_SHA"), HISTORICAL_SMOKE_SHA)
                    continue
                if (workflow_name, job_name) == PROOF_CHECKOUT:
                    self._assert_proof_policy(content, job, steps, index, step)
                    continue
                self.assertNotRegex(ref or "", r"\A[0-9a-fA-F]{40}\Z")
                match = re.fullmatch(r"\$\{\{\s*steps\.([\w-]+)\.outputs\.sha\s*\}\}", ref or "")
                self.assertIsNotNone(match, "checkout ref must use a step output")
                step_id = match.group(1)
                self.assertEqual(repository, f"${{{{ steps.{step_id}.outputs.repository }}}}")
                producers = [(i, s) for i, s in enumerate(steps) if _step_field(s, "id") == step_id]
                self.assertEqual(len(producers), 1, "the pin step id must be unique in the job")
                producer_index, producer = producers[0]
                self.assertLess(producer_index, index, "the pin step must precede the checkout")
                self.assertIn('python3 scripts/skill_pin.py >> "$GITHUB_OUTPUT"', producer)
                self.assertEqual(_step_field(producer, "if"), _step_field(step, "if"),
                                 "producer and checkout conditions must match")
                mod_checkouts = [s for s in steps[:producer_index] if (
                    (_step_field(s, "uses") or "").startswith("actions/checkout@")
                    and _step_field(s, "repository") is None
                )]
                self.assertTrue(mod_checkouts, "the MOD repository must be checked out before the pin step")
                mod_path = _step_field(mod_checkouts[-1], "path") or "."
                run_path = (_step_field(producer, "working-directory") or
                            _step_field(steps[0], "working-directory") or ".")
                self.assertEqual(run_path, mod_path, "the pin reader must run in the MOD checkout")
        return found

    # Scenario: The repository's Skill pin is read as JSON.
    # Purpose: Given the configuration, when parsed, then its repository and SHA are valid.
    def test_UnitT01_config_has_valid_repository_and_sha(self):
        # Given the repository pin, when parsed.
        pin = json.loads(PIN_PATH.read_text(encoding="utf-8"))
        # Then its repository and SHA are valid.
        self.assertEqual(pin["repository"], REPOSITORY)
        self.assertRegex(pin["sha"], r"\A[0-9a-f]{40}\Z")

    # Scenario: A workflow checks out the Skill repository.
    # Purpose: Given each checkout, when inspected, then both values come from its validated pin step.
    def test_UnitT02_skill_checkouts_use_the_pin_step(self):
        # Given all workflow files, when checked, then every expected checkout is validated.
        self._assert_checkouts(ROOT / ".github/workflows", EXPECTED_CHECKOUTS)

    # Scenario: The configured Skill SHA is already used elsewhere in tracked text.
    # Purpose: Given tracked files, when searched, then only the pin file contains that SHA.
    def test_UnitT03_configured_sha_is_not_duplicated_in_tracked_files(self):
        # Given the configured SHA and tracked files.
        needle = json.loads(PIN_PATH.read_text(encoding="utf-8"))["sha"].encode("ascii")
        tracked = subprocess.run(["git", "ls-files", "-z"], cwd=ROOT, check=True, capture_output=True).stdout
        duplicates = []
        # When eligible tracked text files are searched.
        for raw in tracked.split(b"\0"):
            if not raw:
                continue
            name = os.fsdecode(raw).replace("\\", "/")
            if name == "config/skill-pin.json" or name.startswith((".hash/", "Warhammer 40,000 DARKTIDE/")):
                continue
            path = ROOT / name
            if not path.is_file():
                continue
            data = path.read_bytes()
            if b"\0" not in data and needle in data:
                duplicates.append(name)
        # Then no eligible file duplicates the configured SHA.
        self.assertEqual(duplicates, [], "configured SHA duplicated in tracked files")

    # Scenario: A Skill pin is malformed or points to another repository.
    # Purpose: Given invalid JSON or fields, when loaded, then validation fails closed.
    def test_UnitT04_loader_rejects_invalid_pins(self):
        from scripts.skill_pin import load_skill_pin

        # Given malformed pins and pins with invalid fields.
        invalid = [
            "{", "[]", "{}", json.dumps({"repository": REPOSITORY, "sha": "a" * 39}),
            json.dumps({"repository": REPOSITORY, "sha": "A" * 40}),
            json.dumps({"repository": REPOSITORY, "sha": "g" * 40}),
            json.dumps({"repository": REPOSITORY, "sha": "a" * 40 + "\n"}),
            json.dumps({"repository": REPOSITORY, "sha": 123}),
            json.dumps({"repository": REPOSITORY.lower(), "sha": "a" * 40}),
            json.dumps({"repository": REPOSITORY + "\n", "sha": "a" * 40}),
            '{"repository": "wrong", "repository": "' + REPOSITORY + '", "sha": "' + "a" * 40 + '"}',
        ]
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "pin.json"
            for payload in invalid:
                with self.subTest(payload=payload):
                    path.write_text(payload, encoding="utf-8")
                    # When loaded, then every invalid pin is rejected.
                    with self.assertRaises((ValueError, TypeError)):
                        load_skill_pin(path)

    # Scenario: A workflow or PowerShell bridge invokes the shared pin reader.
    # Purpose: Given a valid or invalid pin, when run as a CLI, then outputs are correct or empty on failure.
    def test_UnitT05_cli_outputs_only_validated_values(self):
        # Given a copied CLI with a temporary valid pin.
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "scripts").mkdir()
            (root / "config").mkdir()
            script = root / "scripts/skill_pin.py"
            shutil.copyfile(ROOT / "scripts/skill_pin.py", script)
            pin_file = root / "config/skill-pin.json"
            pin = {"repository": REPOSITORY, "sha": "a" * 40}
            pin_file.write_text(json.dumps(pin), encoding="utf-8")
            for args, expected in (([], f"repository={REPOSITORY}\nsha={'a' * 40}\n"),
                                   (["--sha"], "a" * 40 + "\n")):
                with self.subTest(args=args):
                    # When the CLI is run, then it prints the validated values.
                    result = subprocess.run([sys.executable, str(script), *args], capture_output=True, text=True)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(result.stdout, expected)
            pin_file.write_text('{"repository": "wrong", "sha": "' + "a" * 40 + '"}', encoding="utf-8")
            for args in ([], ["--sha"]):
                with self.subTest(invalid_args=args):
                    # When the pin is invalid, then the CLI fails without printing values.
                    result = subprocess.run([sys.executable, str(script), *args], capture_output=True, text=True)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertEqual(result.stdout, "")

    # Scenario: A Skill checkout starts with an if field and contains a hard-coded SHA.
    # Purpose: Given that workflow, when checked, then the invalid checkout is rejected.
    def test_UnitT06_rejects_if_first_checkout_with_hardcoded_sha(self):
        # Given a hard-coded checkout beginning with if.
        workflow = f'''\njobs:
  sample:
    steps:
      - uses: actions/checkout@v4
      - name: Read Skill pin
        id: skill_pin
        run: python3 scripts/skill_pin.py >> "$GITHUB_OUTPUT"
      - uses: actions/setup-python@v5
      - if: always()
        uses: actions/checkout@v4
        with:
          repository: {REPOSITORY}
          ref: {"a" * 40}
          path: .skill
'''
        # When checked, then the hard-coded SHA is rejected.
        with self.assertRaisesRegex(AssertionError, "[Rr]egex"):
            self._assert_workflow("fixture.yml", workflow)

    # Scenario: Only the pin producer has a condition.
    # Purpose: Given mismatched conditions, when checked, then the workflow is rejected.
    def test_UnitT07_rejects_producer_condition_without_checkout_condition(self):
        # Given a producer with a condition and a checkout without one.
        workflow = '''\njobs:
  sample:
    steps:
      - uses: actions/checkout@v4
      - name: Read Skill pin
        id: skill_pin
        if: always()
        run: python3 scripts/skill_pin.py >> "$GITHUB_OUTPUT"
      - uses: actions/checkout@v4
        with:
          repository: ${{ steps.skill_pin.outputs.repository }}
          ref: ${{ steps.skill_pin.outputs.sha }}
          path: .skill
'''
        # When checked, then the mismatched conditions are rejected.
        with self.assertRaisesRegex(AssertionError, "conditions must match"):
            self._assert_workflow("fixture.yml", workflow)

    # Scenario: A second step repeats the pin producer's id after the checkout.
    # Purpose: Given a duplicate id, when checked, then the workflow is rejected.
    def test_UnitT08_rejects_duplicate_producer_id_after_checkout(self):
        # Given a repeated producer id after the checkout.
        workflow = '''\njobs:
  sample:
    steps:
      - uses: actions/checkout@v4
      - name: Read Skill pin
        id: skill_pin
        run: python3 scripts/skill_pin.py >> "$GITHUB_OUTPUT"
      - uses: actions/checkout@v4
        with:
          repository: ${{ steps.skill_pin.outputs.repository }}
          ref: ${{ steps.skill_pin.outputs.sha }}
          path: .skill
      - name: Duplicate producer
        id: skill_pin
        run: echo duplicate
'''
        # When checked, then the duplicate is rejected.
        with self.assertRaisesRegex(AssertionError, "unique in the job"):
            self._assert_workflow("fixture.yml", workflow)

    # Scenario: A workflow with the .yaml extension has a conditional Skill checkout.
    # Purpose: Given a .yaml file, when workflows are scanned, then its valid checkout is checked.
    def test_UnitT09_yaml_extension_and_if_first_valid_checkout_are_checked(self):
        # Given a valid workflow whose checkout starts with if.
        workflow = '''\njobs:
  sample:
    steps:
      - uses: actions/checkout@v4
      - name: Read Skill pin
        id: skill_pin
        if: always()
        run: python3 scripts/skill_pin.py >> "$GITHUB_OUTPUT"
      - if: always()
        uses: actions/checkout@v4
        with:
          repository: ${{ steps.skill_pin.outputs.repository }}
          ref: ${{ steps.skill_pin.outputs.sha }}
          path: .skill
'''
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            (directory / "fixture.yaml").write_text(workflow, encoding="utf-8")
            (directory / "other.yml").write_text("name: other\n", encoding="utf-8")
            (directory / "ignored.txt").write_text(workflow, encoding="utf-8")

            # When the workflow directory is scanned.
            files = _workflow_files(directory)
            # Then both YAML extensions are included and the checkout is validated.
            self.assertEqual({path.name for path in files}, {"fixture.yaml", "other.yml"})
            self._assert_checkouts(directory, {("fixture.yaml", "sample")})

    # Scenario: An expected workflow job has no Skill checkout.
    # Purpose: Given an incomplete checkout set, when checked, then the missing checkout is rejected.
    def test_UnitT10_rejects_missing_expected_checkout(self):
        # Given a workflow that does not contain the expected checkout.
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            (directory / "fixture.yml").write_text("name: missing\n", encoding="utf-8")

            # When and then the expected checkout set is checked, the omission fails.
            with self.assertRaisesRegex(AssertionError, "checkout set"):
                self._assert_checkouts(directory, {("fixture.yml", "sample")})

    # Scenario: Modules are imported with a missing or invalid Skill pin.
    # Purpose: Given either pin error, when modules are freshly imported, then import succeeds.
    def test_UnitT11_imports_do_not_read_missing_or_invalid_pin(self):
        # Given a fresh Python process that redirects the pin to a temporary file.
        script = '''
import importlib
from pathlib import Path
import sys
from scripts import skill_pin
skill_pin.CONFIG_PATH = Path(sys.argv[1])
for name in ("scripts.mod_update_orchestrate.report",
             "scripts.localization_lint.skill_classification",
             "scripts.test_env.replay_samples"):
    importlib.import_module(name)
'''
        with tempfile.TemporaryDirectory() as temp:
            pin = Path(temp) / "pin.json"
            for payload in (None, "{"):
                with self.subTest(payload=payload):
                    if payload is not None:
                        pin.write_text(payload, encoding="utf-8")

                    # When each module is freshly imported in the subprocess.
                    result = subprocess.run([sys.executable, "-c", script, str(pin)], cwd=ROOT,
                                            capture_output=True, text=True)
                    # Then import succeeds without reading the missing or malformed pin.
                    self.assertEqual(result.returncode, 0, result.stderr)

    # Scenario: Public module attributes expose the configured Skill values.
    # Purpose: Given temporary valid pins, when attributes are read, then they match the shared loader.
    def test_UnitT12_lazy_attributes_match_the_current_temporary_pin(self):
        from scripts import skill_pin
        from scripts.localization_lint import skill_classification
        from scripts.mod_update_orchestrate import report
        from scripts.test_env import replay_samples

        # Given a temporary pin whose SHA is changed between reads.
        with tempfile.TemporaryDirectory() as temp:
            pin = Path(temp) / "pin.json"
            with patch.object(skill_pin, "CONFIG_PATH", pin):
                for sha in ("a" * 40, "b" * 40):
                    pin.write_text(json.dumps({"repository": REPOSITORY, "sha": sha}), encoding="utf-8")

                    # When the shared pin and public attributes are read.
                    expected = skill_pin.load_skill_pin()
                    # Then each attribute reflects the currently validated value.
                    self.assertEqual(report.SKILL_SHA, expected["sha"])
                    self.assertEqual(skill_classification.SKILL_SHA, expected["sha"])
                    self.assertEqual(replay_samples.SKILL_SHA, expected["sha"])
                    self.assertEqual(replay_samples.SKILL_REPOSITORY, expected["repository"])

    # Scenario: A command actually needs a Skill SHA or repository with a bad pin.
    # Purpose: Given a missing or malformed pin, when needed, then every consumer fails closed.
    def test_UnitT13_consumers_fail_closed_when_the_pin_is_needed(self):
        from scripts import skill_pin
        from scripts.localization_lint import skill_classification
        from scripts.mod_update_orchestrate import report
        from scripts.test_env import replay_samples

        # Given valid inputs and a temporary pin that is missing or malformed.
        oid = "c" * 40
        workset = {"translationBinding": {"rulesSha256": "r", "glossarySha256": "g"}, "units": []}
        document = {"schemaVersion": 1, "skillOid": "a" * 40, "prBaseOid": oid, "baseOid": oid,
                    "headOid": oid, "classifications": []}
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            pin = root / "pin.json"
            classification = root / "classification.json"
            classification.write_text(json.dumps(document), encoding="utf-8")
            consumers = {
                "report": lambda: report.pr_body(1, True, workset, {}, [], [], 2, 3),
                "classification": lambda: skill_classification.read_skill_classifications(
                    classification, pr_base_oid=oid, base_oid=oid, head_oid=oid),
                "replay SHA": lambda: replay_samples.resolve_skill(),
                "replay repository": lambda: replay_samples.resolve_skill(skill_ref="a" * 40),
            }
            with patch.object(skill_pin, "CONFIG_PATH", pin), \
                    patch.object(replay_samples, "_cache_root", return_value=root / "cache"), \
                    patch.object(replay_samples, "_git") as git:
                for payload, error in ((None, FileNotFoundError), ("{", json.JSONDecodeError)):
                    if payload is not None:
                        pin.write_text(payload, encoding="utf-8")
                    # When pin-independent operations run, they remain usable.
                    self.assertEqual(report.plain("  test  "), "test")
                    self.assertIsNone(skill_classification.mod_relative_path_for_lint_path("not-a-mod"))
                    replay_samples.parse_args([])
                    # Then actual use of the pin raises the corresponding error.
                    for name, consume in consumers.items():
                        with self.subTest(payload=payload, consumer=name), self.assertRaises(error):
                            consume()
                git.assert_not_called()

    # Scenario: Tests or callers patch a module's Skill SHA.
    # Purpose: Given a patched SHA, when consumers run, then they use the patched value.
    def test_UnitT14_patched_sha_is_used_by_all_consumers(self):
        from scripts import skill_pin
        from scripts.localization_lint import skill_classification
        from scripts.mod_update_orchestrate import report
        from scripts.test_env import replay_samples

        # Given a temporary pin and a different patched SHA.
        sha = "b" * 40
        oid = "c" * 40
        mod = "Warhammer 40,000 DARKTIDE/mods/Example"
        record = {"path": mod + "/Example_localization.lua", "modRelativePath": mod, "key": "key",
                  "changeType": "localized_source", "action": "NONE", "status": "ready", "blockersCount": 0,
                  "coverageAssurance": "document-proof-v2", "prBaseOid": oid, "baseOid": oid, "headOid": oid}
        document = {"schemaVersion": 1, "skillOid": sha, "prBaseOid": oid, "baseOid": oid, "headOid": oid,
                    "classifications": [record]}
        workset = {"translationBinding": {"rulesSha256": "r", "glossarySha256": "g"}, "units": []}
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            pin = root / "pin.json"
            pin.write_text(json.dumps({"repository": REPOSITORY, "sha": "a" * 40}), encoding="utf-8")
            classification = root / "classification.json"
            classification.write_text(json.dumps(document), encoding="utf-8")
            cache = root / "cache"
            (cache / sha).mkdir(parents=True)
            with patch.object(skill_pin, "CONFIG_PATH", pin), \
                    patch.object(report, "SKILL_SHA", sha), \
                    patch.object(skill_classification, "SKILL_SHA", sha), \
                    patch.object(replay_samples, "SKILL_SHA", sha), \
                    patch.object(replay_samples, "_cache_root", return_value=cache), \
                    patch.object(replay_samples, "_git", side_effect=[sha, ""]):
                # When each real consumer uses the Skill SHA.
                body = report.pr_body(1, True, workset, {}, [], [], 2, 3)
                actual = skill_classification.read_skill_classifications(
                    classification, pr_base_oid=oid, base_oid=oid, head_oid=oid)
                _, identity = replay_samples.resolve_skill()

                # Then each consumer uses the patched value instead of the configured SHA.
                self.assertIn(f"- Skill SHA：{sha}", body)
                self.assertEqual(actual["skillOid"], sha)
                self.assertEqual(identity["ref"], sha)

    # Scenario: Replay needs to clone the configured Skill repository.
    # Purpose: Given a valid pin, when cloning, then its repository becomes the expected Git URL.
    def test_UnitT15_clone_uses_the_repository_from_the_pin(self):
        from scripts import skill_pin
        from scripts.test_env import replay_samples

        # Given a temporary valid pin and an empty cache.
        sha = "b" * 40
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            pin = root / "pin.json"
            pin.write_text(json.dumps({"repository": REPOSITORY, "sha": sha}), encoding="utf-8")

            def fake_git(*args, **kwargs):
                if args[0] == "clone":
                    Path(args[-1]).mkdir()
                return sha if args[:2] == ("rev-parse", "HEAD") else ""

            with patch.object(skill_pin, "CONFIG_PATH", pin), \
                    patch.object(replay_samples, "_cache_root", return_value=root / "cache"), \
                    patch.object(replay_samples, "_git", side_effect=fake_git) as git:
                # When an uncached Skill revision is resolved.
                _, identity = replay_samples.resolve_skill()

                # Then clone receives the configured repository URL and the revision is verified.
                self.assertEqual(git.call_args_list[0].args[:4],
                                 ("clone", "--filter=blob:none", "--no-checkout", f"https://github.com/{REPOSITORY}.git"))
                self.assertEqual(identity["head_sha"], sha)

    # Scenario: YAML quotes the first field name on a conditional Skill checkout.
    # Purpose: Given different conditions, when checked, then quoted fields cannot hide the mismatch.
    def test_UnitT16_quoted_if_fields_do_not_hide_condition_mismatches(self):
        # Given a checkout with a quoted if key and a different producer condition.
        workflow = '''\njobs:
  sample:
    steps:
      - uses: actions/checkout@v4
      - name: Read Skill pin
        id: skill_pin
        'if': always()
        run: python3 scripts/skill_pin.py >> "$GITHUB_OUTPUT"
      - "if": never()
        uses: actions/checkout@v4
        with:
          repository: ${{ steps.skill_pin.outputs.repository }}
          ref: ${{ steps.skill_pin.outputs.sha }}
          path: .skill
'''
        # When checked, then the mismatched conditions are rejected.
        with self.assertRaisesRegex(AssertionError, "conditions must match"):
            self._assert_workflow("fixture.yaml", workflow)

    # Scenario: The pin producer appears after the Skill checkout.
    # Purpose: Given a late producer, when checked, then the invalid ordering is rejected.
    def test_UnitT17_producer_must_precede_checkout(self):
        # Given a workflow with the producer after the checkout.
        workflow = '''\njobs:
  sample:
    steps:
      - uses: actions/checkout@v4
      - uses: actions/checkout@v4
        with:
          repository: ${{ steps.skill_pin.outputs.repository }}
          ref: ${{ steps.skill_pin.outputs.sha }}
          path: .skill
      - name: Read Skill pin
        id: skill_pin
        run: python3 scripts/skill_pin.py >> "$GITHUB_OUTPUT"
'''
        # When checked, then the producer's position is rejected.
        with self.assertRaisesRegex(AssertionError, "must precede"):
            self._assert_workflow("fixture.yml", workflow)


if __name__ == "__main__":
    unittest.main()
