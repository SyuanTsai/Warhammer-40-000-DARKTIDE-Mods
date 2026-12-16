"""SYP-942: backfill the private zh-tw line of the AnotherScoreboard enemy loop into staged NEW.

On main, the localization file's loop over the allow-listed enemy registry carries one
private line that upstream never ships. Without it the pinned Skill cannot prove the
registry units and blocks. Before the Skill sees NEW, the orchestrator copies that line
from main's localization blob into the staged localization file, only when:

- main's file has exactly one top-level loop with a zh-tw line, and that loop has exactly
  one such line (the line is read from main's blob, never written in code);
- upstream has exactly one top-level loop with the same header, without any zh-tw line;
- upstream's loop equals main's loop minus that line, ignoring trailing whitespace only;
- after insertion the line occurs exactly once in the whole file.

Anything else is BLOCKED for a human; nothing is aligned or guessed.
"""

import hashlib
import re
from dataclasses import dataclass

_ZH_TW = b"zh-tw"
_LOOP_START = re.compile(rb"for\b[^\r\n]*\bdo[ \t]*\r?\n?\Z")
_LOOP_END = re.compile(rb"end[ \t]*\r?\n?\Z")

# Detail codes of the human block; the code itself is BACKFILL_BLOCK_CODE.
MAIN_LINE_MISSING = "main_line_missing"
UPSTREAM_HAS_ZH_TW = "upstream_has_zh_tw"
LOOP_SHAPE_DIFFERS = "loop_shape_differs"
REGISTRY_LOADER_MISSING = "registry_loader_missing"
LINE_NOT_UNIQUE = "line_not_unique"
BACKFILL_BLOCK_CODE = "enemy_registry_zh_tw_backfill_blocked"
BACKFILL_NOTE = "已回補私人行"


class BackfillBlocked(ValueError):
    def __init__(self, detail, message):
        self.detail = detail
        super().__init__(f"{detail}: {message}")


@dataclass(frozen=True)
class Backfill:
    """Evidence of one backfilled private line in the staged localization file."""

    path: str
    line: bytes
    main_blob: str
    line_number: int
    upstream_sha256: str
    backfilled_sha256: str

    def record(self):
        return {
            "schemaVersion": 1,
            "path": self.path,
            "mainBlob": self.main_blob,
            "lineNumber": self.line_number,
            "lineSha256": hashlib.sha256(self.line).hexdigest(),
            "upstreamSha256": self.upstream_sha256,
            "backfilledSha256": self.backfilled_sha256,
        }

    def note(self):
        return (f"{BACKFILL_NOTE}：第 {self.line_number} 行取自 main blob {self.main_blob}；"
                f"上游 SHA-256 {self.upstream_sha256}；回補後 SHA-256 {self.backfilled_sha256}")


def _lines(data):
    return re.findall(rb"[^\n]*\n|[^\n]+\Z", data)


def _content(line):
    """The line without its terminator."""
    if line.endswith(b"\n"):
        line = line[:-1]
    return line[:-1] if line.endswith(b"\r") else line


def _shape(line):
    """Trailing whitespace (and the terminator) is the only difference the shape check ignores."""
    return line.rstrip()


def _loops(lines):
    """Top-level `for ... do` blocks closed by the next top-level `end`, as (start, stop) indexes."""
    blocks, start = [], None
    for index, line in enumerate(lines):
        if start is None and _LOOP_START.match(line):
            start = index
        elif start is not None and _LOOP_END.match(line):
            blocks.append((start, index + 1))
            start = None
    return blocks


def occurrences(data, line):
    return sum(_content(item) == line for item in _lines(data))


def _main_private_line(lines):
    """Return (loop start, loop stop, line index) of main's single private zh-tw loop line."""
    loops = [(start, stop) for start, stop in _loops(lines)
             if any(_ZH_TW in line for line in lines[start:stop])]
    if len(loops) != 1:
        raise BackfillBlocked(MAIN_LINE_MISSING, f"main has {len(loops)} top-level loops with a zh-tw line")
    start, stop = loops[0]
    private = [index for index in range(start, stop) if _ZH_TW in lines[index]]
    if len(private) != 1 or not start < private[0] < stop - 1:
        raise BackfillBlocked(MAIN_LINE_MISSING, f"main's loop has {len(private)} zh-tw lines")
    return start, stop, private[0]


def backfill_private_line(upstream, main, main_blob, path, registry_module):
    """Return (staged NEW bytes, Backfill) or raise BackfillBlocked; inputs are never changed."""
    if not isinstance(main, bytes) or not main_blob:
        raise BackfillBlocked(MAIN_LINE_MISSING, "main has no localization blob")
    main_lines = _lines(main)
    start, stop, private = _main_private_line(main_lines)
    line = _content(main_lines[private])
    if occurrences(main, line) != 1:
        raise BackfillBlocked(LINE_NOT_UNIQUE, "the private line is not unique in main")
    if registry_module not in main or registry_module not in upstream:
        raise BackfillBlocked(REGISTRY_LOADER_MISSING, "main or upstream does not load the enemy registry")
    upstream_lines = _lines(upstream)
    header = _shape(main_lines[start])
    loops = [(first, last) for first, last in _loops(upstream_lines) if _shape(upstream_lines[first]) == header]
    if len(loops) != 1:
        raise BackfillBlocked(LOOP_SHAPE_DIFFERS, f"upstream has {len(loops)} loops with main's loop header")
    first, last = loops[0]
    if any(_ZH_TW in item for item in upstream_lines[first:last]):
        raise BackfillBlocked(UPSTREAM_HAS_ZH_TW, "upstream's loop already has a zh-tw line")
    expected = [_shape(item) for index, item in enumerate(main_lines[start:stop], start) if index != private]
    if [_shape(item) for item in upstream_lines[first:last]] != expected:
        raise BackfillBlocked(LOOP_SHAPE_DIFFERS, "upstream's loop differs from main's loop without the line")
    # Fixed anchor: the same offset inside the loop as on main, after the line before it.
    anchor = first + (private - start)
    newline = b"\r\n" if upstream_lines[anchor - 1].endswith(b"\r\n") else b"\n"
    result = b"".join(upstream_lines[:anchor]) + line + newline + b"".join(upstream_lines[anchor:])
    if occurrences(result, line) != 1:
        raise BackfillBlocked(LINE_NOT_UNIQUE, "the private line would not occur exactly once")
    return result, Backfill(path, line, main_blob, anchor + 1,
                            hashlib.sha256(upstream).hexdigest(), hashlib.sha256(result).hexdigest())


def verify_backfilled(backfill, data, label):
    """Fail unless `data` still carries the backfilled line exactly once."""
    if not isinstance(backfill, Backfill):
        raise ValueError(f"zh-tw backfill: {label} has no backfill evidence")
    if not isinstance(data, bytes) or occurrences(data, backfill.line) != 1:
        raise ValueError(f"zh-tw backfill: {label} does not carry the backfilled line exactly once")
