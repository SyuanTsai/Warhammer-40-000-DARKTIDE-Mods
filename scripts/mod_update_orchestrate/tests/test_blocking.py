import json
import re
import tempfile
import unittest
from dataclasses import replace
from pathlib import Path
from unittest.mock import patch

from scripts.mod_update_orchestrate.blocking import (
    classify_workset_result, is_blocked_workset_result, is_ready_workset_result,
    headline, issue_markdown, summary_lines, workflow_command_text,
)
from scripts.mod_update_orchestrate.localization import (
    Localization, LocalizationBlocked, LocalizationError,
)
from scripts.mod_update_orchestrate.github import NOTE_CONTENT_LIMIT


FIXTURES = Path(__file__).parent / "fixtures" / "syp743"


def fixture(name):
    return json.loads((FIXTURES / name).read_text(encoding="utf-8-sig"))


class BlockingClassificationTests(unittest.TestCase):
    # Scenario: Four pinned-Skill blocked responses use legacy reason strings with varied shapes.
    # Purpose: Preserve every reason while extracting only evidence explicitly present in the response.
    def test_UnitT10_legacy_fixtures_are_technical_and_round_trip(self):
        cases = {
            "uptime-898-issue441.json": (("opaque_call_sequence_changed", "mod_description", None),),
            "loadout-monitor-160-issue445.json": (
                ("unsupported_generated_localization_call",
                 "generate_translation(my_lid.common,nil,nil,lid)", None),
                ("mixed_io_dofile_loader", None, "old"),
            ),
            "numeric-ui-14-issue313.json": (
                ("unsupported_generated_localization_key", "color_name", None),
                ("localization_accumulator_reference_unproven", "pairs(loc)doif", None),
                (None, None, "new"),
            ),
            "markers-447-issue448.json": (
                ("unsupported_generated_localization_key", '"proximity_"..key', None),
            ),
        }
        for name, expected in cases.items():
            with self.subTest(name=name):
                source = fixture(name)
                block = classify_workset_result(source)
                actual = {(reason.code, reason.subject, reason.stage) for reason in block.reasons}
                self.assertEqual(block.kind, "technical")
                self.assertIsNone(block.decision)
                self.assertEqual(block.raw_reason, source["reason"])
                self.assertEqual(block.blocked_count, source["counts"]["blocked"])
                self.assertEqual("; ".join(reason.text for reason in block.reasons), source["reason"])
                for item in expected:
                    if item == (None, None, "new"):
                        self.assertTrue(any(reason.stage == "new" for reason in block.reasons))
                    else:
                        self.assertIn(item, actual)

    # Scenario: A long legacy response is rendered for summary and Issue surfaces.
    # Purpose: Bound the summary while retaining the complete raw diagnostic without needs-human wording.
    def test_UnitT20_rendering_bounds_summary_and_keeps_raw_reason(self):
        source = fixture("markers-447-issue448.json")
        block = classify_workset_result(source)
        markdown = issue_markdown(block)
        self.assertIn(source["reason"], markdown)
        self.assertNotIn("needs-human", markdown)
        self.assertLessEqual(len(summary_lines(block)), 40)

    # Scenario: Contract v1 reports needs-human despite a conflicting legacy ready status.
    # Purpose: Give outcome precedence and retain only required structured decision evidence.
    def test_UnitT30_contract_human_outcome_and_evidence_are_rendered(self):
        block = classify_workset_result({
            "status": "ready", "blockingContract": "localization-blockers-v1",
            "outcome": "needs-human-decision",
            "blockers": [
                {"code": "ambiguous_owner", "detailCode": "two_candidates", "scope": "unit",
                 "side": "old-new", "key": "loc_key", "expression": None,
                 "stage": "unit-classification", "missingEvidence": "缺少擁有者",
                 "humanDecision": {"required": True, "decision": "選擇擁有者"}},
            ],
            "humanDecisions": [{"required": True, "decision": "確認候選"},
                               {"required": False, "decision": "不應出現"}],
        })
        self.assertEqual(block.kind, "human")
        self.assertEqual(block.decision, "確認候選；選擇擁有者")
        self.assertEqual(block.reasons[0].detail_code, "two_candidates")
        self.assertEqual(block.reasons[0].subject, "loc_key")
        for rendered in ("\n".join(summary_lines(block)), issue_markdown(block)):
            self.assertIn("缺少證據：缺少擁有者", rendered)
        self.assertIn("Skill 未提供 reason 字串", issue_markdown(block))

    # Scenario: Contract outcomes conflict with legacy status and decision fields.
    # Purpose: Route ready, technical, excluded, and unknown outcomes strictly by v1 semantics.
    def test_UnitT40_contract_outcome_precedes_legacy_status(self):
        base = {"blockingContract": "localization-blockers-v1", "blockers": [],
                "humanDecisions": [{"required": True, "decision": "人工"}]}
        ready = {**base, "status": "blocked", "outcome": "ready"}
        technical = {**base, "status": "ready", "outcome": "technical-block"}
        excluded = {**base, "status": "blocked", "outcome": "automation-excluded"}
        unknown = {**base, "status": "ready", "outcome": "future-outcome"}
        self.assertTrue(is_ready_workset_result(ready))
        self.assertFalse(is_blocked_workset_result(ready))
        self.assertTrue(is_blocked_workset_result(technical))
        self.assertEqual(classify_workset_result(technical).kind, "technical")
        self.assertFalse(is_blocked_workset_result(excluded))
        self.assertFalse(is_ready_workset_result(excluded))
        self.assertTrue(is_blocked_workset_result(unknown))
        self.assertIn("future-outcome", summary_lines(classify_workset_result(unknown))[0])

    # Scenario: A legacy blocked response omits its reason.
    # Purpose: Provide an explicit non-invented fallback and retain technical routing.
    def test_UnitT50_missing_reason_has_explicit_fallback(self):
        block = classify_workset_result({"status": "blocked"})
        self.assertEqual(block.kind, "technical")
        self.assertEqual(block.reasons[0].text, "Skill 未提供原因")
        self.assertIsNone(block.reasons[0].code)

    # Scenario: Staged legacy reasons do not match any supported code shape.
    # Purpose: Keep the unclassified remainder visible instead of rendering only old/new.
    def test_UnitT55_staged_unclassified_legacy_reason_keeps_detail(self):
        block = classify_workset_result({
            "status": "blocked", "reason": "old: Failed to parse Lua AST; new: Foo: Bar",
        })
        rendered = "\n".join(summary_lines(block))
        self.assertIn("old｜Failed to parse Lua AST", rendered)
        self.assertIn("new｜Foo: Bar", rendered)

    # Scenario: Skill fields contain workflow commands, controls, HTML, and percent escapes.
    # Purpose: Keep summaries and Markdown inert while allowing raw reason only inside its fenced block.
    def test_UnitT60_skill_text_is_sanitized_before_rendering(self):
        block = classify_workset_result({
            "blockingContract": "localization-blockers-v1", "outcome": "technical-block",
            "reason": "raw <script>\n::error::raw", "blockers": [{
                "code": "unsafe\n::error::code", "detailCode": "detail", "scope": "unit",
                "side": "new", "key": None,
                "expression": '"##[error]forged" .. key\n::error::x<script>',
                "stage": "scan", "missingEvidence": "line\r\n<script>", "humanDecision": None,
            }], "humanDecisions": [],
        })
        lines = summary_lines(block)
        self.assertFalse(any(line.startswith("::") for line in lines))
        self.assertNotIn("##[", "\n".join(lines))
        self.assertNotIn("<script>", "\n".join(lines))
        markdown = issue_markdown(block)
        outside_raw = markdown.split("<details><summary>Skill 原始 reason</summary>", 1)[0]
        self.assertNotIn("<script>", outside_raw)
        command = workflow_command_text("100%\r\n::error::x ##[error]forged")
        self.assertEqual(command, r"100%25 : :error: :x ##\x5berror]forged")

    # Scenario: A huge legacy reason and thousands of contract blockers exceed comment capacity.
    # Purpose: Keep the whole Issue comment bounded with explicit grouped/raw truncation.
    def test_UnitT70_issue_markdown_is_bounded_for_large_results(self):
        large_legacy = classify_workset_result({"status": "blocked", "reason": "x" * 50_000})
        blockers = [{"code": f"code_{index}", "detailCode": None, "scope": "unit", "side": "new",
                     "key": f"key_{index}", "expression": None, "stage": "scan",
                     "missingEvidence": "證據" * 20, "humanDecision": None}
                    for index in range(2_000)]
        large_contract = classify_workset_result({
            "blockingContract": "localization-blockers-v1", "outcome": "technical-block",
            "reason": "`" * 50_000, "blockers": blockers, "humanDecisions": [],
        })
        for block in (large_legacy, large_contract):
            with self.subTest(contract=block.outcome is not None):
                rendered = issue_markdown(block)
                self.assertLessEqual(len(rendered), 60_000)
                self.assertIn("技術驗證阻擋", rendered)
                self.assertTrue("略" in rendered or "截斷" in rendered)
        raw = issue_markdown(large_contract).split("<summary>Skill 原始 reason</summary>", 1)[1]
        fence = next(line for line in raw.splitlines() if set(line) == {"`"})
        content = raw.split(fence, 2)[1]
        longest = max((len(match.group()) for match in re.finditer(r"`+", content)), default=0)
        self.assertGreater(len(fence), longest)

    # Scenario: One code group has enough distinct blocker details to exceed the group budget.
    # Purpose: Retain its code and representative items rather than dropping the entire group.
    def test_UnitT75_large_single_group_keeps_representative_items(self):
        blockers = [{
            "code": "large_group", "detailCode": None, "scope": "unit", "side": "new",
            "key": f"key_{index}_" + "x" * 400, "expression": None, "stage": "scan",
            "missingEvidence": None, "humanDecision": None,
        } for index in range(100)]
        block = classify_workset_result({
            "blockingContract": "localization-blockers-v1", "outcome": "technical-block",
            "blockers": blockers, "humanDecisions": [],
        })
        rendered = issue_markdown(block)
        grouped = rendered.split("<details>", 1)[0]
        self.assertIn("large_group", grouped)
        self.assertIn("key_0_", grouped)
        self.assertIn("本組其餘", grouped)
        self.assertLessEqual(len(rendered), NOTE_CONTENT_LIMIT)

    # Scenario: A contract blocker identifies both a key and its generated expression.
    # Purpose: Preserve both locations in compact summary and Issue rendering.
    def test_UnitT80_key_and_expression_are_both_rendered(self):
        block = classify_workset_result({
            "blockingContract": "localization-blockers-v1", "outcome": "technical-block",
            "blockers": [{"code": "ambiguous", "detailCode": None, "scope": "unit", "side": "new",
                          "key": "loc_key", "expression": "make_key()", "stage": "scan",
                          "missingEvidence": "proof", "humanDecision": None}],
            "humanDecisions": [],
        })
        for rendered in ("\n".join(summary_lines(block)), issue_markdown(block)):
            self.assertIn("loc_key｜make_key()", rendered)

    # Scenario: Decision, key, and expression fields independently exceed the comment limit.
    # Purpose: Terminate deterministically, annotate truncation, and keep content under the note budget.
    def test_UnitT90_all_variable_sections_are_bounded(self):
        huge = "x" * 70_000
        block = classify_workset_result({
            "blockingContract": "localization-blockers-v1", "outcome": "needs-human-decision",
            "reason": huge, "blockers": [{
                "code": "ambiguous", "detailCode": None, "scope": "unit", "side": "new",
                "key": huge, "expression": huge, "stage": "scan", "missingEvidence": huge,
                "humanDecision": None,
            }], "humanDecisions": [{"required": True, "decision": huge}],
        })
        rendered = issue_markdown(block)
        self.assertLessEqual(len(rendered), 59_500)
        self.assertIn("截斷", rendered)
        self.assertIn("待人判斷", headline(block))

    # Scenario: A raw reason lands exactly on the comment budget or exceeds it by one character.
    # Purpose: Preserve an exactly fitting reason and truncate monotonically above the boundary.
    def test_UnitT95_raw_reason_budget_boundary_preserves_exact_fit(self):
        blockers = [{
            "code": f"code_{index}", "detailCode": None, "scope": "unit", "side": "new",
            "key": "k" * 120, "expression": None, "stage": "scan",
            "missingEvidence": "e" * 20, "humanDecision": None,
        } for index in range(100)]
        base = classify_workset_result({
            "blockingContract": "localization-blockers-v1", "outcome": "technical-block",
            "reason": "x", "blockers": blockers, "humanDecisions": [],
        })
        overhead = len(issue_markdown(base)) - 1
        raw_length = NOTE_CONTENT_LIMIT - overhead
        self.assertLessEqual(raw_length, 50_000)

        exact = issue_markdown(replace(base, raw_reason="x" * raw_length))
        self.assertEqual(len(exact), NOTE_CONTENT_LIMIT)
        self.assertNotIn("原始 reason 已截斷", exact)
        self.assertIn("x" * raw_length, exact)

        over = issue_markdown(replace(base, raw_reason="x" * (raw_length + 1)))
        self.assertLessEqual(len(over), NOTE_CONTENT_LIMIT)
        self.assertIn("原始 reason 已截斷", over)
        self.assertNotIn("x" * (raw_length + 1), over)


class LocalizationBlockingTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        root = Path(self.temp.name)
        self.loc = Localization(root, root / "run", root / "workspace", root / "skill",
                                "mods/Example", "a" * 40, "source", root / "cache")

    # Scenario: New-LocalizationWorkset returns a pinned blocked fixture.
    # Purpose: Raise the structured subtype before attempting to read a workset file.
    def test_UnitT10_generate_raises_localization_blocked(self):
        source = fixture("uptime-898-issue441.json")
        with patch.object(self.loc, "powershell", return_value=source):
            with self.assertRaises(LocalizationBlocked) as caught:
                self.loc.generate({"Example_localization.lua": b"return {}"})
        self.assertEqual(caught.exception.block.raw_reason, source["reason"])
        self.assertEqual(str(caught.exception), "unsupported-localization-layout：Skill 無法建立靜態工作集")
        self.assertEqual(headline(caught.exception.block), summary_lines(caught.exception.block)[0])

    # Scenario: New-LocalizationWorkset returns an unrelated failed status.
    # Purpose: Preserve the pre-existing generic LocalizationError contract byte-for-byte.
    def test_UnitT20_generate_failed_status_keeps_generic_error(self):
        with patch.object(self.loc, "powershell", return_value={"status": "failed"}):
            with self.assertRaisesRegex(
                    LocalizationError, "unsupported-localization-layout：Skill 無法建立靜態工作集") as caught:
                self.loc.generate({"Example_localization.lua": b"return {}"})
        self.assertNotIsInstance(caught.exception, LocalizationBlocked)

    # Scenario: The NEW tree has sibling Lua files, a locale sidecar, a non-Lua file and a nested file.
    # Purpose: Stage exactly the Lua files of the localization directory as inputs; never other paths.
    def test_UnitT15_generate_stages_localization_directory_lua_files(self):
        tree = {
            "scripts/mods/Example/Example_localization.lua": b"return {}",
            "scripts/mods/Example/Example_lookup.lua": b"return 1",
            "scripts/mods/Example/Example_localization_zh-tw.lua": b"return 2",
            "scripts/mods/Example/notes.txt": b"x",
            "scripts/mods/Example/nested/deep.lua": b"return 3",
            "scripts/Other.lua": b"return 4",
            "Example.mod": b"return 5",
        }
        with patch.object(self.loc, "powershell", return_value={"status": "failed"}):
            with self.assertRaises(LocalizationError):
                self.loc.generate(tree)
        staged = sorted(path.relative_to(self.loc.stage).as_posix() for path in self.loc.stage.rglob("*") if path.is_file())
        self.assertEqual(staged, ["scripts/mods/Example/Example_localization.lua",
                                  "scripts/mods/Example/Example_localization_zh-tw.lua",
                                  "scripts/mods/Example/Example_lookup.lua"])
        self.assertEqual((self.loc.stage / "scripts/mods/Example/Example_lookup.lua").read_bytes(), b"return 1")

    def _staged_for(self, localization, extra):
        tree = {"scripts/mods/Example/Example_localization.lua": localization, **extra}
        with patch.object(self.loc, "powershell", return_value={"status": "failed"}):
            with self.assertRaises(LocalizationError):
                self.loc.generate(tree)
        return sorted(path.relative_to(self.loc.stage).as_posix() for path in self.loc.stage.rglob("*") if path.is_file())

    # Scenario: The localization file io_dofiles Lua files in subdirectories; the sibling files there are not referenced.
    # Purpose: Stage a nested Lua file only when it is a literal io_dofile target of the localization file (Markers).
    def test_UnitT17_generate_stages_only_referenced_nested_lua(self):
        source = (b'local g = mod:io_dofile("Example/scripts/mods/Example/utils/gradient_text")\n'
                  b"local l = mod:io_dofile('Example/scripts/mods/Example/utils/deeper/leaf')\nreturn {}\n")
        staged = self._staged_for(source, {
            "scripts/mods/Example/utils/gradient_text.lua": b"return 1",
            "scripts/mods/Example/utils/deeper/leaf.lua": b"return 2",
            "scripts/mods/Example/utils/unreferenced.lua": b"return 3",
            "scripts/mods/Example/nested/deep.lua": b"return 4",
        })
        self.assertEqual(staged, ["scripts/mods/Example/Example_localization.lua",
                                  "scripts/mods/Example/utils/deeper/leaf.lua",
                                  "scripts/mods/Example/utils/gradient_text.lua"])
        self.assertEqual((self.loc.stage / "scripts/mods/Example/utils/gradient_text.lua").read_bytes(), b"return 1")

    # Scenario: Lua files live in sibling directories, above, or in a same-named prefix directory, and are referenced.
    # Purpose: Nested staging stays strictly below the localization directory; no other path is staged.
    def test_UnitT16_generate_stages_only_lua_below_localization_directory(self):
        source = b"\n".join(b'mod:io_dofile("Example/' + target + b'")' for target in (
            b"scripts/mods/Example/utils/gradient_text", b"scripts/mods/Example/utils/deeper/leaf",
            b"scripts/mods/ExampleOther/helper", b"scripts/mods/Other/helper", b"scripts/top")) + b"\nreturn {}\n"
        staged = self._staged_for(source, {
            "scripts/mods/Example/utils/gradient_text.lua": b"return 1",
            "scripts/mods/Example/utils/deeper/leaf.lua": b"return 2",
            "scripts/mods/Example/utils/notes.txt": b"x",
            "scripts/mods/ExampleOther/helper.lua": b"return 3",
            "scripts/mods/Other/helper.lua": b"return 4",
            "scripts/top.lua": b"return 5",
        })
        self.assertEqual(staged, ["scripts/mods/Example/Example_localization.lua",
                                  "scripts/mods/Example/utils/deeper/leaf.lua",
                                  "scripts/mods/Example/utils/gradient_text.lua"])

    # Scenario: A referenced target uses a ".." segment and a tree member with that exact path exists.
    # Purpose: Reject dot segments in io_dofile targets; nothing outside the validated path shape is staged.
    def test_UnitT18_generate_rejects_dot_dot_side_load_target(self):
        staged = self._staged_for(b'mod:io_dofile("Example/scripts/mods/Example/utils/../escape")\nreturn {}\n',
                                  {"scripts/mods/Example/utils/../escape.lua": b"return 1"})
        self.assertEqual(staged, ["scripts/mods/Example/Example_localization.lua"])

    # Scenario: A referenced target is an absolute path whose remainder names an existing nested file.
    # Purpose: Only targets rooted at this MOD are side loads; absolute paths are never staged.
    def test_UnitT19_generate_rejects_absolute_side_load_target(self):
        staged = self._staged_for(b'mod:io_dofile("/Example/scripts/mods/Example/utils/abs")\nreturn {}\n',
                                  {"scripts/mods/Example/utils/abs.lua": b"return 1"})
        self.assertEqual(staged, ["scripts/mods/Example/Example_localization.lua"])

    # Scenario: A referenced target is rooted at another MOD but its remainder names an existing nested file here.
    # Purpose: A target must resolve inside this MOD root before anything is staged.
    def test_UnitT21_generate_rejects_other_mod_side_load_target(self):
        staged = self._staged_for(b'mod:io_dofile("Other/scripts/mods/Example/utils/x")\nreturn {}\n',
                                  {"scripts/mods/Example/utils/x.lua": b"return 1"})
        self.assertEqual(staged, ["scripts/mods/Example/Example_localization.lua"])

    # Scenario: A referenced target lies below a same-name prefix directory (<Name>Other) deep enough to pass the depth rule.
    # Purpose: Directory containment compares whole segments, not a string prefix.
    def test_UnitT22_generate_rejects_prefix_directory_side_load_target(self):
        staged = self._staged_for(b'mod:io_dofile("Example/scripts/mods/ExampleOther/utils/helper")\nreturn {}\n',
                                  {"scripts/mods/ExampleOther/utils/helper.lua": b"return 1"})
        self.assertEqual(staged, ["scripts/mods/Example/Example_localization.lua"])

    # Scenario: A referenced target names the localization directory itself, and that path exists as a Lua file.
    # Purpose: Only paths strictly below the directory (at least one subdirectory and a file name) are staged.
    def test_UnitT23_generate_rejects_directory_itself_as_side_load_target(self):
        staged = self._staged_for(b'mod:io_dofile("Example/scripts/mods/Example")\nreturn {}\n',
                                  {"scripts/mods/Example.lua": b"return 1"})
        self.assertEqual(staged, ["scripts/mods/Example/Example_localization.lua"])

    # Scenario: The only mention of a nested file is a commented-out io_dofile call.
    # Purpose: Comments are not calls; like the Skill tokenizer, they never yield a side load.
    def test_UnitT24_generate_ignores_commented_io_dofile(self):
        staged = self._staged_for(b'-- mod:io_dofile("Example/scripts/mods/Example/utils/old")\nreturn {}\n',
                                  {"scripts/mods/Example/utils/old.lua": b"return 1"})
        self.assertEqual(staged, ["scripts/mods/Example/Example_localization.lua"])

    # Scenario: A nested file is io_dofiled through a receiver other than mod.
    # Purpose: Only mod:io_dofile(<one string literal>) yields a target, as in the Skill.
    def test_UnitT25_generate_ignores_non_mod_receiver(self):
        staged = self._staged_for(b'other:io_dofile("Example/scripts/mods/Example/utils/other")\nreturn {}\n',
                                  {"scripts/mods/Example/utils/other.lua": b"return 1"})
        self.assertEqual(staged, ["scripts/mods/Example/Example_localization.lua"])

    # Scenario: Valid Lua spells targets as a long string, with a comment inside the call, and with escapes.
    # Purpose: Every string form the Skill tokenizer decodes is staged, so no target is missed (no false block).
    def test_UnitT26_generate_stages_long_string_and_escaped_targets(self):
        source = (b'local a = mod:io_dofile([==[Example/scripts/mods/Example/utils/long]==])\n'
                  b'local b = mod:io_dofile(--[[why]] "Example/scripts/mods/Example/utils/com\\z\n     mented")\n'
                  b'local c = mod:io_dofile("Example/scripts/mods/Example/utils/\\x65sc\\97ped")\nreturn {}\n')
        staged = self._staged_for(source, {
            "scripts/mods/Example/utils/long.lua": b"return 1",
            "scripts/mods/Example/utils/commented.lua": b"return 2",
            "scripts/mods/Example/utils/escaped.lua": b"return 3",
        })
        self.assertEqual(staged, ["scripts/mods/Example/Example_localization.lua",
                                  "scripts/mods/Example/utils/commented.lua",
                                  "scripts/mods/Example/utils/escaped.lua",
                                  "scripts/mods/Example/utils/long.lua"])

    # Scenario: The localization file sits deeper than scripts/mods/<dir>/, where the Skill binds no side loads.
    # Purpose: Nested staging applies only to the localization location the Skill supports.
    def test_UnitT27_generate_stages_no_nested_file_for_unsupported_location(self):
        tree = {"scripts/mods/Example/sub/Example_localization.lua":
                b'mod:io_dofile("Example/scripts/mods/Example/sub/utils/x")\nreturn {}\n',
                "scripts/mods/Example/sub/utils/x.lua": b"return 1"}
        with patch.object(self.loc, "powershell", return_value={"status": "failed"}):
            with self.assertRaises(LocalizationError):
                self.loc.generate(tree)
        staged = sorted(path.relative_to(self.loc.stage).as_posix() for path in self.loc.stage.rglob("*") if path.is_file())
        self.assertEqual(staged, ["scripts/mods/Example/sub/Example_localization.lua"])

    # Scenario: The MOD directory name contains a dot, which the Skill rejects for side loads.
    # Purpose: Nested staging applies only to MOD names the Skill accepts.
    def test_UnitT28_generate_stages_no_nested_file_for_unsupported_mod_name(self):
        root = Path(self.temp.name)
        loc = Localization(root, root / "run2", root / "workspace", root / "skill",
                           "mods/Exa.mple", "a" * 40, "source", root / "cache")
        tree = {"scripts/mods/Exa/Exa_localization.lua": b'mod:io_dofile("Exa.mple/scripts/mods/Exa/utils/x")\nreturn {}\n',
                "scripts/mods/Exa/utils/x.lua": b"return 1"}
        with patch.object(loc, "powershell", return_value={"status": "failed"}):
            with self.assertRaises(LocalizationError):
                loc.generate(tree)
        staged = sorted(path.relative_to(loc.stage).as_posix() for path in loc.stage.rglob("*") if path.is_file())
        self.assertEqual(staged, ["scripts/mods/Exa/Exa_localization.lua"])

    # Scenario: A hexadecimal numeral ending in E is followed directly by a comment, then a real io_dofile call.
    # Purpose: A sign continues a 0x numeral only after p/P (as in the Skill), so the comment and the call lex correctly.
    def test_UnitT29_generate_lexes_hex_numeral_before_comment(self):
        source = (b"local colour = 0xFE-- it's a colour\n"
                  b'local g = mod:io_dofile("Example/scripts/mods/Example/utils/gradient_text")\nreturn {}\n')
        staged = self._staged_for(source, {"scripts/mods/Example/utils/gradient_text.lua": b"return 1"})
        self.assertEqual(staged, ["scripts/mods/Example/Example_localization.lua",
                                  "scripts/mods/Example/utils/gradient_text.lua"])

    # Scenario: An io_dofile target contains a backslash before a non-ASCII digit, which is not a Lua escape.
    # Purpose: The invalid escape yields no target and generation continues (no crash); nothing extra is staged.
    def test_UnitT31_generate_ignores_non_ascii_digit_escape(self):
        source = 'mod:io_dofile("Example/scripts/mods/Example/utils/x\\٣")\nreturn {}\n'.encode("utf-8")
        staged = self._staged_for(source, {"scripts/mods/Example/utils/x٣.lua": b"return 1"})
        self.assertEqual(staged, ["scripts/mods/Example/Example_localization.lua"])

    # Scenario: The receiver is a non-BMP identifier that ends in "mod" (one identifier for the Skill and LuaJIT).
    # Purpose: The tokenizer keeps the whole identifier, so it is not the mod receiver and nothing extra is staged.
    def test_UnitT32_generate_ignores_non_bmp_identifier_ending_in_mod(self):
        source = ('local \U00020000mod = mod\n'
                  '\U00020000mod:io_dofile("Example/scripts/mods/Example/utils/x")\nreturn {}\n').encode("utf-8")
        staged = self._staged_for(source, {"scripts/mods/Example/utils/x.lua": b"return 1"})
        self.assertEqual(staged, ["scripts/mods/Example/Example_localization.lua"])

    # Scenario: Contract technical and excluded outcomes conflict with legacy status.
    # Purpose: Raise LocalizationBlocked only for the contract-defined blocked outcome.
    def test_UnitT30_generate_uses_contract_outcome_precedence(self):
        technical = {"status": "ready", "blockingContract": "localization-blockers-v1",
                     "outcome": "technical-block", "blockers": [], "humanDecisions": []}
        with patch.object(self.loc, "powershell", return_value=technical):
            with self.assertRaises(LocalizationBlocked):
                self.loc.generate({"Example_localization.lua": b"return {}"})

        excluded = {"status": "blocked", "blockingContract": "localization-blockers-v1",
                    "outcome": "automation-excluded", "blockers": [], "humanDecisions": []}
        self.loc = Localization(Path(self.temp.name), Path(self.temp.name) / "run2",
                                Path(self.temp.name) / "workspace2", Path(self.temp.name) / "skill",
                                "mods/Example", "a" * 40, "source", Path(self.temp.name) / "cache2")
        with patch.object(self.loc, "powershell", return_value=excluded):
            with self.assertRaisesRegex(LocalizationError, "unsupported-localization-layout") as caught:
                self.loc.generate({"Example_localization.lua": b"return {}"})
        self.assertNotIsInstance(caught.exception, LocalizationBlocked)


if __name__ == "__main__":
    unittest.main()
