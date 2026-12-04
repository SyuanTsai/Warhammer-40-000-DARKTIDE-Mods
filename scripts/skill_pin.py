"""Read and validate the MOD repository's pinned Skill revision."""

import argparse
import json
from pathlib import Path
import re


CONFIG_PATH = Path(__file__).resolve().parents[1] / "config/skill-pin.json"
SKILL_REPOSITORY = "SyuanTsai/Skill-Darktide-Translate"


def _unique_members(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate Skill pin field: {key}")
        result[key] = value
    return result


def load_skill_pin(path=None):
    """Return the configured repository and SHA, rejecting invalid pins."""
    pin = json.loads(Path(path if path is not None else CONFIG_PATH).read_text(encoding="utf-8"),
                     object_pairs_hook=_unique_members)
    if not isinstance(pin, dict) or pin.get("repository") != SKILL_REPOSITORY:
        raise ValueError("Skill pin repository does not match the expected repository")
    sha = pin.get("sha")
    if not isinstance(sha, str) or re.fullmatch(r"[0-9a-f]{40}", sha) is None:
        raise ValueError("Skill pin SHA must be 40 lowercase hexadecimal characters")
    return pin


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sha", action="store_true", help="print only the validated SHA")
    args = parser.parse_args()
    pin = load_skill_pin()
    if args.sha:
        print(pin["sha"])
    else:
        print(f"repository={pin['repository']}")
        print(f"sha={pin['sha']}")


if __name__ == "__main__":
    main()
