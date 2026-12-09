import contextlib
import hashlib
import io
import json
import os
from pathlib import Path
import re
import stat
import tempfile
import unittest
from unittest.mock import Mock, patch

from scripts import game_source_pin
from scripts.game_source_pin import (
    ENVIRONMENT, PIN_RELATIVE_PATH, REPOSITORY, REPOSITORY_URL, GameSourceError, load_game_source_pin,
    resolve_game_source_root, verify_game_source_root,
)
from scripts.mod_update_orchestrate import localization
from scripts.mod_update_orchestrate.localization import Localization

WORKFLOW = Path(__file__).resolve().parents[3] / ".github/workflows/mod-update-orchestrate.yml"
COMMIT = "293af811c4b37f6dee21188801624e37d3a2cb68"
FILES = {
    "scripts/foundation/utilities/color.lua": b"Color = {}\n",
    "scripts/managers/input/input_utils.lua": b"local InputUtils = {}\nreturn InputUtils\n",
}


class GameSourceFixture(unittest.TestCase):
    def setUp(self):
        self.temp = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.skill = self.temp / "skill"
        self.root = self.temp / "game source"
        for name, data in FILES.items():
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        self.pin = {
            "schemaVersion": 1, "repository": REPOSITORY_URL, "commit": COMMIT, "gameVersion": "1.14.0",
            "files": {name: hashlib.sha256(data).hexdigest() for name, data in FILES.items()},
        }
        self.write_pin(self.pin)

    def write_pin(self, pin, raw=None):
        path = self.skill / PIN_RELATIVE_PATH
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(raw if raw is not None else json.dumps(pin), encoding="utf-8")

    def resolve(self, root=None):
        return resolve_game_source_root(self.skill, {ENVIRONMENT: str(root or self.root)})

    def assert_withheld(self, pattern, root=None):
        resolved, reason = self.resolve(root)
        self.assertIsNone(resolved)
        self.assertRegex(reason or "", pattern)

    def link_or_mark(self, path, target, *, directory):
        """Create a real link, or mark it as one when Windows lacks the privilege."""
        try:
            os.symlink(target, path, target_is_directory=directory)
            return
        except OSError:
            pass
        if directory and os.name == "nt":
            import _winapi
            # Junctions are reparse points that need no symlink privilege.
            _winapi.CreateJunction(str(target), str(path))
            return
        if directory:
            path.mkdir()
        else:
            path.write_bytes(Path(target).read_bytes())
        original = Path.lstat

        def lstat(candidate, *args, **kwargs):
            result = original(candidate, *args, **kwargs)
            if Path(candidate) == path:
                return os.stat_result((stat.S_IFLNK | 0o777, *result[1:]))
            return result

        self.enterContext(patch.object(Path, "lstat", lstat))


class GameSourceVerificationTests(GameSourceFixture):
    # Scenario: Every pinned file exists as a regular file with the pinned SHA-256.
    # Purpose: The verified absolute root is returned for -GameSourceRoot.
    def test_UnitT01_matching_root_is_returned(self):
        self.assertEqual(self.resolve(), (os.path.normpath(str(self.root)), None))

    # Scenario: The environment variable is unset or blank.
    # Purpose: Keep the previous invocation without logging a failure.
    def test_UnitT02_unset_root_is_silent(self):
        for environ in ({}, {ENVIRONMENT: ""}, {ENVIRONMENT: "  "}):
            with self.subTest(environ=environ):
                self.assertEqual(resolve_game_source_root(self.skill, environ), (None, None))

    # Scenario: One pinned file is absent from the sparse checkout.
    # Purpose: Fail closed so the Skill keeps the execution proof blocked.
    def test_UnitT03_missing_file_is_withheld(self):
        (self.root / "scripts/managers/input/input_utils.lua").unlink()
        self.assert_withheld(r"missing: scripts/managers/input/input_utils\.lua")

    # Scenario: A pinned file differs by one byte, or the root is missing entirely.
    # Purpose: Hash mismatch and absent roots never reach the Skill.
    def test_UnitT04_hash_mismatch_or_absent_root_is_withheld(self):
        (self.root / "scripts/foundation/utilities/color.lua").write_bytes(b"Color = {} \n")
        self.assert_withheld(r"SHA-256 mismatch: scripts/foundation/utilities/color\.lua")
        self.assert_withheld(r"not a directory", self.temp / "absent")

    # Scenario: A pinned file, an intermediate directory or the root is a link.
    # Purpose: Reparse points stay blocked even when the linked bytes match the pin.
    def test_UnitT05_links_and_reparse_points_are_withheld(self):
        real = self.temp / "real"
        real.mkdir()
        target_file = real / "color.lua"
        target_file.write_bytes(FILES["scripts/foundation/utilities/color.lua"])
        color = self.root / "scripts/foundation/utilities/color.lua"
        color.unlink()
        self.link_or_mark(color, target_file, directory=False)
        self.assert_withheld(r"link or reparse point: scripts/foundation/utilities/color\.lua")

    def test_UnitT06_linked_directory_component_is_withheld(self):
        moved = self.temp / "moved-input"
        (self.root / "scripts/managers/input").rename(moved)
        self.link_or_mark(self.root / "scripts/managers/input", moved, directory=True)
        self.assert_withheld(r"link or reparse point: scripts/managers/input/input_utils\.lua")

    def test_UnitT07_linked_root_is_withheld(self):
        linked = self.temp / "linked-root"
        self.link_or_mark(linked, self.root, directory=True)
        self.assert_withheld(r"root is a link or reparse point", linked)

    # Scenario: Reparse detection uses the Windows reparse attribute, not only symlink mode.
    # Purpose: Junction-like entries without S_IFLNK are still rejected.
    def test_UnitT08_reparse_attribute_is_withheld(self):
        color = self.root / "scripts/foundation/utilities/color.lua"
        original = Path.lstat

        def lstat(candidate, *args, **kwargs):
            result = original(candidate, *args, **kwargs)
            if Path(candidate) == color:
                return Mock(st_mode=result.st_mode, st_file_attributes=game_source_pin._REPARSE_POINT)
            return result

        with patch.object(Path, "lstat", lstat):
            self.assert_withheld(r"link or reparse point: scripts/foundation/utilities/color\.lua")

    # Scenario: The root is relative.
    # Purpose: Only an absolute, explicit directory can be passed.
    def test_UnitT09_relative_root_is_withheld(self):
        self.assert_withheld(r"absolute path", Path("relative"))

    # Scenario: The Skill pin names another repository, a branch, bad paths/digests or duplicate keys.
    # Purpose: Only the approved source pinned to an exact commit can be checked out or verified.
    def test_UnitT10_invalid_pins_are_rejected(self):
        cases = [
            ({**self.pin, "repository": "https://github.com/someone/Darktide-Source-Code"}, "approved source"),
            ({**self.pin, "commit": "main"}, "commit"),
            ({**self.pin, "commit": COMMIT.upper()}, "commit"),
            ({**self.pin, "files": {}}, "list files"),
            ({**self.pin, "files": {"../color.lua": "0" * 64}}, "path is invalid"),
            ({**self.pin, "files": {"/scripts/color.lua": "0" * 64}}, "path is invalid"),
            ({**self.pin, "files": {"scripts/color.lua": "0" * 63}}, "SHA-256 is invalid"),
        ]
        for pin, pattern in cases:
            with self.subTest(pattern=pattern):
                self.write_pin(pin)
                with self.assertRaisesRegex(GameSourceError, pattern):
                    load_game_source_pin(self.skill)
                self.assert_withheld(pattern)
        self.write_pin(None, raw='{"repository": "a", "repository": "b"}')
        self.assert_withheld("duplicate")
        (self.skill / PIN_RELATIVE_PATH).unlink()
        self.assert_withheld("unreadable")

    # Scenario: Pins verify only the declared files.
    # Purpose: A matching root verifies directly against the pin object.
    def test_UnitT11_verify_uses_pinned_digests(self):
        pin = load_game_source_pin(self.skill)
        self.assertEqual(verify_game_source_root(self.root, pin), os.path.normpath(str(self.root)))
        pin["files"]["scripts/foundation/utilities/color.lua"] = "0" * 64
        with self.assertRaisesRegex(GameSourceError, "mismatch"):
            verify_game_source_root(self.root, pin)

    # Scenario: The workflow reads the pin for the sparse checkout.
    # Purpose: Outputs name the approved repository, exact commit and anchored file list only.
    def test_UnitT12_cli_emits_checkout_outputs(self):
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            self.assertEqual(game_source_pin.main(["--skill-root", str(self.skill)]), 0)
        self.assertEqual(output.getvalue().splitlines(), [
            f"repository={REPOSITORY}", f"commit={COMMIT}", "paths<<GAME_SOURCE_PATHS",
            "/scripts/foundation/utilities/color.lua", "/scripts/managers/input/input_utils.lua",
            "GAME_SOURCE_PATHS",
        ])
        self.write_pin({**self.pin, "commit": "main"})
        errors = io.StringIO()
        with contextlib.redirect_stdout(io.StringIO()) as out, contextlib.redirect_stderr(errors):
            self.assertEqual(game_source_pin.main(["--skill-root", str(self.skill)]), 1)
        self.assertEqual(out.getvalue(), "")
        self.assertIn("::error::", errors.getvalue())


class SkillGameSourceArgumentTests(GameSourceFixture):
    def setUp(self):
        super().setUp()
        self.loc = Localization(self.temp, self.temp / "run", self.temp, self.skill, "mods/Example",
                                "base", "nexus-123", self.temp / "cache")
        scripts = self.skill / "skills/auto-update-darktide-mod/scripts"
        scripts.mkdir(parents=True)
        self.script = "New-LocalizationWorkset"
        (scripts / f"{self.script}.ps1").write_text("param($LuaJitPath, $GameSourceRoot)\n", encoding="utf-8")
        self.enterContext(patch("scripts.test_env.resolve_luajit_with_receipt", return_value=("luajit", None)))
        self.enterContext(patch("scripts.test_env.validate_skill_luajit_pin"))
        self.run = self.enterContext(patch.object(localization, "_run_skill", return_value=(0, b'{"result":"ready"}')))
        self.log = self.enterContext(patch.object(localization, "_log"))

    def command(self, value):
        environ = {ENVIRONMENT: value} if value is not None else {}
        with patch.dict(os.environ, environ):
            if value is None:
                os.environ.pop(ENVIRONMENT, None)
            self.loc.powershell(self.script, "-OutputPath", "out.json")
        return self.run.call_args.args[0]

    # Scenario: The orchestrator exports a verified sparse checkout root.
    # Purpose: New, Apply and Receipt all receive the same -GameSourceRoot.
    def test_UnitT20_verified_root_is_passed_to_skill(self):
        command = self.command(str(self.root))
        self.assertEqual(command[command.index("-GameSourceRoot") + 1], os.path.normpath(str(self.root)))
        self.assertEqual(command[-2:], ["-OutputPath", "out.json"])
        self.log.assert_not_called()

    # Scenario: No game-source root is configured.
    # Purpose: The invocation is unchanged from the previous orchestrator.
    def test_UnitT21_unset_root_preserves_invocation(self):
        command = self.command(None)
        self.assertNotIn("-GameSourceRoot", command)
        self.log.assert_not_called()

    # Scenario: The configured root fails verification.
    # Purpose: Withhold the root and log why, so execution proofs stay blocked.
    def test_UnitT22_invalid_root_is_withheld_with_reason(self):
        (self.root / "scripts/foundation/utilities/color.lua").write_bytes(b"tampered\n")
        command = self.command(str(self.root))
        self.assertNotIn("-GameSourceRoot", command)
        self.log.assert_called_once()
        self.assertIn("SHA-256 mismatch: scripts/foundation/utilities/color.lua", self.log.call_args.args[0])


class ProofModeTests(GameSourceFixture):
    """Off proof first; one whole pinned proof only after a safe technical block (GAME_SOURCE.md)."""

    READY = {"status": "ready", "blockingContract": "localization-blockers-v1", "outcome": "ready",
             "blockers": [], "humanDecisions": []}
    TECHNICAL = {"status": "blocked", "blockingContract": "localization-blockers-v1", "outcome": "technical-block",
                 "reason": "old: execution_static_mismatch: return/mod_description",
                 "blockers": [{"code": "execution_static_mismatch", "detailCode": None, "scope": "document",
                               "side": "old", "key": "return/mod_description", "stage": "execution-proof",
                               "humanDecision": None}],
                 "humanDecisions": []}
    TREE = {"scripts/mods/Example/Example_localization.lua": b"return {}"}

    def setUp(self):
        super().setUp()
        self.loc = Localization(self.temp, self.temp / "run", self.temp, self.skill, "mods/Example",
                                "base", "nexus-123", self.temp / "cache")
        scripts = self.skill / "skills/auto-update-darktide-mod/scripts"
        scripts.mkdir(parents=True)
        for name in ("New-LocalizationWorkset", "Apply-LocalizationWorkset"):
            (scripts / f"{name}.ps1").write_text("param($LuaJitPath, $GameSourceRoot)\n", encoding="utf-8")
        self.enterContext(patch("scripts.test_env.resolve_luajit_with_receipt", return_value=("luajit", None)))
        self.enterContext(patch("scripts.test_env.validate_skill_luajit_pin"))
        self.log = self.enterContext(patch.object(localization, "_log"))
        self.enterContext(patch.dict(os.environ, {ENVIRONMENT: str(self.root)}))
        self.outcomes = {"off": self.TECHNICAL, "pinned": self.READY}
        self.game_files = [{"path": "scripts/foundation/utilities/color.lua", "sha256": "0" * 64}]
        self.fail_pinned = False
        self.calls = []
        self.run = self.enterContext(patch.object(localization, "_run_skill", side_effect=self.fake_skill))

    def fake_skill(self, command, *_):
        mode = "pinned" if "-GameSourceRoot" in command else "off"
        script = Path(command[command.index("-File") + 1]).stem
        self.calls.append((script, mode))
        if script != "New-LocalizationWorkset":
            return 0, b'{"result":"passed"}'
        if mode == "pinned" and self.fail_pinned:
            return 1, b""
        files = self.game_files if mode == "pinned" else []
        output = Path(command[command.index("-OutputPath") + 1])
        output.write_text(json.dumps({
            "mode": mode, "units": [], "translationBinding": {"rulesSha256": "r", "glossarySha256": "g"},
            "old": {"executionProof": {"gameSource": {"commit": COMMIT, "files": files}}},
            "new": {"executionProof": {"gameSource": {"commit": COMMIT, "files": files}}},
        }), encoding="utf-8")
        return 0, json.dumps(self.outcomes[mode]).encode("utf-8")

    def saved_mode(self):
        return json.loads(self.loc.workset.read_text(encoding="utf-8"))["mode"]

    def record(self):
        return json.loads(self.loc.proof_mode_path.read_text(encoding="utf-8"))

    def blocked(self):
        with self.assertRaises(localization.LocalizationBlocked) as caught:
            self.loc.generate(self.TREE)
        return caught.exception.block

    def apply(self):
        return self.loc.powershell("Apply-LocalizationWorkset", "-WorksetPath", self.loc.workset)

    # Scenario: Loadout type - the off proof is ready although a verified root is configured.
    # Purpose: One off run, record off/off-ready, and Apply replays off (no -GameSourceRoot).
    def test_UnitT40_loadout_type_off_ready(self):
        self.outcomes["off"] = self.READY
        self.assertEqual(self.loc.generate(self.TREE)["mode"], "off")
        self.assertEqual(self.calls, [("New-LocalizationWorkset", "off")])
        self.assertEqual(self.record(), {"gameSourceMode": "off", "reason": "off-ready", "firstOutcome": "ready",
                                         "firstBlockers": []})
        self.apply()
        self.assertEqual(self.calls[-1], ("Apply-LocalizationWorkset", "off"))

    # Scenario: Numeric type - off is a technical block, pinned is ready.
    # Purpose: The whole pinned workset is used, the record keeps the first outcome, and Apply replays pinned.
    def test_UnitT41_numeric_type_off_blocked_pinned_ready(self):
        self.assertEqual(self.loc.generate(self.TREE)["mode"], "pinned")
        self.assertEqual(self.calls, [("New-LocalizationWorkset", "off"), ("New-LocalizationWorkset", "pinned")])
        self.assertEqual(self.record(), {"gameSourceMode": "pinned", "reason": "off-technical-block-pinned-ready",
                                         "firstOutcome": "technical-block",
                                         "firstBlockers": ["execution_static_mismatch"]})
        self.assertFalse(self.loc.workset.with_name(self.loc.workset.name + ".off").exists())
        self.apply()
        self.assertEqual(self.calls[-1], ("Apply-LocalizationWorkset", "pinned"))

    # Scenario: The off result needs a human decision.
    # Purpose: No pinned run; the first result is reported.
    def test_UnitT42_human_decision_is_not_retried(self):
        self.outcomes["off"] = {**self.TECHNICAL, "outcome": "needs-human-decision",
                                "humanDecisions": ["abandon the OLD zh-TW?"]}
        self.assertEqual(self.blocked().kind, "human")
        self.assertEqual(self.calls, [("New-LocalizationWorkset", "off")])
        self.assertEqual(self.record()["reason"], "off-human-decision")

    # Scenario: The technical block reports an OLD zh-TW overwrite or loss (code or detailCode).
    # Purpose: No pinned run; the first result is reported.
    def test_UnitT43_old_zh_tw_block_is_not_retried(self):
        for field, value in (("code", "generated_positional_zh_tw_output_removed"),
                             ("detailCode", "localization_key_no_longer_unit")):
            with self.subTest(field=field):
                self.calls.clear()
                blocker = {**self.TECHNICAL["blockers"][0], field: value}
                self.outcomes["off"] = {**self.TECHNICAL, "blockers": [blocker, *self.TECHNICAL["blockers"]]}
                self.loc = Localization(self.temp, self.temp / f"run-{field}", self.temp, self.skill, "mods/Example",
                                        "base", "nexus-123", self.temp / "cache")
                self.assertEqual(self.blocked().kind, "technical")
                self.assertEqual(self.calls, [("New-LocalizationWorkset", "off")])
                self.assertEqual(self.record()["reason"], "off-old-zh-tw-at-risk")

    # Scenario: The configured root fails pin verification (hash mismatch), or no root is configured.
    # Purpose: No pinned run; the first result is reported.
    def test_UnitT44_unverified_pin_is_not_retried(self):
        (self.root / "scripts/foundation/utilities/color.lua").write_bytes(b"tampered\n")
        self.blocked()
        self.assertEqual(self.calls, [("New-LocalizationWorkset", "off")])
        self.assertEqual(self.record()["reason"], "game-source-unverified")
        os.environ.pop(ENVIRONMENT)
        self.calls.clear()
        self.loc = Localization(self.temp, self.temp / "run2", self.temp, self.skill, "mods/Example",
                                "base", "nexus-123", self.temp / "cache")
        self.blocked()
        self.assertEqual(self.calls, [("New-LocalizationWorkset", "off")])
        self.assertEqual(self.record()["reason"], "game-source-unset")

    # Scenario: The pinned proof is also blocked, fails, or is ready without game-source evidence.
    # Purpose: The first result and its workset are reported unchanged; nothing is mixed in.
    def test_UnitT45_unusable_pinned_proof_reports_first_result(self):
        cases = {"blocked": lambda: self.outcomes.update(pinned={**self.TECHNICAL, "reason": "pinned reason"}),
                 "failed": lambda: setattr(self, "fail_pinned", True),
                 "no-evidence": lambda: setattr(self, "game_files", [])}
        for name, arrange in cases.items():
            with self.subTest(name):
                self.outcomes, self.fail_pinned = {"off": self.TECHNICAL, "pinned": self.READY}, False
                self.game_files = [{"path": "scripts/foundation/utilities/color.lua", "sha256": "0" * 64}]
                arrange()
                self.loc = Localization(self.temp, self.temp / f"run-{name}", self.temp, self.skill, "mods/Example",
                                        "base", "nexus-123", self.temp / "cache")
                block = self.blocked()
                self.assertEqual(block.raw_reason, self.TECHNICAL["reason"])
                self.assertEqual(self.saved_mode(), "off")
                self.assertEqual(self.record()["gameSourceMode"], "off")
                self.assertEqual(self.record()["reason"], "pinned-not-ready")
                self.assertFalse(self.loc.workset.with_name(self.loc.workset.name + ".off").exists())

    # Scenario: Between generate and Apply the record, or the workset's game-source evidence, is changed.
    # Purpose: Replay is blocked; the mode comes from the record, never from the workset.
    def test_UnitT46_tampered_mode_blocks_replay(self):
        def tamper_record():
            self.loc.proof_mode_path.write_text(json.dumps({**self.record(), "gameSourceMode": "off"}), encoding="utf-8")

        def tamper_workset():
            document = json.loads(self.loc.workset.read_text(encoding="utf-8"))
            document["new"]["executionProof"]["gameSource"]["files"] = []
            self.loc.workset.write_text(json.dumps(document), encoding="utf-8")

        for name, tamper in (("record", tamper_record), ("workset", tamper_workset)):
            with self.subTest(name):
                self.loc = Localization(self.temp, self.temp / f"run-{name}", self.temp, self.skill, "mods/Example",
                                        "base", "nexus-123", self.temp / "cache")
                self.loc.generate(self.TREE)
                tamper()
                with self.assertRaisesRegex(localization.LocalizationError, "BLOCKED"):
                    self.apply()
                self.assertNotIn(("Apply-LocalizationWorkset", "off"), self.calls)
                self.assertNotIn(("Apply-LocalizationWorkset", "pinned"), self.calls)

    # Scenario: The pinned record is replayed after the game-source root stops verifying.
    # Purpose: Replay is blocked instead of silently running off.
    def test_UnitT47_pinned_replay_requires_verified_root(self):
        self.loc.generate(self.TREE)
        (self.root / "scripts/foundation/utilities/color.lua").write_bytes(b"tampered\n")
        with self.assertRaisesRegex(localization.LocalizationError, "BLOCKED"):
            self.apply()

    # Scenario: The off run fails with an unrelated status (not a block).
    # Purpose: The generic error contract is kept and no pinned run is made.
    def test_UnitT48_failed_off_status_is_not_retried(self):
        self.outcomes["off"] = {"status": "failed"}
        with self.assertRaises(localization.LocalizationError):
            self.loc.generate(self.TREE)
        self.assertEqual(self.calls, [("New-LocalizationWorkset", "off")])


class WorkflowGameSourceTests(unittest.TestCase):
    def setUp(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        self.process = workflow.split("\n  process:\n", 1)[1]
        self.steps = re.split(r"(?m)(?=^      - [^:\r\n]+:)", self.process)

    def step(self, predicate):
        matches = [step for step in self.steps if predicate(step)]
        self.assertEqual(len(matches), 1)
        return matches[0]

    # Scenario: The process job prepares the pinned game source before running the Skill.
    # Purpose: Read-only sparse checkout of exactly the pinned files at the pinned commit.
    def test_UnitT30_process_job_sparse_checks_out_pinned_files(self):
        reader = self.step(lambda s: "id: game_source_pin\n" in s)
        checkout = self.step(lambda s: "repository: Aussiemon/Darktide-Source-Code\n" in s)
        skill = self.step(lambda s: "path: .skill\n" in s)
        self.assertLess(self.steps.index(skill), self.steps.index(reader))
        self.assertLess(self.steps.index(reader), self.steps.index(checkout))
        self.assertIn("if: matrix.action == 'update'\n", reader)
        self.assertIn('python3 scripts/game_source_pin.py --skill-root "$SKILL_ROOT" >> "$GITHUB_OUTPUT"', reader)
        self.assertIn("SKILL_ROOT: ${{ github.workspace }}/.skill\n", reader)
        for line in ("if: matrix.action == 'update'", "ref: ${{ steps.game_source_pin.outputs.commit }}",
                     "path: .game-source", "persist-credentials: false",
                     "sparse-checkout: ${{ steps.game_source_pin.outputs.paths }}",
                     "sparse-checkout-cone-mode: false"):
            self.assertIn(line + "\n", checkout)
        self.assertIn("uses: actions/checkout@v4", checkout)
        self.assertNotIn("token:", checkout)
        process = self.step(lambda s: "id: process\n" in s)
        self.assertIn("DARKTIDE_GAME_SOURCE_ROOT: ${{ github.workspace }}/.game-source\n", process)
        self.assertLess(self.steps.index(checkout), self.steps.index(process))
        self.assertEqual(self.process.count("Aussiemon/Darktide-Source-Code"), 1)


if __name__ == "__main__":
    unittest.main()
