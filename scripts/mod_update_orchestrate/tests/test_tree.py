import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from scripts.mod_update_orchestrate.tree import TreeError, read_tree


class ReadTreeLinkMemberTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name) / "Example"
        (self.root / "scripts/mods/Example/utils").mkdir(parents=True)
        (self.root / "scripts/mods/Example/Example_localization.lua").write_bytes(b"return {}")
        self.member = self.root / "scripts/mods/Example/utils/gradient_text.lua"
        self.member.write_bytes(b"return 1")
        self.directory = self.member.parent

    def _flag(self, attribute, target):
        # Mark exactly one archive member as a link; Path methods are patched so the test needs no link privilege.
        original = getattr(Path, attribute)
        return patch.object(Path, attribute, lambda path, *args, **kwargs:
                            path == target or original(path, *args, **kwargs))

    # Scenario: The extracted MOD tree is a plain set of regular files.
    # Purpose: The positive baseline reads every member, so the link cases below fail only on the link.
    def test_UnitT10_read_tree_reads_regular_members(self):
        self.assertEqual(read_tree(self.root, include_localization=True), {
            "scripts/mods/Example/Example_localization.lua": b"return {}",
            "scripts/mods/Example/utils/gradient_text.lua": b"return 1",
        })

    # Scenario: One nested archive member (a potential io_dofile side load) is a symbolic link.
    # Purpose: Reject the whole tree before any member can be staged as a side load.
    def test_UnitT20_read_tree_rejects_symlink_member(self):
        with self._flag("is_symlink", self.member), self.assertRaisesRegex(TreeError, "MOD 樹含連結或接合點"):
            read_tree(self.root, include_localization=True)

    # Scenario: One nested archive directory (holding a potential side load) is a Windows junction.
    # Purpose: Reject the whole tree before any member can be staged as a side load; junctions are directories.
    def test_UnitT30_read_tree_rejects_junction_member(self):
        with self._flag("is_junction", self.directory), self.assertRaisesRegex(TreeError, "MOD 樹含連結或接合點"):
            read_tree(self.root, include_localization=True)


if __name__ == "__main__":
    unittest.main()
