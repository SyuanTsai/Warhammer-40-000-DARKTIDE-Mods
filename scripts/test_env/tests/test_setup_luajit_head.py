"""SYP-739: the setup-luajit HEAD check blocks a build from a source that is not the pinned commit."""

import os
import shutil
import subprocess
import tempfile
import textwrap
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
ACTION_DIRECTORY = ROOT / ".github" / "actions" / "setup-luajit"
ACTION = ACTION_DIRECTORY / "action.yml"
VERIFY_HEAD = ACTION_DIRECTORY / "verify-head.sh"
BASH = shutil.which("bash")
GIT = shutil.which("git")
MISSING_COMMIT = "0123456789abcdef0123456789abcdef01234567"

# Replaces `git -C <dir> checkout ...` with a checkout of SHIM_CHECKOUT_TARGET, simulating a
# substituted source; every other git command, including rev-parse, goes to the real git.
GIT_SHIM = """#!/usr/bin/env bash
if [ "$1" = "-C" ] && [ "$3" = "checkout" ] && [ -n "$SHIM_CHECKOUT_TARGET" ]; then
  exec "$REAL_GIT" -C "$2" checkout -q --detach "$SHIM_CHECKOUT_TARGET"
fi
exec "$REAL_GIT" "$@"
"""
# Stands in for the build: records that make ran.
MAKE_SHIM = """#!/usr/bin/env bash
: > "$MAKE_MARKER"
"""


def build_step_script():
    """Return the run block of the action's "Build pinned LuaJIT" step, as the runner executes it."""
    lines = ACTION.read_text(encoding="utf-8").splitlines()
    start = next(i for i, line in enumerate(lines) if line.strip() == "- name: Build pinned LuaJIT")
    run = next(i for i in range(start + 1, len(lines)) if lines[i].strip() == "run: |")
    indent = len(lines[run]) - len(lines[run].lstrip())
    block = []
    for line in lines[run + 1:]:
        if line.strip() and len(line) - len(line.lstrip()) <= indent:
            break
        block.append(line)
    return textwrap.dedent("\n".join(block)) + "\n"


class SetupLuaJitHeadCheckTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if BASH is None or GIT is None:
            if os.environ.get("GITHUB_ACTIONS") == "true":
                raise AssertionError("bash and git are required on GitHub Actions")
            raise unittest.SkipTest("bash or git is unavailable")

    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.upstream = self.root / "upstream"
        self.git("init", "-q", str(self.upstream))
        self.pin = self.commit("pinned")
        self.past_pin = self.commit("one commit past the pin")
        self.bin = self.root / "bin"
        self.bin.mkdir()
        for name, body in (("git", GIT_SHIM), ("make", MAKE_SHIM)):
            shim = self.bin / name
            shim.write_text(body, encoding="utf-8", newline="\n")
            shim.chmod(0o755)
        self.marker = self.root / "make-ran"

    def git(self, *args):
        return subprocess.run([GIT, *args], check=True, capture_output=True, text=True).stdout.strip()

    def commit(self, message):
        self.git("-C", str(self.upstream), "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                 "-c", "commit.gpgsign=false", "commit", "-q", "--allow-empty", "-m", message)
        return self.git("-C", str(self.upstream), "rev-parse", "HEAD")

    def environment(self, commit, source, checkout_target=None):
        env = dict(os.environ)
        env.update(LUAJIT_COMMIT=commit, LUAJIT_SOURCE=str(source), LUAJIT_REPOSITORY=str(self.upstream),
                   VERIFY_HEAD=str(VERIFY_HEAD), REAL_GIT=GIT, MAKE_MARKER=str(self.marker))
        env.pop("SHIM_CHECKOUT_TARGET", None)
        if checkout_target is not None:
            env["SHIM_CHECKOUT_TARGET"] = checkout_target
        env["PATH"] = str(self.bin) + os.pathsep + env.get("PATH", "")
        return env

    def run_verify_head(self, commit, checkout_target=None):
        """Run the real verify-head.sh against a clone of the fixture repository."""
        source = self.root / "direct-source"
        if not source.exists():
            self.git("clone", "-q", str(self.upstream), str(source))
        return subprocess.run([BASH, str(VERIFY_HEAD)], env=self.environment(commit, source, checkout_target),
                              capture_output=True, text=True), source

    def run_build_step(self, commit, checkout_target=None):
        """Run the action's build step with the shell GitHub uses for composite `shell: bash` steps."""
        source = self.root / "step-source"
        result = subprocess.run([BASH, "--noprofile", "--norc", "-eo", "pipefail", "-c", build_step_script()],
                                env=self.environment(commit, source, checkout_target), capture_output=True, text=True)
        return result, self.marker.exists()

    def test_UnitT739a_build_step_calls_verify_head_before_make(self):
        script = build_step_script().splitlines()
        self.assertEqual(script, [
            'git clone --filter=blob:none "$LUAJIT_REPOSITORY" "$LUAJIT_SOURCE"',
            'bash "$VERIFY_HEAD"',
            'make -C "$LUAJIT_SOURCE" -j',
        ])
        self.assertIn("VERIFY_HEAD: ${{ github.action_path }}/verify-head.sh", ACTION.read_text(encoding="utf-8"))

    def test_UnitT739b_head_equal_to_pin_passes_and_build_runs(self):
        result, source = self.run_verify_head(self.pin)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.git("-C", str(source), "rev-parse", "HEAD"), self.pin)
        step, make_ran = self.run_build_step(self.pin)
        self.assertEqual(step.returncode, 0, step.stderr)
        self.assertTrue(make_ran)

    def test_UnitT739c_head_one_commit_past_pin_blocks_before_make(self):
        result, source = self.run_verify_head(self.pin, checkout_target=self.past_pin)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.git("-C", str(source), "rev-parse", "HEAD"), self.past_pin)
        step, make_ran = self.run_build_step(self.pin, checkout_target=self.past_pin)
        self.assertNotEqual(step.returncode, 0)
        self.assertFalse(make_ran, "make must not run after a failed HEAD check")

    def test_UnitT739d_missing_pin_commit_blocks_before_make(self):
        result, _ = self.run_verify_head(MISSING_COMMIT)
        self.assertNotEqual(result.returncode, 0)
        step, make_ran = self.run_build_step(MISSING_COMMIT)
        self.assertNotEqual(step.returncode, 0)
        self.assertFalse(make_ran, "make must not run when the pinned commit does not exist")


if __name__ == "__main__":
    unittest.main()
