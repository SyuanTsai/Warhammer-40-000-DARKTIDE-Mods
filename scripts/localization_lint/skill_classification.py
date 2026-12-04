"""Strict JSON contracts for localized-source Skill classifications."""

import json
import os
import re
import tempfile
from pathlib import Path, PurePosixPath

from scripts.skill_pin import load_skill_pin


MOD_ROOT = "Warhammer 40,000 DARKTIDE/mods/"
REQUEST_FIELDS = {"path", "modRelativePath", "key"}
CLASSIFICATION_FIELDS = {
    "path", "modRelativePath", "key", "changeType", "action", "status", "blockersCount",
    "coverageAssurance", "prBaseOid", "baseOid", "headOid",
}
ROOT_FIELDS = {"schemaVersion", "skillOid", "prBaseOid", "baseOid", "headOid", "classifications"}
_OID = re.compile(r"[0-9a-f]{40}\Z")


def _skill_sha():
    if "SKILL_SHA" in globals():
        return globals()["SKILL_SHA"]
    return load_skill_pin()["sha"]


def __getattr__(name):
    if name == "SKILL_SHA":
        return _skill_sha()
    raise AttributeError(f"module {__name__!r} has no attribute {name!r}")


def _unique_json_members(pairs):
    value = {}
    for key, member in pairs:
        if key in value:
            raise ValueError(f"duplicate JSON member: {key}")
        value[key] = member
    return value


def mod_relative_path_for_lint_path(path):
    """Return the repository-relative MOD path for a localization path, or None."""
    if not isinstance(path, str) or not path.startswith(MOD_ROOT) or not path.endswith("_localization.lua"):
        return None
    suffix = path[len(MOD_ROOT):]
    mod_name, separator, remainder = suffix.partition("/")
    if (not separator or not mod_name or not remainder or "\\" in path or
            PurePosixPath(path).as_posix() != path or
            any(part in ("", ".", "..") for part in PurePosixPath(path).parts)):
        return None
    return MOD_ROOT + mod_name


def _validate_request(request):
    if not isinstance(request, dict) or set(request) != REQUEST_FIELDS:
        raise ValueError("each request must contain exactly path, modRelativePath, and key")
    path = request["path"]
    mod_path = request["modRelativePath"]
    key = request["key"]
    expected_mod_path = mod_relative_path_for_lint_path(path)
    if (not isinstance(key, str) or not key or not isinstance(mod_path, str) or
            expected_mod_path is None or expected_mod_path != mod_path):
        raise ValueError("request path, MOD path, or lint key is invalid")
    return path, mod_path, key


def read_skill_requests(path):
    """Read and validate the precheck request file."""
    try:
        data = json.loads(Path(path).read_text(encoding="utf-8-sig"), object_pairs_hook=_unique_json_members)
    except (OSError, UnicodeError, json.JSONDecodeError, ValueError) as error:
        raise ValueError(f"invalid Skill request JSON: {error}") from error
    if not isinstance(data, dict) or set(data) != {"schemaVersion", "requests"}:
        raise ValueError("Skill request JSON has an invalid shape")
    if type(data["schemaVersion"]) is not int or data["schemaVersion"] != 1 or not isinstance(data["requests"], list):
        raise ValueError("Skill request JSON has an unsupported schema")
    seen = set()
    for request in data["requests"]:
        identity = _validate_request(request)
        if identity in seen:
            raise ValueError("Skill request JSON contains a duplicate path/key")
        seen.add(identity)
    return data["requests"]


def write_skill_requests(path, requests):
    """Atomically write a schema-checked request file, including an empty list."""
    normalized = []
    seen = set()
    for request in requests:
        identity = _validate_request(request)
        if identity in seen:
            raise ValueError("duplicate Skill request path/key")
        seen.add(identity)
        normalized.append(dict(zip(("path", "modRelativePath", "key"), identity)))
    payload = json.dumps({"schemaVersion": 1, "requests": normalized}, ensure_ascii=False, indent=2) + "\n"
    output = Path(path)
    output.parent.mkdir(parents=True, exist_ok=True)
    temporary = None
    try:
        with tempfile.NamedTemporaryFile("w", encoding="utf-8", newline="\n", dir=output.parent,
                                         prefix=f".{output.name}.", suffix=".tmp", delete=False) as stream:
            temporary = Path(stream.name)
            stream.write(payload)
        os.replace(temporary, output)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)


def _require_oid(value, label):
    if not isinstance(value, str) or not _OID.fullmatch(value):
        raise ValueError(f"{label} must be a full 40-character commit OID")


def read_skill_classifications(path, *, pr_base_oid, base_oid, head_oid):
    """Read classifications and bind them to this exact PR and pinned Skill."""
    for label, value in (("PR base OID", pr_base_oid), ("merge-base OID", base_oid), ("PR head OID", head_oid)):
        _require_oid(value, label)
    try:
        data = json.loads(Path(path).read_text(encoding="utf-8-sig"), object_pairs_hook=_unique_json_members)
    except (OSError, UnicodeError, json.JSONDecodeError, ValueError) as error:
        raise ValueError(f"invalid Skill classification JSON: {error}") from error
    if not isinstance(data, dict) or set(data) != ROOT_FIELDS:
        raise ValueError("Skill classification JSON has an invalid shape")
    if type(data["schemaVersion"]) is not int or data["schemaVersion"] != 1:
        raise ValueError("Skill classification JSON has an unsupported schema")
    if data["skillOid"] != _skill_sha():
        raise ValueError("Skill classification was not produced by the pinned Skill commit")
    expected_oids = {"prBaseOid": pr_base_oid, "baseOid": base_oid, "headOid": head_oid}
    for field, expected in expected_oids.items():
        _require_oid(data[field], field)
        if data[field] != expected:
            raise ValueError(f"Skill classification {field} does not match this PR")
    if not isinstance(data["classifications"], list) or not data["classifications"]:
        raise ValueError("Skill classification JSON has no request classifications")

    seen = set()
    for item in data["classifications"]:
        if not isinstance(item, dict) or set(item) != CLASSIFICATION_FIELDS:
            raise ValueError("each classification has an invalid shape")
        identity = _validate_request({key: item[key] for key in REQUEST_FIELDS})
        if identity in seen:
            raise ValueError("Skill classification JSON contains a duplicate path/key")
        seen.add(identity)
        if not isinstance(item["changeType"], str) or not item["changeType"]:
            raise ValueError("classification changeType is invalid")
        if not isinstance(item["action"], str) or not item["action"]:
            raise ValueError("classification action is invalid")
        if item["status"] != "ready":
            raise ValueError("Skill workset is not ready")
        if type(item["blockersCount"]) is not int or item["blockersCount"] != 0:
            raise ValueError("Skill workset has blockers")
        if item["coverageAssurance"] != "document-proof-v2":
            raise ValueError("Skill workset does not provide document-proof-v2 coverage")
        for field, expected in expected_oids.items():
            _require_oid(item[field], field)
            if item[field] != expected:
                raise ValueError(f"classification {field} does not match this PR")
    return data


def assert_classifications_match_requests(requests, classifications):
    """Require an exact one-to-one match; extra or missing Skill keys fail closed."""
    expected = [_validate_request(request) for request in requests]
    actual = [
        _validate_request({key: item[key] for key in REQUEST_FIELDS})
        for item in classifications["classifications"]
    ]
    if len(expected) != len(set(expected)) or len(actual) != len(set(actual)) or set(expected) != set(actual):
        raise ValueError("Skill classifications do not exactly match the lint request keys")


def localized_source_keys_by_path(classifications):
    """Return only exact localized_source/NONE records for localization_lint."""
    keys = {}
    for item in classifications["classifications"]:
        if item["changeType"] == "localized_source" and item["action"] == "NONE":
            keys.setdefault(item["path"], set()).add(item["key"])
    return keys
