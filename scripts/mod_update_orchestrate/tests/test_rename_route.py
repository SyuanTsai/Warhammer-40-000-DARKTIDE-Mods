"""Rename contract fixtures with real temporary Git and offline external boundaries."""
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

from scripts.mod_update_orchestrate import pr
from scripts.mod_update_orchestrate.pr import run_git
from scripts.mod_update_orchestrate.tree import MODS
from scripts.mod_update_orchestrate.loc_layout import _preserve_layout
from scripts.mod_update_orchestrate.tests.test_pipeline import issue, comment, marker

p = importlib.import_module("scripts.mod_update_orchestrate.process")
ENTRY = ("### [Retired](https://www.nexusmods.com/warhammer40kdarktide/mods/123)\r\n"
         "    Keep description\r\n- MOD 網站最後更新日期：old\r\n- MOD 版本：Version 1\r\n"
         "- MOD 檔案名稱：old\r\n- 手動維護最後下載日期：2026-01-01\r\n"
         "- 移除原因：keep exactly\r\n- 來源類型：作者 hotfix\r\n")
OLD = 'return { stable = { en = "Stable", ["zh-tw"] = "穩定" } }\r\n'.encode()
NEW = b'return { stable = { en = "Stable" }, added = { en = "Added" } }\n'
APPLIED = 'return { stable = { en = "Stable", ["zh-tw"] = "穩定" }, added = { en = "Added", ["zh-tw"] = "新增" } }\n'.encode()



class RenameRouteTests(unittest.TestCase):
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
        self.path = (MODS / "Old").as_posix()
        self.target = (MODS / "New").as_posix()
        self.readme = self.root / "README.md"
        self.original = ("\ufeff# Active\r\n" + ENTRY.replace("Retired", "Old").replace("Keep description", "掃描助手")
                         + "\r\n# Footer\nkeep footer").encode()
        self.readme.write_bytes(self.original)
        self.order = self.root / MODS / "mod_load_order.txt"
        self.order.parent.mkdir(parents=True)
        self.order.write_bytes(b"Other\r\n--Old    -- OK \r\nOldish\n-- comment Old\n")
        self.original_order = self.order.read_bytes()
        self.files = {"Old.mod": self.entry("Old"), "scripts/mods/Old/Old_localization.lua": OLD,
                      "extra/obsolete.txt": b"obsolete"}
        for name, value in self.files.items():
            path = self.root / self.path / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(value)
        (self.root / ".hash").mkdir()
        (self.root / ".hash/legacy.hash").write_text("nexus_id=123\nrepo_directory=Old\nmod=Old\nversion=1\n")
        self.commit("baseline")
        self.archive_files = {"New/New.mod": self.entry("New"),
                              "New/scripts/mods/New/New_localization.lua": NEW, "New/core.lua": b"return true\n"}
        self.github = Mock()
        self.github.issue.return_value = issue()
        self.github.pulls.return_value = []
        self.github.pull_url.return_value = "https://example.invalid/pull/22"
        self.logs, self.published = [], []

    @staticmethod
    def entry(name):
        return (f'return {{ new_mod("{name}", {{ mod_script = "{name}/scripts/mods/{name}/main", '
                f'mod_data = "{name}/scripts/mods/{name}/data", '
                f'mod_localization = "{name}/scripts/mods/{name}/{name}_localization" }}) }}\n').encode()

    def commit(self, message):
        self.git("add", "-A")
        self.git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "-qm", message)
        return self.git("rev-parse", "HEAD")

    def execute(self, *, applied=APPLIED, tamper=None, blocked=False, fail_lint=False):
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w") as archive:
            for name, value in self.archive_files.items():
                archive.writestr(name, value)
        blob = buffer.getvalue()
        received = marker(filename="new.zip", uploaded_at="2026-12-01T00:00:00Z", mod_name="New Official").replace(
            "a" * 32, hashlib.md5(blob).hexdigest())
        self.github.comments.return_value = [comment(received)]
        drive = Mock()
        drive.download.side_effect = lambda _, dest, limit: dest.write_bytes(blob)
        loc = Mock()
        loc.relative = "scripts/mods/Old/Old_localization.lua"
        loc.localized_source_lint_keys = frozenset()
        document = {"units": [{"action": "BLOCKED"}] if blocked else [],
                    "translationBinding": {"rulesSha256": "rules", "glossarySha256": "terms"}}
        loc.generate.return_value = document
        loc.translate.return_value = (0, {}, document)
        loc.apply.return_value = (applied, [])
        install = p.install_tree
        def install_tree(*args, **kwargs):
            result = install(*args, **kwargs)
            if tamper == "both":
                path = self.root / self.path / "left.txt"
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b"left")
            if tamper in ("description", "link"):
                raw = self.readme.read_bytes()
                raw = raw.replace("掃描助手".encode(), b"changed") if tamper == "description" else raw.replace(b"/123)", b"/123?changed)")
                self.readme.write_bytes(raw)
            if tamper == "order":
                self.order.write_bytes(self.order.read_bytes().replace(b"--New", b"New"))
            if tamper == "outside":
                (self.root / "outside.txt").write_bytes(b"bad")
            return result
        def publish(*args, **kwargs):
            self.published.append({"body": args[5], "old": (self.root / self.path).exists(),
                "tree": {f.relative_to(self.root / self.target).as_posix(): f.read_bytes()
                         for f in (self.root / self.target).rglob("*") if f.is_file()},
                "readme": self.readme.read_bytes(), "order": self.order.read_bytes(),
                "hash": (self.root / ".hash/legacy.hash").read_text(), "paths": args[9], "options": kwargs})
            return 22
        base = self.git("rev-parse", "HEAD")
        def static(source):
            return {key: {('["zh-tw"]' if field == 'zh-tw' else field): ("string", value)
                          for field, value in re.findall(r'(en|\["zh-tw"\])\s*=\s*"([^"\n]*)"', fields)
                          for field in [field.replace('["', '').replace('"]', '')]}
                    for key, fields in re.findall(r'(\w+)\s*=\s*\{([^{}]*)\}', source.decode())}
        with (patch.object(p, "latest", return_value=base), patch.object(p, "Localization", return_value=loc) as factory,
              patch("scripts.localization_lint.runtime.load_localization", side_effect=static, create=True),
              patch.object(p, "preserve_layout", side_effect=_preserve_layout),
              patch.object(p, "find_base", return_value=None), patch.object(p, "lint_changes", side_effect=ValueError("lint rejected") if fail_lint else None) as lint,
              patch.object(p, "install_tree", side_effect=install_tree), patch.object(p, "publish", side_effect=publish)):
            p.process(self.root, self.git, self.github, drive, "processed", 7, 123, 9001,
                      self.root, self.scratch, self.scratch / "cache", emit=self.logs.append)
        return factory, lint

    def blocked(self, **kwargs):
        self.execute(**kwargs)
        self.assertFalse(self.published, self.logs)
        self.assertTrue(any("BLOCKED" in line or "登錄無法唯一" in line or "Gate 拒絕" in line for line in self.logs), self.logs)

    # Scenario: Given renamed upstream, when processed. Purpose: preserve OLD keys and exact metadata bytes.
    def test_InterT10_rename_preserves_translations_and_receipts(self):
        factory, lint = self.execute()
        self.assertEqual(len(self.published), 1, self.logs)
        result = self.published[0]
        self.assertFalse(result["old"])
        self.assertIn("穩定".encode(), result["tree"]["scripts/mods/New/New_localization.lua"])
        self.assertNotIn("extra/obsolete.txt", result["tree"])
        self.assertEqual(result["order"], self.original_order.replace(b"--Old    ", b"--New    "))
        expected = self.original.replace(b"[Old]", b"[New Official]")
        expected = expected.replace("：old\r\n".encode(), "：Last updated 01 December 2026, 08:00AM\r\n".encode(), 1)
        expected = expected.replace(b"Version 1\r\n", b"Version 2\r\n").replace("- MOD 檔案名稱：old".encode(), "- MOD 檔案名稱：new".encode())
        date = next(line for line in result["readme"].splitlines() if line.startswith("- 手動維護最後下載日期：".encode()))
        expected = expected.replace("- 手動維護最後下載日期：2026-01-01".encode(), date)
        self.assertEqual(result["readme"], expected)
        for value in ("repo_directory=New\n", "mod=New\n", "filename=new.zip\n"):
            self.assertIn(value, result["hash"])
        self.assertIn("renameRoute: ", result["body"])
        proof = json.loads(result["body"].split("renameRoute: ")[1].split("\n")[0])
        self.assertEqual(proof, {"from": "Old", "to": "New", "modIdFrom": "Old", "modIdTo": "New", "droppedKeys": []})
        self.assertTrue(any("renameRoute: " in line for line in self.logs))
        self.assertEqual(factory.call_args.args[4], self.path)
        lint.assert_called_once()
        generated = factory.return_value.generate.call_args.args[0]
        self.assertEqual(generated["scripts/mods/Old/Old_localization.lua"], NEW)
        self.assertNotIn("scripts/mods/New/New_localization.lua", generated)
        self.assertEqual(result["options"]["rename_from"], self.path)
        self.assertFalse((self.root / self.target).exists())
        self.assertTrue((self.root / self.path).exists())

    # Scenario: The load order is committed with LF but checked out as CRLF (core.autocrlf=true).
    # Purpose: Only the directory token changes; checkout line endings never reach the published file.
    def test_InterT11_crlf_checkout_keeps_lf_load_order(self):
        committed = self.original_order.replace(b"\r\n", b"\n")
        self.order.write_bytes(committed)
        self.commit("LF load order")
        git = self.git

        def git_with_crlf(*args, **kwargs):
            return git("-c", "core.autocrlf=true", *args, **kwargs)

        with patch.object(self, "git", git_with_crlf):
            self.order.unlink()
            self.git("checkout", "--", (MODS / "mod_load_order.txt").as_posix())
            self.assertIn(b"\r\n", self.order.read_bytes())
            self.execute()
        self.assertEqual(len(self.published), 1, self.logs)
        self.assertEqual(self.published[0]["order"], committed.replace(b"--Old    ", b"--New    "))

    # Scenario: Upstream renames the directory to match the MOD's own README display name and hash fields.
    # Purpose: Only other owners collide; the renamed MOD's own records never block admission.
    def test_InterT12_own_display_name_does_not_collide(self):
        self.readme.write_bytes(self.original.replace(b"[Old]", b"[New]"))
        (self.root / ".hash/legacy.hash").write_text(
            "nexus_id=123\nrepo_directory=Old\nmod=New\nversion=1\nfilename=New-123-1.zip\n")
        self.commit("display name already matches the new directory")
        self.execute()
        self.assertEqual(len(self.published), 1, self.logs)
        self.assertIn("mod=New\n", self.published[0]["hash"])

    # Scenario: A rename candidate reaches publication; the caller later restores its paths to base.
    # Purpose: Publication builds a detached commit and pushes it, never moving HEAD with git commit.
    def test_UnitT60_rename_publication_keeps_head(self):
        base, built = "a" * 40, "c" * 40
        paths = (self.target, "README.md", ".hash/legacy.hash", self.path, (MODS / "mod_load_order.txt").as_posix())
        changes = "\0".join([self.target + "/New.mod", self.path + "/Old.mod", "README.md", ".hash/legacy.hash", paths[4]])
        git = Mock(side_effect=lambda command, *args, **kwargs: changes if command == "diff" else "")
        pushed = []

        def push(git, branch, expected, ref):
            pushed.append(ref)
            raise RuntimeError("stop after push")

        with patch.object(pr, "commit_tree", return_value=built) as commit_tree, patch.object(pr, "push", side_effect=push):
            with self.assertRaisesRegex(RuntimeError, "stop after push"):
                pr.publish(git, Mock(), None, 123, "Rename", "<!-- mod-update-orchestrate:pr nexus_id=123 file_id=9001 -->",
                           "auto", [], base, paths, mod_staged=True, branch=pr.update_branch("Old", "2"),
                           rename_from=self.path)
        self.assertEqual(pushed, [built])
        self.assertEqual(commit_tree.call_args.args[1], base)
        self.assertFalse([item for item in git.call_args_list if "commit" in item.args])

    # Scenario: Given two registrations, when processed. Purpose: R3-1 unique ownership.
    def test_InterT20_duplicate_registration_blocks(self):
        (self.root / ".hash/other.hash").write_text("nexus_id=123\nrepo_directory=Old\n")
        self.commit("duplicate")
        self.blocked()

    # Scenario: Given missing OLD directory, when processed. Purpose: R3-1 existence.
    def test_InterT21_missing_old_blocks(self):
        self.git("rm", "-r", "--", self.path)
        self.commit("missing")
        self.blocked()

    # Scenario: Given two entries, when processed. Purpose: R3-2 unique entry.
    def test_InterT22_multiple_entries_block(self):
        self.archive_files["New/extra.mod"] = self.entry("New")
        self.blocked()

    # Scenario: Given unsafe D, when processed. Purpose: R3-2 safety.
    def test_InterT23_unsafe_directory_blocks(self):
        self.archive_files = {k.replace("New", ".hidden"): v.replace(b"New", b".hidden") for k, v in self.archive_files.items()}
        self.blocked()

    # Scenario: Given hash owner, when processed. Purpose: R3-3 hash collision.
    def test_InterT24_hash_collision_blocks(self):
        (self.root / ".hash/other.hash").write_text("nexus_id=456\nrepo_directory=nEw\n")
        self.commit("collision")
        self.blocked()

    # Scenario: Given occupied D, when processed. Purpose: R3-3 directory collision.
    def test_InterT25_mod_collision_blocks(self):
        path = self.root / MODS / "nEw/keep"
        path.parent.mkdir()
        path.write_bytes(b"keep")
        self.commit("collision")
        self.blocked()

    # Scenario: Given wrong id, when processed. Purpose: R3-4 id binding.
    def test_InterT26_wrong_id_blocks(self):
        self.archive_files["New/New.mod"] = self.entry("New").replace(b'new_mod("New"', b'new_mod("Other"')
        self.blocked()

    # Scenario: Given wrong path, when processed. Purpose: R3-4 all three paths bound.
    def test_InterT27_wrong_path_blocks(self):
        self.archive_files["New/New.mod"] = self.entry("New").replace(b'mod_data = "New/', b'mod_data = "Other/')
        self.blocked()

    # Scenario: Given absent token, when processed. Purpose: R3-7 lower bound.
    def test_InterT28_missing_token_blocks(self):
        self.order.write_bytes(b"Other\n")
        self.commit("no token")
        self.blocked()

    # Scenario: Given duplicate tokens, when processed. Purpose: R3-7 upper bound.
    def test_InterT29_duplicate_token_blocks(self):
        self.order.write_bytes(self.original_order + b"Old\n")
        self.commit("two tokens")
        self.blocked()

    # Scenario: Given deleted OLD key, when processed. Purpose: R3-11 droppedKeys fail closed.
    def test_InterT30_dropped_key_blocks_with_receipt(self):
        self.archive_files["New/scripts/mods/New/New_localization.lua"] = b'return { added = { en = "Added" } }\n'
        self.blocked()
        line = next(line for line in self.logs if line.startswith("renameRoute: "))
        self.assertEqual(json.loads(line.split(": ", 1)[1])["droppedKeys"], ["stable"])

    # Scenario: Given OLD left behind, when validating. Purpose: R3-10 no simultaneous trees.
    def test_InterT31_both_trees_block(self):
        self.blocked(tamper="both")

    # Scenario: Given changed description, when validating. Purpose: R3-7/Q2 exact remaining bytes.
    def test_InterT32_description_tamper_blocks(self):
        self.blocked(tamper="description")

    # Scenario: Given changed link, when validating. Purpose: Q2 link preservation.
    def test_InterT33_link_tamper_blocks(self):
        self.blocked(tamper="link")

    # Scenario: Given changed OLD value, when applying. Purpose: R3-6 unchanged translation.
    def test_InterT34_changed_translation_blocks(self):
        self.blocked(applied=APPLIED.replace("穩定".encode(), "變更".encode()))

    # Scenario: Given ambiguous localization, when resolving. Purpose: R3-5 unique static files.
    def test_InterT35_ambiguous_localization_blocks(self):
        self.archive_files["New/extra_localization.lua"] = NEW
        self.blocked()

    # Scenario: Given changed activation, when validating. Purpose: Q3 token only.
    def test_InterT36_activation_tamper_blocks(self):
        self.blocked(tamper="order")

    # Scenario: Given unrelated write, when validating. Purpose: R3-7 exact Git scope.
    def test_InterT37_outside_change_blocks(self):
        self.blocked(tamper="outside")

    # Scenario: Given rejected lint, when processed. Purpose: R3-9 keep existing gates.
    def test_InterT38_lint_failure_blocks(self):
        with self.assertRaisesRegex(ValueError, "lint rejected"):
            self.execute(fail_lint=True)
        self.assertFalse(self.published)

    # Scenario: Given override owner, when processed. Purpose: R3-3 override collision.
    def test_InterT39_override_collision_blocks(self):
        path = self.root / ".github/mod-update-watch/overrides.json"
        path.parent.mkdir(parents=True)
        path.write_text(json.dumps({"schemaVersion": 1, "directories": {"456": "new"}, "ignore": []}))
        self.commit("owner")
        self.blocked()

    # Scenario: Given README owner, when processed. Purpose: R3-3 heading collision.
    def test_InterT40_readme_collision_blocks(self):
        self.readme.write_bytes(self.original + b"\r\n" + ENTRY.replace("Retired", "New").replace("/123)", "/456)").encode())
        self.commit("owner")
        self.blocked()


    # Scenario: Given OLD has a distinct DMF id, when renamed. Purpose: record actual modIdFrom without extra OLD restrictions.
    def test_InterT41_old_id_is_receipted(self):
        path = self.root / self.path / "Old.mod"
        path.write_bytes(self.entry("Old").replace(b'new_mod("Old"', b'new_mod("LegacyID"'))
        self.commit("legacy id")
        self.execute()
        self.assertEqual(len(self.published), 1, self.logs)
        proof = json.loads(self.published[0]["body"].split("renameRoute: ")[1].split("\n")[0])
        self.assertEqual(proof["modIdFrom"], "LegacyID")

    # Scenario: Given an unrelated unmapped hash, when renamed. Purpose: scope R3-1 ownership to the target Nexus.
    def test_InterT42_unrelated_unmapped_does_not_block(self):
        (self.root / ".hash/unrelated.hash").write_text("nexus_id=456\nrepo_directory=Missing\n")
        self.commit("unrelated")
        self.execute()
        self.assertEqual(len(self.published), 1, self.logs)

    # Scenario: Given missing OLD localization, when resolved. Purpose: R3-5 both trees must have localization.
    def test_InterT43_missing_old_localization_blocks(self):
        (self.root / self.path / "scripts/mods/Old/Old_localization.lua").unlink()
        self.commit("no old localization")
        self.blocked()

    # Scenario: Given missing NEW localization, when resolved. Purpose: R3-5 before Skill invocation.
    def test_InterT44_missing_new_localization_blocks(self):
        del self.archive_files["New/scripts/mods/New/New_localization.lua"]
        self.blocked()

    # Scenario: Given commented fake declaration and a valid declaration, when parsed. Purpose: bind executable declaration only.
    def test_InterT45_comment_declaration_is_ignored(self):
        self.archive_files["New/New.mod"] = b'-- new_mod("Wrong", {})\n' + self.entry("New")
        self.execute()
        self.assertEqual(len(self.published), 1, self.logs)

    # Scenario: Given Apply removed a protected field, when validating. Purpose: R3-6 protects values as well as keys.
    def test_InterT46_missing_applied_translation_blocks(self):
        self.blocked(applied=NEW)

    # Scenario: Given NEW retains a deleted untranslated OLD key, when renamed. Purpose: only translated keys require droppedKeys.
    def test_InterT47_untranslated_old_deletion_is_allowed(self):
        path = self.root / self.path / "scripts/mods/Old/Old_localization.lua"
        path.write_bytes(OLD.replace(b"return {", b'return { obsolete = { en = "Old" },', 1))
        self.commit("untranslated old")
        self.execute()
        self.assertEqual(len(self.published), 1, self.logs)

    # Scenario: Given OLD is a junction, when renamed. Purpose: never recursively remove a different resolved tree.
    def test_InterT48_old_junction_blocks(self):
        original = Path.is_junction
        old = self.root / self.path
        with patch.object(Path, "is_junction", lambda path: path == old or original(path)):
            self.blocked()
        self.assertTrue(old.exists())


class RenameRecordTests(unittest.TestCase):
    # Scenario: Given enabled/disabled tokens and mixed EOL, when renamed. Purpose: Q3 preserves every byte outside the token.
    def test_UnitT10_order_preserves_activation_and_comments(self):
        for prefix in (b"", b"--", b"  --  ", b"\xef\xbb\xbf--"):
            with self.subTest(prefix=prefix):
                before = prefix + b"Old    -- OK \r\nOldish\n-- comment Old\n"
                self.assertEqual(p.rename.order(before, "Old", "New"), prefix + b"New    -- OK \r\nOldish\n-- comment Old\n")

    # Scenario: Given trailing query in a title link, when updating. Purpose: Q2 keeps exact URL and escapes only the display name.
    def test_UnitT20_readme_preserves_link_and_mixed_eol(self):
        before = ("\ufeff# Active\r\n" + ENTRY.replace("/123)", "/123?tab=files#x)") + "footer\n").encode()
        values = {"nexus_last_updated": "2026-12-01T00:00:00Z", "version": "2", "filename": "new.zip", "downloaded": "2026-12-02"}
        after = p.rename.readme(before, 123, values, "New [Official]")
        self.assertIn(b"[New &#91;Official&#93;](https://www.nexusmods.com/warhammer40kdarktide/mods/123?tab=files#x)\r\n", after)
        self.assertTrue(after.startswith(b"\xef\xbb\xbf"))
        self.assertIn(b"    Keep description\r\n", after)
        self.assertTrue(after.endswith(b"footer\n"))

    # Scenario: Given missing official name, when updating. Purpose: Q2 must not substitute a guessed title.
    def test_UnitT30_missing_official_name_blocks(self):
        with self.assertRaises(p.TreeError):
            p.rename.readme(ENTRY.encode(), 123, {}, "")

    # Scenario: Given a path expression, duplicate field or traversal, when parsing. Purpose: R3-4 static path binding.
    def test_UnitT40_nonstatic_or_escaping_paths_block(self):
        original = RenameRouteTests.entry("New")
        variants = [original.replace(b'New/scripts/mods/New/data', b'New/scripts/mods/New/../data'),
                    original.replace(b'mod_data = "New/scripts/mods/New/data"', b'mod_data = "New/scripts/mods/New/data" .. suffix'),
                    original.replace(b'mod_data =', b'mod_data = "New/scripts/mods/New/other", mod_data =')]
        for source in variants:
            with self.subTest(source=source), self.assertRaises(p.TreeError):
                p.rename.mod_id(source, "New")

    # Scenario: Given a rename's admitted paths, when Gate validates publication scope. Purpose: R3-7 shared gate must keep non-rename paths closed.
    def test_UnitT50_publication_paths_are_precise(self):
        from scripts.mod_update_orchestrate.gate import validate_candidate_paths
        old, new = (MODS / "Old").as_posix(), (MODS / "New").as_posix()
        paths = [old + "/Old.mod", new + "/New.mod", "README.md", ".hash/legacy.hash", (MODS / "mod_load_order.txt").as_posix()]
        validate_candidate_paths(paths, new, ".hash/legacy.hash", rename_from=old)
        with self.assertRaises(p.TreeError):
            validate_candidate_paths(paths, new, ".hash/legacy.hash")
        with self.assertRaises(p.TreeError):
            validate_candidate_paths([old + "ish/file.lua"], new, ".hash/legacy.hash", rename_from=old)
