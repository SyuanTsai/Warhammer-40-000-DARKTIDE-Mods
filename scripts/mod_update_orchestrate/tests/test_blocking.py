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

    # Scenario: The NEW tree has sibling Lua files, a locale sidecar, a non-Lua file and a nested Lua file.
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
                                  "scripts/mods/Example/Example_lookup.lua",
                                  "scripts/mods/Example/nested/deep.lua"])
        self.assertEqual((self.loc.stage / "scripts/mods/Example/Example_lookup.lua").read_bytes(), b"return 1")
        self.assertEqual((self.loc.stage / "scripts/mods/Example/nested/deep.lua").read_bytes(), b"return 3")

    # Scenario: Lua files live in sibling directories, above, or in a same-named prefix directory of the localization directory.
    # Purpose: Nested staging stays strictly below the localization directory; no other path is staged.
    def test_UnitT16_generate_stages_only_lua_below_localization_directory(self):
        tree = {
            "scripts/mods/Example/Example_localization.lua": b"return {}",
            "scripts/mods/Example/utils/gradient_text.lua": b"return 1",
            "scripts/mods/Example/utils/deeper/leaf.lua": b"return 2",
            "scripts/mods/Example/utils/notes.txt": b"x",
            "scripts/mods/ExampleOther/helper.lua": b"return 3",
            "scripts/mods/Other/helper.lua": b"return 4",
            "scripts/top.lua": b"return 5",
        }
        with patch.object(self.loc, "powershell", return_value={"status": "failed"}):
            with self.assertRaises(LocalizationError):
                self.loc.generate(tree)
        staged = sorted(path.relative_to(self.loc.stage).as_posix() for path in self.loc.stage.rglob("*") if path.is_file())
        self.assertEqual(staged, ["scripts/mods/Example/Example_localization.lua",
                                  "scripts/mods/Example/utils/deeper/leaf.lua",
                                  "scripts/mods/Example/utils/gradient_text.lua"])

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
