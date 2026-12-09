import contextlib
import io
import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from scripts.test_env import resolve_luajit
from scripts.localization_lint.__main__ import main
from scripts.localization_lint.skill_classification import (
    SKILL_SHA, assert_classifications_match_requests, localized_source_keys_by_path,
    read_skill_classifications, read_skill_requests, write_skill_requests,
)


MOD = "Warhammer 40,000 DARKTIDE/mods/Example Mod"
PATH = f"{MOD}/Example_localization.lua"
KEY = 'return["requested"]'
PR_BASE = "1" * 40
BASE = "2" * 40
HEAD = "3" * 40


def classification_record(**overrides):
    value = {
        "path": PATH,
        "modRelativePath": MOD,
        "key": KEY,
        "changeType": "localized_source",
        "action": "NONE",
        "status": "ready",
        "blockersCount": 0,
        "coverageAssurance": "document-proof-v2",
        "prBaseOid": PR_BASE,
        "baseOid": BASE,
        "headOid": HEAD,
    }
    value.update(overrides)
    return value


def classification_document(records=None, **overrides):
    value = {
        "schemaVersion": 1,
        "skillOid": SKILL_SHA,
        "prBaseOid": PR_BASE,
        "baseOid": BASE,
        "headOid": HEAD,
        "classifications": [classification_record()] if records is None else records,
    }
    value.update(overrides)
    return value


requires_luajit = unittest.skipIf(
    resolve_luajit() is None and os.environ.get("DARKTIDE_ALLOW_NO_LUAJIT") == "1"
    and os.environ.get("GITHUB_ACTIONS") != "true",
    "已明確允許缺少 LuaJIT（DARKTIDE_ALLOW_NO_LUAJIT=1）",
)


class SkillClassificationContractTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.path = Path(self.temporary.name, "classification.json")
        self.requests = [{"path": PATH, "modRelativePath": MOD, "key": KEY}]

    def read(self, document=None, raw=None, **expected):
        if raw is not None:
            self.path.write_text(raw, encoding="utf-8")
        else:
            self.path.write_text(json.dumps(document or classification_document()), encoding="utf-8")
        return read_skill_classifications(
            self.path, pr_base_oid=expected.get("pr_base_oid", PR_BASE),
            base_oid=expected.get("base_oid", BASE), head_oid=expected.get("head_oid", HEAD))

    def test_UnitT01_only_exact_localized_source_none_classifications_are_selected(self):
        document = classification_document([
            classification_record(),
            classification_record(key='return["translated"]', changeType="source_and_translation_changed",
                                 action="AI_REQUIRED"),
        ])
        result = self.read(document)
        self.assertEqual(localized_source_keys_by_path(result), {PATH: {KEY}})
        assert_classifications_match_requests(
            [*self.requests, {"path": PATH, "modRelativePath": MOD, "key": 'return["translated"]'}], result)

    def test_UnitT02_empty_request_file_is_valid_and_explicit(self):
        request_path = Path(self.temporary.name, "requests.json")
        write_skill_requests(request_path, [])
        self.assertEqual(read_skill_requests(request_path), [])

    def test_UnitT03_invalid_json_fails_closed(self):
        with self.assertRaisesRegex(ValueError, "invalid Skill classification JSON"):
            self.read(raw="{")

    def test_UnitT04_unmatched_key_fails_closed(self):
        result = self.read()
        with self.assertRaisesRegex(ValueError, "do not exactly match"):
            assert_classifications_match_requests(
                [{"path": PATH, "modRelativePath": MOD, "key": 'return["different"]'}], result)

    def test_UnitT05_duplicate_classification_fails_closed(self):
        record = classification_record()
        with self.assertRaisesRegex(ValueError, "duplicate path/key"):
            self.read(classification_document([record, dict(record)]))

    def test_UnitT06_wrong_pr_base_merge_base_or_head_fails_closed(self):
        cases = (
            ({"prBaseOid": "4" * 40}, {}),
            ({"baseOid": "4" * 40}, {}),
            ({"headOid": "4" * 40}, {}),
            ({}, {"pr_base_oid": "4" * 40}),
        )
        for record_update, expected in cases:
            with self.subTest(record_update=record_update, expected=expected):
                record = classification_record(**record_update)
                with self.assertRaises(ValueError):
                    self.read(classification_document([record]), **expected)

    def test_UnitT07_blocked_non_v2_and_wrong_skill_sha_fail_closed(self):
        cases = (
            (classification_record(status="blocked"), None),
            (classification_record(blockersCount=1), None),
            (classification_record(coverageAssurance="legacy-no-document-proof"), None),
            (classification_record(), {"skillOid": "4" * 40}),
        )
        for record, root_update in cases:
            with self.subTest(record=record, root_update=root_update):
                document = classification_document([record], **(root_update or {}))
                with self.assertRaises(ValueError):
                    self.read(document)


class SkillLintIntegrationTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.repo = Path(self.temporary.name)
        self.env = {**os.environ, "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull}
        self.git("init", "--quiet")
        self.git("config", "core.autocrlf", "false")
        self.git("config", "core.excludesFile", os.devnull)
        self.write('key = {en="Before"}')
        self.base = self.commit("base")

    def git(self, *args):
        return subprocess.check_output(["git", *args], cwd=self.repo, env=self.env).decode("utf-8").strip()

    def write(self, *entries):
        path = self.repo / PATH
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("return {\n" + ",\n".join(entries) + "\n}\n", encoding="utf-8")

    def commit(self, message):
        self.git("add", "--all")
        subprocess.run(["git", "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                        "commit", "--quiet", "-m", message], cwd=self.repo, env=self.env, check=True)
        return self.git("rev-parse", "HEAD")

    def call_main(self, arguments):
        previous = Path.cwd()
        try:
            os.chdir(self.repo)
            with patch.dict(os.environ, self.env), contextlib.redirect_stderr(io.StringIO()):
                return main(arguments)
        finally:
            os.chdir(previous)

    # Scenario: Lint classifies actual Lua changes on a local host.
    # Purpose: Exercise runtime validation unless the explicit missing-tool opt-out applies.
    @requires_luajit
    def test_InterT01_precheck_requests_only_missing_translation_and_defers_only_that_error(self):
        self.write(
            'missing = {en="Updated"}',
            'blank = {en="Blank", ["zh-tw"]=" "}',
            'bad_type = {en="Type", ["zh-tw"]=42}',
        )
        head = self.commit("mixed diagnostics")
        output = Path(self.temporary.name, "requests.json")
        status = self.call_main(["--diff", self.base, head, "--skill-request-out", str(output)])
        self.assertEqual(status, 1, "non-missing diagnostics must still fail precheck")
        request_data = json.loads(output.read_text(encoding="utf-8"))
        self.assertEqual(request_data["requests"], [{"path": PATH, "modRelativePath": MOD, "key": KEY.replace("requested", "missing")}])

    # Scenario: Lint classifies actual Lua changes on a local host.
    # Purpose: Exercise runtime validation unless the explicit missing-tool opt-out applies.
    @requires_luajit
    def test_InterT02_manual_translation_change_has_no_skill_request(self):
        self.write('key = {en="Before", ["zh-tw"]="人工翻譯"}')
        head = self.commit("manual translation")
        output = Path(self.temporary.name, "requests.json")
        status = self.call_main(["--diff", self.base, head, "--skill-request-out", str(output)])
        self.assertEqual(status, 0)
        self.assertEqual(json.loads(output.read_text(encoding="utf-8"))["requests"], [])

    # Scenario: Lint classifies actual Lua changes on a local host.
    # Purpose: Exercise runtime validation unless the explicit missing-tool opt-out applies.
    @requires_luajit
    def test_InterT03_exact_localized_source_none_request_can_be_exempted(self):
        self.write('requested = {en="Updated"}')
        head = self.commit("missing translation")
        record = classification_record(path=PATH, modRelativePath=MOD, key='return["requested"]',
                                       prBaseOid=self.base, baseOid=self.base, headOid=head)
        document = classification_document([record], prBaseOid=self.base, baseOid=self.base, headOid=head)
        classification_path = Path(self.temporary.name, "classification.json")
        classification_path.write_text(json.dumps(document), encoding="utf-8")
        status = self.call_main(["--diff", self.base, head, "--skill-classifications", str(classification_path)])
        self.assertEqual(status, 0)

    def test_InterT04_other_skill_classification_does_not_exempt_missing_translation(self):
        self.write('requested = {en="Updated"}')
        head = self.commit("missing translation")
        record = classification_record(changeType="source_and_translation_changed", action="AI_REQUIRED",
                                       prBaseOid=self.base, baseOid=self.base, headOid=head)
        document = classification_document([record], prBaseOid=self.base, baseOid=self.base, headOid=head)
        classification_path = Path(self.temporary.name, "classification.json")
        classification_path.write_text(json.dumps(document), encoding="utf-8")
        status = self.call_main(["--diff", self.base, head, "--skill-classifications", str(classification_path)])
        self.assertEqual(status, 1)

    def test_InterT05_deleted_old_zh_tw_still_fails_without_a_skill_request(self):
        self.write('key = {en="Before", ["zh-tw"]="舊翻譯"}')
        self.base = self.commit("translated base")
        self.write('key = {en="Before"}')
        head = self.commit("remove translation")
        output = Path(self.temporary.name, "requests.json")
        status = self.call_main(["--diff", self.base, head, "--skill-request-out", str(output)])
        self.assertEqual(status, 1)
        self.assertEqual(json.loads(output.read_text(encoding="utf-8"))["requests"], [])

    # Scenario: Lint classifies actual Lua changes on a local host.
    # Purpose: Exercise runtime validation unless the explicit missing-tool opt-out applies.
    @requires_luajit
    def test_InterT06_old_proxy_changed_to_literal_requests_skill_and_only_localized_source_none_exempts(self):
        self.write('requested = {en=TextUtils.localize_to_upper(loc_x)}')
        self.base = self.commit("proxy base")
        self.write('requested = {en="New literal"}')
        head = self.commit("literal without zh-tw")

        request_path = Path(self.temporary.name, "requests.json")
        precheck_status = self.call_main(
            ["--diff", self.base, head, "--skill-request-out", str(request_path)])
        self.assertEqual(precheck_status, 0)
        self.assertEqual(json.loads(request_path.read_text(encoding="utf-8"))["requests"], [
            {"path": PATH, "modRelativePath": MOD, "key": 'return["requested"]'}
        ])

        self.assertEqual(self.call_main(["--diff", self.base, head]), 1)

        for change_type, action, expected_status in (
            ("localized_source", "NONE", 0),
            ("source_and_translation_changed", "AI_REQUIRED", 1),
        ):
            with self.subTest(change_type=change_type, action=action):
                record = classification_record(
                    path=PATH, modRelativePath=MOD, key='return["requested"]',
                    changeType=change_type, action=action,
                    prBaseOid=self.base, baseOid=self.base, headOid=head)
                classification_path = Path(self.temporary.name, "classification.json")
                classification_path.write_text(
                    json.dumps(classification_document([record], prBaseOid=self.base,
                                                       baseOid=self.base, headOid=head)),
                    encoding="utf-8")
                status = self.call_main([
                    "--diff", self.base, head, "--skill-classifications", str(classification_path)])
                self.assertEqual(status, expected_status)

    def test_InterT07_no_localization_diff_writes_empty_requests_and_succeeds(self):
        trigger = self.repo / "scripts/localization_lint/changed.py"
        trigger.parent.mkdir(parents=True, exist_ok=True)
        trigger.write_text("# lint-only change\n", encoding="utf-8")
        head = self.commit("lint code change without localization change")
        output = Path(self.temporary.name, "requests.json")
        status = self.call_main(["--diff", self.base, head, "--skill-request-out", str(output)])

        self.assertEqual(status, 0)
        self.assertEqual(json.loads(output.read_text(encoding="utf-8")), {
            "schemaVersion": 1,
            "requests": [],
        })
        self.assertEqual(self.call_main(["--diff", self.base, head]), 0)

    # Scenario: Lint classifies actual Lua changes on a local host.
    # Purpose: Exercise runtime validation unless the explicit missing-tool opt-out applies.
    @requires_luajit
    def test_InterT08_new_english_proxy_is_requested_and_only_localized_source_none_exempts(self):
        self.write('key = {en="Before"}',
                   'localized_upper = {en=TextUtils.localize_to_upper("loc_x")}')
        head = self.commit("new localized source proxy without zh-tw")

        request_path = Path(self.temporary.name, "requests.json")
        precheck_status = self.call_main(
            ["--diff", self.base, head, "--skill-request-out", str(request_path)])
        self.assertEqual(precheck_status, 0)
        self.assertEqual(json.loads(request_path.read_text(encoding="utf-8"))["requests"], [{
            "path": PATH, "modRelativePath": MOD, "key": 'return["localized_upper"]'
        }])

        self.assertEqual(self.call_main(["--diff", self.base, head]), 1)

        for change_type, action, expected_status in (
            ("localized_source", "NONE", 0),
            ("source_and_translation_changed", "AI_REQUIRED", 1),
        ):
            with self.subTest(change_type=change_type, action=action):
                record = classification_record(
                    key='return["localized_upper"]', changeType=change_type, action=action,
                    prBaseOid=self.base, baseOid=self.base, headOid=head)
                classification_path = Path(self.temporary.name, "classification.json")
                classification_path.write_text(
                    json.dumps(classification_document(
                        [record], prBaseOid=self.base, baseOid=self.base, headOid=head)),
                    encoding="utf-8")
                status = self.call_main([
                    "--diff", self.base, head, "--skill-classifications", str(classification_path)])
                self.assertEqual(status, expected_status)


if __name__ == "__main__":
    unittest.main()
