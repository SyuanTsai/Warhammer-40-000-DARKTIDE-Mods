"""Classify and render blocked New-LocalizationWorkset results."""

import json
import re
from collections import OrderedDict
from dataclasses import dataclass
from types import MappingProxyType
from typing import Literal

from .github import NOTE_CONTENT_LIMIT
from .report import cell


# Current legacy fields plus the Skill contract localization-blockers-v1.
SKILL_RETURN_FIELDS = MappingProxyType({
    "status": ("status",),
    "reason": ("reason",),
    "blocked_count": ("counts", "blocked"),
    "unit_count": ("unitCount",),
    "contract": ("blockingContract",),
    "outcome": ("outcome",),
    "blockers": ("blockers",),
    "blocker_code": ("code",),
    "blocker_detail_code": ("detailCode",),
    "blocker_scope": ("scope",),
    "blocker_side": ("side",),
    "blocker_key": ("key",),
    "blocker_expression": ("expression",),
    "blocker_stage": ("stage",),
    "blocker_missing_evidence": ("missingEvidence",),
    "blocker_human_decision": ("humanDecision",),
    "human_decisions": ("humanDecisions",),
    "decision_required": ("required",),
    "decision_text": ("decision",),
})

_CONTRACT = "localization-blockers-v1"
_READY = "ready"
_HUMAN = "needs-human-decision"
_EXCLUDED = "automation-excluded"
_GROUP_BUDGET = 18_000
_RAW_LIMIT = 50_000
_FIELD_LIMIT = 2_000
_SNAKE_CODE = re.compile(r"[a-z][a-z0-9_]*\Z")
_CODE_HINT = re.compile(
    r"(?:^unsupported_|^unproven_|^ambiguous_|^accumulator_|^document_|^generated_|^localization_|"
    r"^mixed_|^opaque_|^uncovered_|_unproven\Z|_changed\Z|_loader\Z|_fields\Z|_unit\Z)"
)
_CONTROLS = re.compile(r"[\x00-\x1f\x7f-\x9f]+")


@dataclass(frozen=True)
class Reason:
    code: str | None
    detail_code: str | None
    subject: str | None
    stage: str | None
    missing_evidence: str | None
    scope: str | None
    side: str | None
    key: str | None
    expression: str | None
    text: str


@dataclass(frozen=True)
class Block:
    kind: Literal["technical", "human"]
    reasons: tuple[Reason, ...]
    raw_reason: str
    decision: str | None
    blocked_count: int | None
    unit_count: int | None
    outcome: str | None = None


def _value(result, name):
    value = result
    for part in SKILL_RETURN_FIELDS[name]:
        if not isinstance(value, dict):
            return None
        value = value.get(part)
    return value


def _contract_outcome(result):
    outcome = _value(result, "outcome")
    if _value(result, "contract") == _CONTRACT and isinstance(outcome, str) and outcome:
        return outcome
    return None


def is_blocked_workset_result(result):
    if not isinstance(result, dict):
        return False
    if (outcome := _contract_outcome(result)) is not None:
        return outcome not in (_READY, _EXCLUDED)
    return _value(result, "status") == "blocked"


def is_ready_workset_result(result):
    if not isinstance(result, dict):
        return False
    if (outcome := _contract_outcome(result)) is not None:
        return outcome == _READY
    return _value(result, "status") == "ready"


def _optional_text(value):
    if isinstance(value, str):
        return value.strip() or None
    return None


def _count(result, name):
    value = _value(result, name)
    return value if isinstance(value, int) and not isinstance(value, bool) and value >= 0 else None


def _reason(code=None, detail_code=None, subject=None, stage=None, missing_evidence=None,
            scope=None, side=None, key=None, expression=None, text=""):
    return Reason(code, detail_code, subject, stage, missing_evidence, scope, side, key, expression, text)


def _legacy_reason(text):
    original = text
    stage = None
    for prefix in ("old: ", "new: "):
        if text.startswith(prefix):
            stage, text = prefix[:-2], text[len(prefix):]
            break

    left, separator, right = text.rpartition(": ")
    if separator and _SNAKE_CODE.fullmatch(right):
        if _SNAKE_CODE.fullmatch(left) and _CODE_HINT.search(left) and not _CODE_HINT.search(right):
            return _reason(code=left, subject=right, stage=stage, text=original)
        return _reason(code=right, subject=left or None, stage=stage, text=original)
    if _SNAKE_CODE.fullmatch(text):
        return _reason(code=text, stage=stage, text=original)
    left, separator, right = text.partition(": ")
    if separator and _SNAKE_CODE.fullmatch(left):
        return _reason(code=left, subject=right or None, stage=stage, text=original)
    return _reason(subject=text if stage else None, stage=stage, text=original)


def _required_decision(item):
    if not isinstance(item, dict) or _value(item, "decision_required") is not True:
        return None
    return _optional_text(_value(item, "decision_text"))


def _structured_reasons(result, outcome):
    reasons = []
    decisions = []
    human_decisions = _value(result, "human_decisions")
    if isinstance(human_decisions, list):
        decisions.extend(filter(None, (_required_decision(item) for item in human_decisions)))
    blockers = _value(result, "blockers")
    if isinstance(blockers, list):
        for blocker in blockers:
            if not isinstance(blocker, dict):
                continue
            key = _optional_text(_value(blocker, "blocker_key"))
            expression = _optional_text(_value(blocker, "blocker_expression"))
            decision = _required_decision(_value(blocker, "blocker_human_decision"))
            if decision:
                decisions.append(decision)
            reasons.append(_reason(
                code=_optional_text(_value(blocker, "blocker_code")),
                detail_code=_optional_text(_value(blocker, "blocker_detail_code")),
                subject=key or expression,
                stage=_optional_text(_value(blocker, "blocker_stage")),
                missing_evidence=_optional_text(_value(blocker, "blocker_missing_evidence")),
                scope=_optional_text(_value(blocker, "blocker_scope")),
                side=_optional_text(_value(blocker, "blocker_side")),
                key=key,
                expression=expression,
                text=json.dumps(blocker, ensure_ascii=False, sort_keys=True, separators=(",", ":")),
            ))
    if not reasons:
        reasons.append(_reason(text=f"outcome: {outcome}"))
    return tuple(reasons), "；".join(dict.fromkeys(decisions)) or None


def classify_workset_result(result: dict) -> Block:
    raw = _value(result, "reason")
    raw_reason = raw if isinstance(raw, str) else ""
    outcome = _contract_outcome(result)
    if outcome is not None:
        reasons, decisions = _structured_reasons(result, outcome)
        kind = "human" if outcome == _HUMAN else "technical"
        decision = decisions if kind == "human" else None
    else:
        reasons = tuple(_legacy_reason(item) for item in raw_reason.split("; ") if item)
        if not reasons:
            reasons = (_reason(text="Skill 未提供原因"),)
        decision, kind = None, "technical"
    return Block(kind, tuple(reasons), raw_reason, decision,
                 _count(result, "blocked_count"), _count(result, "unit_count"), outcome)


def _sanitize(value):
    cleaned = _CONTROLS.sub(" ", str(value))
    return " ".join(cleaned.split()).replace("##[", r"##\x5b")


def _bounded(value, label="內容", limit=_FIELD_LIMIT):
    value = _sanitize(value)
    if len(value) <= limit:
        return value
    return value[:limit] + f"…（{label}已截斷）"


def workflow_command_text(value):
    data = _sanitize(value).replace("::", ": :")
    return data.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def headline(block):
    if block.kind == "human":
        decision = _bounded(block.decision or "Skill 未提供判斷項目", "判斷內容")
        return f"待人判斷：{cell(decision)}"
    contract = f"outcome={cell(_bounded(block.outcome))}" if block.outcome is not None else "status=blocked"
    counts = ""
    if block.blocked_count is not None and block.unit_count is not None:
        counts = f"，阻擋 {block.blocked_count}／{block.unit_count} 項"
    return f"技術驗證阻擋（Skill New-LocalizationWorkset：{contract}{counts}）"


def _reason_code(reason):
    code = _bounded(reason.code or "未分類")
    if reason.detail_code:
        code += "/" + _bounded(reason.detail_code)
    return code


def _reason_detail(reason):
    if reason.scope is not None or reason.side is not None or reason.key is not None or reason.expression is not None:
        stage = _bounded(reason.stage or "unknown")
        if reason.scope:
            stage += f"（{_bounded(reason.scope)}）"
        targets = [_bounded(value) for value in (reason.key, reason.expression) if value]
        values = [stage, _bounded(reason.side or "-"), *(targets or ["-"])]
        if reason.missing_evidence:
            values.append(f"缺少證據：{_bounded(reason.missing_evidence, '證據內容')}")
        return "｜".join(values)
    values = []
    if reason.stage:
        values.append(_bounded(reason.stage))
    if reason.subject:
        values.append(_bounded(reason.subject))
    if reason.missing_evidence:
        values.append(f"缺少證據：{_bounded(reason.missing_evidence, '證據內容')}")
    if len(values) == 1 and reason.stage:
        fallback = reason.text
        prefix = f"{reason.stage}: "
        if fallback.startswith(prefix):
            fallback = fallback[len(prefix):]
        if fallback:
            values.append(_bounded(fallback))
    if not values and reason.code is None:
        values.append(_bounded(reason.text))
    return "｜".join(values)


def _groups(block):
    groups = OrderedDict()
    for reason in block.reasons:
        groups.setdefault(_reason_code(reason), []).append(reason)
    return groups


def summary_lines(block) -> list[str]:
    lines = [headline(block)]
    truncated = False
    for code, reasons in _groups(block).items():
        if len(lines) >= 38:
            truncated = True
            break
        descriptions = list(dict.fromkeys(filter(None, (_reason_detail(reason) for reason in reasons))))
        preview = [cell(value) for value in descriptions[:5]]
        suffix = "、".join(preview)
        if len(descriptions) > 5:
            suffix += "…"
            truncated = True
        lines.append(f"- {cell(code)}（{len(reasons)}）：{suffix}")
    if truncated:
        lines.append("- 原始原因見 Issue 留言")
    return lines


def _group_markdown(block):
    lines = []
    used = 0
    groups = list(_groups(block).items())
    omitted = 0
    for index, (code, reasons) in enumerate(groups):
        base = f"- {cell(code)}（{len(reasons)}）："
        if used + len(base) + 1 > _GROUP_BUDGET:
            omitted = sum(len(items) for _, items in groups[index:])
            break
        descriptions = list(dict.fromkeys(filter(None, (
            cell(_reason_detail(reason)) for reason in reasons
        ))))
        selected = []
        line = base
        for item_index, description in enumerate(descriptions):
            remaining = len(descriptions) - item_index - 1
            suffix = f"…（本組其餘 {remaining} 項略）" if remaining else ""
            candidate = base + "、".join([*selected, description]) + suffix
            if used + len(candidate) + 1 > _GROUP_BUDGET:
                break
            selected.append(description)
            line = candidate
        if descriptions and not selected:
            suffix = f"…（本組其餘 {len(descriptions)} 項略）"
            if used + len(base + suffix) + 1 <= _GROUP_BUDGET:
                line = base + suffix
        lines.append(line)
        used += len(line) + 1
    if omitted:
        lines.append(f"- …（其餘 {omitted} 項略，詳見 Actions 日誌）")
    return lines


def _raw_reason(block):
    if block.raw_reason:
        return block.raw_reason
    if block.outcome is not None:
        return "Skill 未提供 reason 字串"
    return "Skill 未提供原因"


def issue_markdown(block) -> str:
    prefix = "\n".join([headline(block), "", *_group_markdown(block), "",
                         "<details><summary>Skill 原始 reason</summary>", ""])
    source = _raw_reason(block)
    if len(source) <= _RAW_LIMIT:
        fence = "`" * max(3, max((len(match[0]) for match in re.finditer(r"`+", source)), default=0) + 1)
        rendered = f"{prefix}\n{fence}\n{source}\n{fence}\n\n</details>"
        if len(rendered) <= NOTE_CONTENT_LIMIT:
            return rendered
    high = min(len(source), _RAW_LIMIT)
    low, best = 0, None
    for _ in range(high.bit_length() + 1):
        size = (low + high) // 2
        raw = source[:size]
        truncated = True
        fence = "`" * max(3, max((len(match[0]) for match in re.finditer(r"`+", raw)), default=0) + 1)
        note = "\n\n原始 reason 已截斷以符合 60,000 字元限制。" if truncated else ""
        rendered = f"{prefix}\n{fence}\n{raw}\n{fence}{note}\n\n</details>"
        if len(rendered) <= NOTE_CONTENT_LIMIT:
            best = rendered
            low = size + 1
        else:
            high = size - 1
    if best is not None:
        return best
    return (prefix[:NOTE_CONTENT_LIMIT - 32]
            + "\n…（內容已截斷）\n</details>")
