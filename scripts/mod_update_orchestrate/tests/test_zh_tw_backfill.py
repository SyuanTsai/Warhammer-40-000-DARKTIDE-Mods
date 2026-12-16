"""SYP-942: main's private zh-tw enemy-loop line is backfilled into the staged 1203 localization only."""

import hashlib
import json
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from scripts.mod_update_orchestrate.localization import (
    ZH_TW_BACKFILL_EVIDENCE, ZH_TW_BACKFILL_UPSTREAM, Localization, LocalizationBlocked, LocalizationError,
)
from scripts.mod_update_orchestrate.tree import MODS
from scripts.mod_update_orchestrate.zh_tw_backfill import (
    BACKFILL_BLOCK_CODE, BACKFILL_NOTE, LINE_NOT_UNIQUE, LOOP_SHAPE_DIFFERS, MAIN_LINE_MISSING,
    REGISTRY_LOADER_MISSING, UPSTREAM_HAS_ZH_TW, BackfillBlocked, backfill_private_line, occurrences,
    verify_backfilled,
)

MOD = (MODS / "AnotherScoreboard").as_posix()
LOC = "scripts/mods/AnotherScoreboard/AnotherScoreboard_localization.lua"
REG = "scripts/mods/AnotherScoreboard/AnotherScoreboard_enemies.lua"
MODULE = b"AnotherScoreboard/scripts/mods/AnotherScoreboard/AnotherScoreboard_enemies"
BLOB = "b" * 40
PRIVATE = b'\t\t\t["zh-tw"] = enemy.name["zh-tw"],\n'
ZH_CN = b'\t\t\t["zh-cn"] = enemy.name["zh-cn"],\n'
TABLE_ZH_TW = '\t\t["zh-tw"] = "甲",\n'.encode("utf-8")
MAIN = (
    b'local mod = get_mod("AnotherScoreboard")\n'
    b'local enemies = mod:io_dofile("' + MODULE + b'")\n'
    b'\n'
    b'local localization = {\n'
    b'\ta = {\n'
    b'\t\ten = "A",\n' + TABLE_ZH_TW +
    b'\t},\n'
    b'}\n'
    b'\n'
    b'for _, category in ipairs({ "specials", "elites" }) do\n'
    b'\tfor _, enemy in ipairs(enemies[category]) do\n'
    b'\t\tlocalization[enemy.label] = {\n'
    b'\t\t\ten = enemy.name.en,\n' + ZH_CN + PRIVATE +
    b'\t\t}\n'
    b'\tend\n'
    b'end\n'
    b'\n'
    b'return localization\n'
)
UPSTREAM = MAIN.replace(TABLE_ZH_TW, b"").replace(PRIVATE, b"")
BACKFILLED = UPSTREAM.replace(ZH_CN, ZH_CN + PRIVATE)


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def backfill(upstream=UPSTREAM, main=MAIN, blob=BLOB):
    return backfill_private_line(upstream, main, blob, LOC, MODULE)


class BackfillTests(unittest.TestCase):
    def blocked(self, detail, **kwargs):
        with self.assertRaises(BackfillBlocked) as caught:
            backfill(**kwargs)
        self.assertEqual(caught.exception.detail, detail)

    # Scenario: Real-shaped main/upstream pair: upstream's loop is main's loop without the private line.
    # Purpose: The line is inserted once, after the zh-cn anchor, and both digests are recorded.
    def test_backfills_main_line_once_at_the_anchor(self):
        result, record = backfill()
        self.assertEqual(result, BACKFILLED)
        self.assertEqual(occurrences(result, PRIVATE.rstrip(b"\n")), 1)
        self.assertEqual(record.line, PRIVATE.rstrip(b"\n"))
        self.assertEqual((record.path, record.main_blob), (LOC, BLOB))
        self.assertEqual(result.splitlines()[record.line_number - 1], PRIVATE.rstrip(b"\n"))
        self.assertEqual((record.upstream_sha256, record.backfilled_sha256), (sha256(UPSTREAM), sha256(result)))
        # Removing the line restores upstream byte for byte: nothing else moved.
        self.assertEqual(result.replace(PRIVATE, b""), UPSTREAM)

    # Scenario: main's private line has a different spelling than the real one.
    # Purpose: The backfilled bytes are main's own, never a constant in code.
    def test_line_comes_from_main_bytes(self):
        variant = b'\t\t\t["zh-tw"] = enemy.name.zh_tw  ,\n'
        result, record = backfill(main=MAIN.replace(PRIVATE, variant))
        self.assertEqual(result, UPSTREAM.replace(ZH_CN, ZH_CN + variant))
        self.assertEqual(record.line, variant.rstrip(b"\n"))

    # Scenario: upstream uses CRLF and has trailing whitespace inside the loop.
    # Purpose: Only trailing whitespace is ignored; the inserted line follows the upstream terminator.
    def test_crlf_and_trailing_whitespace(self):
        crlf = UPSTREAM.replace(b"\n", b"\r\n").replace(b"\tend\r\n", b"\tend  \r\n")
        result, _ = backfill(upstream=crlf)
        self.assertEqual(result, crlf.replace(ZH_CN.replace(b"\n", b"\r\n"),
                                              ZH_CN.replace(b"\n", b"\r\n") + PRIVATE.replace(b"\n", b"\r\n")))
        self.assertNotIn(b"\n\t\t\t[\"zh-tw\"] = enemy.name[\"zh-tw\"],\n", result)

    # Scenario: upstream's loop gains, loses or reorders a line, changes indentation, or the loop is gone.
    # Purpose: Condition 3: any shape difference besides the private line blocks; nothing is aligned.
    def test_loop_shape_difference_blocks(self):
        cases = {
            "extra field": UPSTREAM.replace(ZH_CN, ZH_CN + b'\t\t\t["ja"] = enemy.name.ja,\n'),
            "changed field": UPSTREAM.replace(b"enemy.name.en", b"enemy.display.en"),
            "lost field": UPSTREAM.replace(ZH_CN, b""),
            "reordered": UPSTREAM.replace(b'\t\t\ten = enemy.name.en,\n' + ZH_CN, ZH_CN + b'\t\t\ten = enemy.name.en,\n'),
            "indentation": UPSTREAM.replace(b'\t\t\ten = enemy.name.en,', b'\t\t\t\ten = enemy.name.en,'),
            "no loop": UPSTREAM[:UPSTREAM.index(b"for _,")] + b"return localization\n",
            "other header": UPSTREAM.replace(b'"specials", "elites"', b'"specials"'),
            "two loops": UPSTREAM + UPSTREAM[UPSTREAM.index(b"for _,"):UPSTREAM.index(b"\nreturn")],
        }
        for name, upstream in cases.items():
            with self.subTest(name):
                self.blocked(LOOP_SHAPE_DIFFERS, upstream=upstream)

    # Scenario: upstream's loop already has the same zh-tw line, or another zh-tw line.
    # Purpose: Condition 4: never backfill next to an upstream zh-tw line; a human decides.
    def test_upstream_zh_tw_line_blocks(self):
        for name, upstream in {"same line": BACKFILLED,
                               "other line": UPSTREAM.replace(ZH_CN, ZH_CN + b'\t\t\t["zh-tw"] = enemy.name.tw,\n'),
                               "comment": UPSTREAM.replace(ZH_CN, ZH_CN + b'\t\t\t-- zh-tw todo\n')}.items():
            with self.subTest(name):
                self.blocked(UPSTREAM_HAS_ZH_TW, upstream=upstream)

    # Scenario: main lacks the line, has no blob, or carries two zh-tw lines in the loop.
    # Purpose: Without exactly one line on main there is nothing provable to copy.
    def test_main_without_one_line_blocks(self):
        for name, kwargs in {"main lacks line": {"main": MAIN.replace(PRIVATE, b"")},
                             "no main blob": {"main": None},
                             "no blob id": {"blob": ""},
                             "two lines": {"main": MAIN.replace(PRIVATE, PRIVATE + b'\t\t\t["zh-tw"] = 1,\n')},
                             "two loops": {"main": MAIN + MAIN[MAIN.index(b"for _,"):MAIN.index(b"\nreturn")]
                                           .replace(b"elites", b"bosses")}}.items():
            with self.subTest(name):
                self.blocked(MAIN_LINE_MISSING, **kwargs)

    # Scenario: the same line already sits outside the loop, in upstream or on main.
    # Purpose: Condition 5: the line must occur exactly once in the whole file.
    def test_line_must_be_unique_in_the_file(self):
        stray = b"local x = {\n" + PRIVATE + b"}\n"
        self.blocked(LINE_NOT_UNIQUE, upstream=UPSTREAM + stray)
        self.blocked(LINE_NOT_UNIQUE, main=MAIN + stray)

    def test_registry_loader_is_required(self):
        self.blocked(REGISTRY_LOADER_MISSING, upstream=UPSTREAM.replace(MODULE, b"Other/enemies"))
        self.blocked(REGISTRY_LOADER_MISSING, main=MAIN.replace(MODULE, b"Other/enemies"))

    # Scenario: the backfilled line is removed, duplicated or edited after insertion.
    # Purpose: verify_backfilled refuses every tampered copy.
    def test_verify_refuses_tampered_copy(self):
        _, record = backfill()
        verify_backfilled(record, BACKFILLED, "x")
        for name, data in {"removed": UPSTREAM, "duplicated": BACKFILLED.replace(PRIVATE, PRIVATE * 2),
                           "edited": BACKFILLED.replace(PRIVATE, PRIVATE.replace(b"name", b"nome")),
                           "missing": None}.items():
            with self.subTest(name), self.assertRaisesRegex(ValueError, "zh-tw backfill"):
                verify_backfilled(record, data, "x")
        for evidence in (None, record.record(), "x"):
            with self.subTest(evidence=type(evidence)), self.assertRaisesRegex(ValueError, "no backfill evidence"):
                verify_backfilled(evidence, BACKFILLED, "x")


class FakeSkill:
    def __init__(self, loc, apply_output=None):
        self.loc = loc
        self.apply_output = apply_output
        self.calls = []

    def __call__(self, script, *args):
        self.calls.append(script)
        loc = self.loc
        if script == "New-LocalizationWorkset":
            raw = (loc.stage / REG).read_bytes() if (loc.stage / REG).is_file() else None
            new = {"sha256": sha256((loc.stage / loc.relative).read_bytes())}
            if raw is not None:
                new["enemyRegistry"] = {"path": str((loc.stage / REG).resolve()), "sha256": sha256(raw)}
            loc.workset.write_text(json.dumps({"units": [], "new": new, "translationBinding": {
                "rulesSha256": "r", "glossarySha256": "g"}}), encoding="utf-8")
            return {"status": "ready", "coverageAssurance": "document-proof-v2"}
        if script == "Apply-LocalizationWorkset":
            workset = json.loads(loc.workset.read_text(encoding="utf-8"))
            if self.apply_output is not None:
                (loc.stage / loc.relative).write_bytes(self.apply_output)
            if "enemyRegistry" in workset["new"]:
                output = (loc.stage / REG).read_bytes()
                workset["apply"] = {"enemyRegistry": {"inputSha256": workset["new"]["enemyRegistry"]["sha256"],
                                                      "outputSha256": sha256(output), "outputSize": len(output)}}
            loc.workset.write_text(json.dumps(workset), encoding="utf-8")
            return {"result": "passed", "coverageAssurance": "document-proof-v2"}
        if script == "Test-LocalizationWorksetReceipt":
            return {"result": "passed", "coverageAssurance": "document-proof-v2"}
        raise AssertionError(script)


class LocalizationBackfillTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        (self.root / "run").mkdir()

    def localization(self, mod_path=MOD, source_id="nexus-1203", main=MAIN, apply_output=None):
        loc = Localization(self.root, self.root / "run", self.root, self.root / "skill", mod_path, "base",
                           source_id, self.root / "cache")
        skill = FakeSkill(loc, apply_output)
        self.enterContext(patch.object(loc, "powershell", side_effect=skill))
        self.main_blob = self.enterContext(patch.object(loc, "_main_blob", return_value=(BLOB, main)))
        return loc, skill

    # Scenario: the allow-listed 1203 registry ships with an upstream loop lacking the private line.
    # Purpose: Only the staged copy (and NEW evidence) changes; the raw upstream and both digests are kept.
    def test_allow_listed_registry_backfills_staged_copy_only(self):
        loc, skill = self.localization()
        upstream = bytes(UPSTREAM)
        files = {LOC: upstream, REG: b"return {}\n"}
        loc.generate(files)
        self.main_blob.assert_called_once_with(LOC)
        self.assertEqual((loc.stage / LOC).read_bytes(), BACKFILLED)
        self.assertEqual((loc.artifacts / "new.lua").read_bytes(), BACKFILLED)
        self.assertEqual(upstream, UPSTREAM)
        self.assertEqual((loc.artifacts / ZH_TW_BACKFILL_UPSTREAM).read_bytes(), UPSTREAM)
        evidence = json.loads((loc.artifacts / ZH_TW_BACKFILL_EVIDENCE).read_text(encoding="utf-8"))
        self.assertEqual((evidence["upstreamSha256"], evidence["backfilledSha256"], evidence["mainBlob"]),
                         (sha256(UPSTREAM), sha256(BACKFILLED), BLOB))
        self.assertEqual(json.loads(loc.workset.read_text(encoding="utf-8"))["new"]["sha256"], sha256(BACKFILLED))
        self.assertIn(BACKFILL_NOTE, loc.zh_tw_backfill.note())
        self.assertIn(sha256(UPSTREAM), loc.zh_tw_backfill.note())
        merged, _ = loc.apply({"units": []}, {})
        self.assertEqual(merged, BACKFILLED)
        self.assertEqual(skill.calls, ["New-LocalizationWorkset", "Apply-LocalizationWorkset",
                                       "Test-LocalizationWorksetReceipt"])

    # Scenario: a non-allow-listed MOD/source, or 1203 without the registry in NEW.
    # Purpose: No backfill: the staged file is the upstream file and main is never read.
    def test_outside_allow_list_no_backfill(self):
        cases = (((MODS / "Example").as_posix(), "nexus-1203", {LOC: UPSTREAM, REG: b"return {}\n"}),
                 (MOD, "nexus-1204", {LOC: UPSTREAM, REG: b"return {}\n"}),
                 (MOD, "nexus-1203", {LOC: UPSTREAM}))
        for mod_path, source_id, files in cases:
            with self.subTest(mod_path=mod_path, source_id=source_id, files=sorted(files)):
                self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
                (self.root / "run").mkdir()
                loc, _ = self.localization(mod_path, source_id)
                loc.generate(dict(files))
                self.main_blob.assert_not_called()
                self.assertIsNone(loc.zh_tw_backfill)
                self.assertEqual((loc.stage / LOC).read_bytes(), UPSTREAM)
                self.assertFalse((loc.artifacts / ZH_TW_BACKFILL_EVIDENCE).exists())

    # Scenario: shape differs, upstream already has zh-tw, or main lacks the line.
    # Purpose: A human block before the Skill runs; nothing is staged as backfilled.
    def test_blocked_backfill_is_a_human_block_before_the_skill(self):
        cases = {LOOP_SHAPE_DIFFERS: (UPSTREAM.replace(ZH_CN, ZH_CN + b'\t\t\t["ja"] = enemy.name.ja,\n'), MAIN),
                 UPSTREAM_HAS_ZH_TW: (BACKFILLED, MAIN),
                 MAIN_LINE_MISSING: (UPSTREAM, MAIN.replace(PRIVATE, b""))}
        for detail, (upstream, main) in cases.items():
            with self.subTest(detail):
                self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
                (self.root / "run").mkdir()
                loc, skill = self.localization(main=main)
                with self.assertRaises(LocalizationBlocked) as caught:
                    loc.generate({LOC: upstream, REG: b"return {}\n"})
                block = caught.exception.block
                self.assertEqual(block.kind, "human")
                self.assertEqual([(r.code, r.detail_code) for r in block.reasons], [(BACKFILL_BLOCK_CODE, detail)])
                self.assertEqual(skill.calls, [])
                self.assertIsNone(loc.zh_tw_backfill)
                self.assertFalse((loc.stage / LOC).exists())

    # Scenario: the staged NEW evidence is changed after insertion, or Apply drops/duplicates the line.
    # Purpose: Apply refuses before Receipt, so no registry or localization bytes are released.
    def test_tampered_backfill_after_insertion_is_refused(self):
        for name in ("new evidence edited", "apply dropped line", "apply duplicated line"):
            with self.subTest(name):
                self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
                (self.root / "run").mkdir()
                output = {"apply dropped line": UPSTREAM,
                          "apply duplicated line": BACKFILLED.replace(PRIVATE, PRIVATE * 2)}.get(name)
                loc, skill = self.localization(apply_output=output)
                loc.generate({LOC: UPSTREAM, REG: b"return {}\n"})
                if name == "new evidence edited":
                    (loc.artifacts / "new.lua").write_bytes(UPSTREAM)
                with self.assertRaisesRegex(LocalizationError, "zh-tw backfill"):
                    loc.apply({"units": []}, {})
                self.assertNotIn("Test-LocalizationWorksetReceipt", skill.calls)
                self.assertIsNone(loc.enemy_registry_output)


class MainBlobTests(unittest.TestCase):
    # Scenario: the base commit holds the localization file; the working tree holds something else.
    # Purpose: The line is read from main's Git object, never from the working tree or from code.
    def test_main_blob_is_read_from_the_git_object(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))

        def git(*args):
            return subprocess.run(["git", *args], cwd=root, check=True, capture_output=True).stdout.decode().strip()

        git("init", "-q")
        git("config", "core.autocrlf", "false")
        path = root / MOD / LOC
        path.parent.mkdir(parents=True)
        path.write_bytes(MAIN)
        git("add", "--all")
        base = git("-c", "user.name=t", "-c", "user.email=t@example.invalid", "commit", "-q", "-m", "main")
        base = git("rev-parse", "HEAD")
        path.write_bytes(MAIN.replace(PRIVATE, b'\t\t\t["zh-tw"] = "worktree",\n'))
        loc = Localization(root, root / "run", root, root / "skill", MOD, base, "nexus-1203", root / "cache")
        oid, data = loc._main_blob(LOC)
        self.assertEqual((oid, data), (git("rev-parse", f"HEAD:{MOD}/{LOC}"), MAIN))
        self.assertEqual(loc._main_blob("missing.lua"), (None, None))
        result, record = backfill_private_line(UPSTREAM, data, oid, LOC, MODULE)
        self.assertEqual((result, record.main_blob), (BACKFILLED, oid))


if __name__ == "__main__":
    unittest.main()
