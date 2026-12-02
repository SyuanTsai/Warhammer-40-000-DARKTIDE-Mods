"""Map Skill localization workset units to localization_lint keys."""

import json
import re
import sys


_LUA_IDENTIFIER = re.compile(r"[A-Za-z_][A-Za-z_0-9]*\Z")


def _unique_json_members(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate JSON member: {key}")
        result[key] = value
    return result


def lint_key_for_workset_unit(unit):
    """Map Skill's structured containerPath/key identity to localization_lint's emitted key."""
    if not isinstance(unit, dict):
        return None
    key = unit.get("key")
    container = unit.get("containerPath")
    if not isinstance(key, str) or not _LUA_IDENTIFIER.fullmatch(key) or not isinstance(container, str):
        return None
    if container == "$":
        prefix, parents = "return", ()
    elif container == "global":
        prefix, parents = "return[global]", ()
    elif container.startswith("$."):
        prefix, parents = "return", tuple(container[2:].split("."))
    elif container.startswith("global."):
        prefix, parents = "return[global]", tuple(container[7:].split("."))
    else:
        return None
    if any(not _LUA_IDENTIFIER.fullmatch(parent) for parent in parents):
        return None
    return prefix + "".join(f'["{part}"]' for part in (*parents, key))


def main():
    """Map a JSON array of workset units from stdin, preserving input order."""
    try:
        units = json.load(sys.stdin, object_pairs_hook=_unique_json_members)
        if not isinstance(units, list):
            raise ValueError("workset unit input must be a JSON array")
        result = [lint_key_for_workset_unit(unit) for unit in units]
    except (json.JSONDecodeError, ValueError) as error:
        print(f"invalid workset unit input: {error}", file=sys.stderr)
        return 1
    json.dump(result, sys.stdout, ensure_ascii=False, separators=(",", ":"))
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
