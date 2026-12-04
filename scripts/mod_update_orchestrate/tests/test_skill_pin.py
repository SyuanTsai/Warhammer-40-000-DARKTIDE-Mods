import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[3]
PIN_PATH = ROOT / "config/skill-pin.json"
REPOSITORY = "SyuanTsai/Skill-Darktide-Translate"

# SYP-419 intentionally smoke-tests this specific historical runner snapshot.
HISTORICAL_SMOKE = "claude-runner-smoke.yml"
HISTORICAL_SMOKE_SHA = "566acf556751903ebd0a536dd77f1b67bef6deaa"
EXPECTED_CHECKOUTS = {
    (HISTORICAL_SMOKE, "smoke"),
    ("mod-private-fix.yml", "detect"),
    ("mod-update-localization-lint.yml", "lint"),
    ("mod-update-orchestrate.yml", "discover"),
    ("mod-update-orchestrate.yml", "process"),
    ("mod-update-tests.yml", "test"),
}


def _step_field(step, field):
    key = re.escape(field)
    match = re.search(rf'''(?m)^[ \t]*(?:-[ \t]+)?(?:{key}|"{key}"|'{key}'):[ \t]*(.+?)[ \t]*$''', step)
    return match.group(1).strip("\"'") if match else None


def _workflow_files(directory):
    return sorted(path for path in directory.iterdir() if path.is_file() and path.suffix in (".yml", ".yaml"))


class SkillPinTests(unittest.TestCase):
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
