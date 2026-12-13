"""Removed-route contract tests; external Skill/runtime and publication stay offline."""
import hashlib
import importlib
import io
import json
from pathlib import Path
import re
import tempfile
import unittest
import zipfile
from unittest.mock import Mock, patch
from scripts.localization_lint.runtime import LocalizationValidationError

from scripts.mod_update_orchestrate.discover import discover
from scripts.mod_update_orchestrate.pr import run_git
from scripts.mod_update_orchestrate.tree import MODS
from scripts.mod_update_orchestrate.loc_layout import _preserve_layout
from scripts.mod_update_orchestrate.tests.test_pipeline import issue, comment, marker
from scripts.mod_update_watch.registry import load_registry

p = importlib.import_module("scripts.mod_update_orchestrate.process")
ENTRY = ("### [Retired](https://www.nexusmods.com/warhammer40kdarktide/mods/123)\r\n"
         "    Keep description\r\n- MOD 網站最後更新日期：old\r\n- MOD 版本：Version 1\r\n"
         "- MOD 檔案名稱：old\r\n- 手動維護最後下載日期：2026-01-01\r\n"
         "- 移除原因：keep exactly\r\n- 來源類型：作者 hotfix\r\n")
README = ("\ufeff# Active\r\nkeep\n# 移除的MOD\r\n" + ENTRY + "\r\n# Footer\nkeep footer").encode()
OLD = 'return { stable = { en = "Stable", ["zh-tw"] = "穩定" } }\r\n'.encode()
NEW = b'return { stable = { en = "Stable" }, added = { en = "Added" } }\n'
APPLIED = 'return { stable = { en = "Stable", ["zh-tw"] = "穩定" }, added = { en = "Added", ["zh-tw"] = "新增" } }\n'.encode()


def runtime(source):
    # The controlled LuaJIT boundary is covered by the existing runtime suite.
    text = source.decode()
    if not text.startswith("return {"):
        raise ValueError("invalid localization")
    return {key: {'["zh-tw"]': ("string", value)} for key, value in
            re.findall(r'(\w+)\s*=\s*\{[^{}]*\["zh-tw"\]\s*=\s*"([^"]*)"', text)}


class RemovedRouteTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve() / "repo"
        self.root.mkdir()
        self.scratch = self.root.parent / "scratch"
        self.scratch.mkdir()
        self.git = lambda *a, **kw: run_git(self.root, *a, **kw)
        self.git("init", "-q")
        self.git("config", "core.autocrlf", "false")
        self.path = (MODS / "Retired").as_posix()
        self.readme = self.root / "README.md"
        self.readme.write_bytes(README)
        self.order = self.root / MODS / "mod_load_order.txt"
        self.order.parent.mkdir(parents=True)
        self.order.write_bytes(b"Other\r\n")
        self.files = {"Retired.mod": b"return {}\r\n", "Retired_localization.lua": OLD,
                      "unchanged.lua": b"return true\r\n"}
        self.write_old()
        self.parent = self.commit("before removal")
        self.remove_old()
        self.deletion = self.commit("remove")
        self.base = self.deletion
        self.archive_files = {"Retired/Retired.mod": b"return { new = true }\n",
                              "Retired/Retired_localization.lua": NEW,
                              "Retired/unchanged.lua": self.files["unchanged.lua"]}
        self.github = Mock()
        self.github.issue.return_value = issue()
        self.github.pulls.return_value = []
        self.github.list_open_issues.return_value = [issue()]
        self.github.pull_url.return_value = "https://example.invalid/pull/22"
        self.logs = []
        self.published = []

    def write_old(self):
        for name, value in self.files.items():
            path = self.root / self.path / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(value)

    def remove_old(self):
        # Only explicit files in this test's temporary repository are removed.
        for name in self.files:
            (self.root / self.path / name).unlink(missing_ok=True)
        (self.root / self.path).rmdir()

    def commit(self, message):
        self.git("add", "-A")
        self.git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                 "commit", "-qm", message, "--allow-empty")
        return self.git("rev-parse", "HEAD")

    def execute(self, *, applied=APPLIED, readme_tamper=False, order_tamper=False, layout_error=False, route="new"):
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w") as archive:
            for name, value in self.archive_files.items():
                archive.writestr(name, value)
        blob = buffer.getvalue()
        received = marker(filename="retired.zip", uploaded_at="2026-12-01T00:00:00Z").replace(
            "a" * 32, hashlib.md5(blob).hexdigest())
        self.github.comments.return_value = [comment(received)]
        drive = Mock()
        drive.download.side_effect = lambda _, dest, limit: dest.write_bytes(blob)
        loc = Mock()
        loc.relative = "Retired_localization.lua"
        loc.localized_source_lint_keys = frozenset()
        document = {"units": [], "translationBinding": {"rulesSha256": "rules", "glossarySha256": "terms"}}
        loc.generate.return_value = document
        loc.translate.return_value = (0, {}, document)
        loc.apply.return_value = (applied, [])
        update, install = p.update_readme, p.install_tree

        def update_readme(*args, **kwargs):
            result = update(*args, **kwargs)
            if readme_tamper:
                self.readme.write_bytes(self.readme.read_bytes().replace(b"keep exactly", b"changed"))
            return result

        def install_tree(*args, **kwargs):
            result = install(*args, **kwargs)
            if order_tamper:
                self.order.write_bytes(b"Other\r\nRetired\r\n")
            return result

        def publish(*args, **kwargs):
            self.published.append({"body": args[5], "tree": {
                f.relative_to(self.root / self.path).as_posix(): f.read_bytes()
                for f in (self.root / self.path).rglob("*") if f.is_file()},
                "readme": self.readme.read_bytes(), "order": self.order.read_bytes(),
                "hash": (self.root / args[9][2]).read_text(), "options": kwargs})
            return 22

        self.base = self.git("rev-parse", "HEAD")
        with (patch.object(p, "latest", return_value=self.base),
              patch.object(p, "Localization", return_value=loc) as factory,
              patch.object(p, "load_localization", side_effect=runtime, create=True),
              patch.object(p, "preserve_layout", side_effect=(
                  LocalizationValidationError("OLD zh-TW missing") if layout_error else _preserve_layout)),
              patch.object(p, "find_base", return_value=None),
              patch.object(p, "lint_changes") as lint,
              patch.object(p, "update_readme", side_effect=update_readme),
              patch.object(p, "install_tree", side_effect=install_tree),
              patch.object(p, "publish", side_effect=publish)):
            p.process(self.root, self.git, self.github, drive, "processed", 7, 123, 9001,
                      self.root, self.scratch, self.scratch / "cache", route=route, emit=self.logs.append)
        return factory, lint

    def blocked(self, condition, **kwargs):
        self.execute(**kwargs)
        self.assertFalse(self.published)
        self.assertTrue(any("BLOCKED：README 已有相同 Nexus ID" in line and condition in line
                            for line in self.logs), self.logs)

    # Scenario: Given one removed entry and one deletion, when processing MAIN.
    # Purpose: Restore merged files, protect OLD, preserve metadata and emit proof.
    def test_InterT10_removed_update_restores_and_receipts(self):
        # Given / When
        factory, lint = self.execute()
        # Then
        self.assertEqual(len(self.published), 1, self.logs)
        result = self.published[0]
        self.assertEqual(result["tree"]["unchanged.lua"], self.files["unchanged.lua"])
        self.assertIn("穩定".encode(), result["tree"]["Retired_localization.lua"])
        self.assertEqual(result["tree"]["Retired.mod"], b"return { new = true }\r\n")
        expected = README.replace("：old\r\n".encode(), "：Last updated 01 December 2026, 08:00AM\r\n".encode(), 1)
        expected = expected.replace(b"Version 1\r\n", b"Version 2\r\n").replace(
            "- MOD 檔案名稱：old".encode(), "- MOD 檔案名稱：retired".encode())
        date_line = next(line for line in result["readme"].splitlines() if line.startswith("- 手動維護最後下載日期：".encode()))
        expected = expected.replace("- 手動維護最後下載日期：2026-01-01".encode(), date_line)
        self.assertEqual(result["readme"], expected)
        self.assertEqual(result["order"], b"Other\r\n")
        self.assertIn("repo_directory=Retired\n", result["hash"])
        self.assertIn("main_file_id=9001\n", result["hash"])
        self.assertEqual(result["options"]["route"], "update")
        self.assertEqual(factory.call_args.args[4:6], (self.path, self.parent))
        lint.assert_called_once()
        proof = json.loads(result["body"].split("removedRoute: ", 1)[1].split("\n", 1)[0])
        self.assertEqual(proof, {"readmeSection": "移除的MOD", "deletionCommit": self.deletion,
                               "baselineCommit": self.parent, "baselineFiles": {
                                   key: hashlib.sha256(value).hexdigest() for key, value in self.files.items()}})
        self.assertTrue(any("removedRoute: " in line for line in self.logs))
        mods, unmapped = load_registry(self.root)
        self.assertFalse(unmapped)
        self.assertEqual(mods, [])  # cleanup restores the base after publication

    # Scenario: Given a removed MAIN receipt, when discovery builds the workflow matrix.
    # Purpose: Preserve the existing CLI route while processing removed entries internally.
    def test_InterT15_discovery_keeps_cli_compatible_route(self):
        self.github.comments.return_value = [comment(marker())]
        matrix, _ = discover(self.root, self.github, {})
        self.assertEqual([(item["route"], item["action"]) for item in matrix], [("new", "update")])

    # Scenario: Given an ID in active and removed sections, when processing.
    # Purpose: Enforce C1 uniqueness across the entire README.
    def test_InterT20_active_and_removed_duplicate_blocks(self):
        self.readme.write_bytes(ENTRY.encode() + README)
        self.commit("duplicate")
        self.blocked("C1")

    # Scenario: Given two removed entries, when processing.
    # Purpose: Enforce C1 uniqueness within removed entries.
    def test_InterT21_two_removed_entries_block(self):
        self.readme.write_bytes(README + b"\r\n" + ENTRY.encode())
        self.commit("duplicate")
        self.blocked("C1")

    # Scenario: Given an ID in both sections, when the active registry yields route=update.
    # Purpose: C1 must also guard the real workflow path, not only direct new-route calls.
    def test_InterT22_duplicate_blocks_on_update_route(self):
        self.readme.write_bytes(ENTRY.encode() + README)
        self.commit("active duplicate")
        self.blocked("C1", route="update")

    # Scenario: Given two .mod entries, when processing.
    # Purpose: Enforce C2 unique archive entry point.
    def test_InterT30_multiple_mod_entries_block(self):
        self.archive_files["Retired/extra.mod"] = b"return {}"
        self.blocked("C2")

    # Scenario: Given an unsafe directory, when processing.
    # Purpose: Enforce C2 before constructing paths.
    def test_InterT31_unsafe_directory_blocks(self):
        # Keep C3/C4 valid for the unsafe D too, so only C2 is violated.
        self.path = (MODS / ".hidden").as_posix()
        self.files[".hidden.mod"] = self.files.pop("Retired.mod")
        self.write_old()
        self.parent = self.commit("unsafe directory before removal")
        self.remove_old()
        self.deletion = self.commit("remove unsafe directory")
        self.archive_files = {name.replace("Retired/", ".hidden/").replace("/Retired.mod", "/.hidden.mod"): value
                              for name, value in self.archive_files.items()}
        self.blocked("C2")

    # Scenario: Given no deletion in base history, when processing.
    # Purpose: Enforce C3 lower bound independently of localization.
    def test_InterT40_no_deletion_blocks(self):
        self.git("checkout", "--orphan", "no-history")
        self.git("rm", "--cached", "-r", ".")
        self.commit("no deletion")
        self.blocked("C3")

    # Scenario: Given delete/restore/delete history, when processing.
    # Purpose: Enforce C3 upper bound.
    def test_InterT41_two_deletions_block(self):
        self.write_old()
        self.commit("restore")
        self.remove_old()
        self.commit("remove again")
        self.blocked("C3")

    # Scenario: Given restored base directory, when processing removed README.
    # Purpose: Enforce C3 absent directory on base.
    def test_InterT42_present_base_directory_blocks(self):
        self.write_old()
        self.commit("restored")
        self.blocked("C3")

    # Scenario: Given missing or ambiguous OLD localization, when processing.
    # Purpose: Enforce C4 safe baseline layout.
    def test_InterT50_old_localization_layout_blocks(self):
        self.git("reset", "--hard", self.parent)
        (self.root / self.path / "Retired_localization.lua").unlink()
        self.commit("no localization")
        self.remove_old()
        self.commit("remove")
        self.blocked("C4")

    # Scenario: Given OLD with two localization files or invalid Lua, when processing.
    # Purpose: Require a uniquely parseable C4 baseline before invoking the Skill.
    def test_InterT51_ambiguous_or_invalid_baseline_blocks(self):
        for ambiguous in (True, False):
            with self.subTest(ambiguous=ambiguous):
                self.git("reset", "--hard", self.parent)
                extra = self.root / self.path / "extra_localization.lua"
                if ambiguous:
                    extra.write_bytes(OLD)
                else:
                    (self.root / self.path / "Retired_localization.lua").write_bytes(b"invalid Lua")
                self.commit("invalid baseline")
                if ambiguous:
                    extra.unlink()
                self.remove_old()
                self.commit("remove")
                self.logs.clear()
                self.blocked("C4")

    # Scenario: Given OLD history has a symlink blob, when resolving its baseline.
    # Purpose: Enforce C4 ordinary blobs without needing Windows symlink privileges.
    def test_InterT52_nonregular_baseline_blocks(self):
        self.git("reset", "--hard", self.parent)
        blob = self.git("hash-object", "-w", "--stdin", input=b"target")
        link = self.path + "/link"
        self.git("update-index", "--add", "--cacheinfo", "120000," + blob + "," + link)
        parent = self.git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                          "commit-tree", self.git("write-tree"), "-p", self.parent, "-m", "symlink baseline")
        self.git("update-ref", "HEAD", parent)
        self.git("update-index", "--force-remove", "--", link)
        self.remove_old()
        self.commit("remove")
        self.blocked("C4")
    # Scenario: Given another hash owning D, when processing.
    # Purpose: Enforce C5 case insensitive ownership.
    def test_InterT60_hash_directory_collision_blocks(self):
        path = self.root / ".hash/Other.hash"
        path.parent.mkdir()
        path.write_text("nexus_id=456\nrepo_directory=retired\n")
        self.commit("other owner")
        self.blocked("C5")

    # Scenario: Given README, same-name hash or overrides ownership, when resolving.
    # Purpose: Guard C5 independent sources without relying on registry mapping errors.
    def test_InterT61_other_owners_block(self):
        for owner in ("readme", "hash", "override"):
            with self.subTest(owner=owner):
                self.git("reset", "--hard", self.deletion)
                if owner == "readme":
                    self.readme.write_bytes(README + b"\r\n" + ENTRY.replace("/123)", "/456)").encode())
                elif owner == "hash":
                    path = self.root / ".hash/RETIRED.hash"
                    path.parent.mkdir(exist_ok=True)
                    path.write_text("nexus_id=456\n")
                else:
                    path = self.root / ".github/mod-update-watch/overrides.json"
                    path.parent.mkdir(parents=True)
                    path.write_text(json.dumps({"schemaVersion": 1, "directories": {"456": "RETIRED"}, "ignore": []}))
                self.commit("owner")
                self.logs.clear()
                self.blocked("C5")

    # Scenario: Given applied output changing OLD zh-tw, when processing.
    # Purpose: Enforce C6 before writing or publication.
    def test_InterT70_old_translation_changed_blocks(self):
        self.blocked("C6", applied=APPLIED.replace("穩定".encode(), "變更".encode()))

    # Scenario: Given OLD values dropped from applied output, when processing.
    # Purpose: Block both a missing zh-tw field and a missing whole localization key.
    def test_InterT71_old_translation_missing_blocks(self):
        for applied in (NEW, b"return {}\n"):
            with self.subTest(applied=applied):
                self.logs.clear()
                self.blocked("C6", applied=applied)

    # Scenario: Given existing survival validation rejects applied OLD, when processing.
    # Purpose: Preserve the removed-route BLOCKED prefix for C6 failures too.
    def test_InterT72_existing_survival_failure_blocks(self):
        self.blocked("C6", layout_error=True)

    # Scenario: Given a writer changing removal reason, when processing.
    # Purpose: Enforce C7 byte preservation beyond the four fields.
    def test_InterT80_removal_reason_changed_blocks(self):
        self.blocked("C7", readme_tamper=True)

    # Scenario: Given a target entry missing an update field, when writing README.
    # Purpose: Fail closed with the C7 receipt rather than leaking an unclassified exception.
    def test_InterT81_missing_readme_field_blocks(self):
        self.readme.write_bytes(README.replace("- MOD 版本：Version 1\r\n".encode(), b""))
        self.commit("missing update field")
        self.blocked("C7")

    # Scenario: Given an installer adding a load order line, when processing.
    # Purpose: Enforce C8 unchanged activation state.
    def test_InterT90_load_order_changed_blocks(self):
        self.blocked("C8", order_tamper=True)
