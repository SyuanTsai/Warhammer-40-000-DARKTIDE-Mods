"""Independent SYP-365 artifact and checkout audit (Python standard library only).

Never runs prove, verify, a model, or a product API. Snapshot conclusions cover
observed regular files at the recorded boundaries, not transient/external writes.
"""
import argparse
from decimal import Decimal
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import stat
import subprocess
import tempfile

CATEGORIES = ("skills", "weapons", "blessings", "terms")
TOP_FILES = ("ai-input.json", "input-provenance.json", "ai-output.json",
             "verify-report.json", "run-summary.json")
RUNNER_CASES = ("InterT10_D1", "InterT10_F1", "InterT10_O1")
BASELINE_HASH = "ab64997997204585726c00114ced6063594e30fb2fb67f591df856cf8b577710"
BASELINE_COUNT = 67
PHASES = ("initial", "dependencies", "offline", "drill", "formal", "audit", "post-audit")
SECTIONS = ("effect", "conditions", "calculation", "notes", "extra")
SHA_PATTERN = r"[0-9a-f]{40}"
ID_PATTERN = r"darktide:(skill|blessing):[a-z0-9_.:-]+"
DEFAULT_SOURCE_SHA = "ad34b052345c14e788a80d998c7796eb93de09da"


def require(condition, name):
    if not condition:
        raise ValueError(name)


def canonical(value):
    return json.dumps(value, sort_keys=True, ensure_ascii=False, separators=(",", ":"), allow_nan=False)


def digest(value):
    return hashlib.sha256(value).hexdigest()


def decode_json(text, exact_numbers=False):
    def pairs(entries):
        result = {}
        for key, value in entries:
            require(key not in result, "duplicate JSON key")
            result[key] = value
        return result
    return json.loads(text, object_pairs_hook=pairs,
                      parse_int=Decimal if exact_numbers else int,
                      parse_float=Decimal if exact_numbers else float,
                      parse_constant=lambda _: require(False, "non-finite JSON number"))


def read_json(path):
    return decode_json(Path(path).read_text(encoding="utf-8"))


def ecma_json(value):
    """The fixed source's canonical JSON spelling, without invoking its code.

    Hash input comes from canonical published bytes parsed with Decimal, so no
    binary64-to-decimal conversion is guessed. The loader checks byte-for-byte
    canonical roundtripping before trusting those numeric lexemes.
    """
    if value is None or type(value) is bool or isinstance(value, str):
        return json.dumps(value, ensure_ascii=False)
    if type(value) in (int, float) or isinstance(value, Decimal):
        number = value if isinstance(value, Decimal) else Decimal(str(value))
        require(number.is_finite(), "non-finite hash number")
        if not number:
            return "0"
        sign, digits, exponent = number.as_tuple()
        digits = "".join(str(d) for d in digits)
        while len(digits) > 1 and digits.endswith("0"):
            digits, exponent = digits[:-1], exponent + 1
        adjusted = len(digits) + exponent - 1
        if -6 <= adjusted < 21:
            point = len(digits) + exponent
            if point <= 0:
                text = "0." + "0" * -point + digits
            elif point >= len(digits):
                text = digits + "0" * (point - len(digits))
            else:
                text = digits[:point] + "." + digits[point:]
        else:
            text = digits[0] + ("." + digits[1:] if len(digits) > 1 else "")
            text += "e" + ("+" if adjusted >= 0 else "-") + str(abs(adjusted))
        return ("-" if sign else "") + text
    if isinstance(value, list):
        return "[" + ",".join(ecma_json(v) for v in value) + "]"
    require(isinstance(value, dict) and all(isinstance(k, str) for k in value), "hash JSON type")
    # Object.fromEntries(sorted UTF-16 keys) still enumerates array-index keys first.
    indexes = sorted((k for k in value if re.fullmatch(r"0|[1-9][0-9]*", k)
                      and len(k) <= 10 and int(k) < 4294967295), key=int)
    others = sorted(set(value) - set(indexes), key=lambda k: k.encode("utf-16-be", errors="surrogatepass"))
    return "{" + ",".join(ecma_json(k) + ":" + ecma_json(value[k]) for k in indexes + others) + "}"


def input_hash(category, item, locked_effect):
    """Reimplement contentHash + official-effect-v1 with both required final LFs."""
    material = {"category": category}
    for key in ("key", "name", "official", "values", "aliases"):
        if key in item:
            material[key] = item[key]
    if "codeRefs" in item.get("source", {}):
        material["codeRefs"] = {key: ref["sha256"] for key, ref in item["source"]["codeRefs"].items()}
    content_hash = digest((ecma_json(material) + "\n").encode("utf-8"))
    policy = dict(contentHash=content_hash, effectPolicy="official-effect-v1", lockedEffect=locked_effect)
    return digest((ecma_json(policy) + "\n").encode("utf-8"))


def published_data(source, expected_sha, category):
    """Read fixed Git objects and verify their on-disk published bytes verbatim."""
    require(re.fullmatch(SHA_PATTERN, expected_sha) is not None, "published Source SHA format")
    head = git_result(source, "rev-parse", "HEAD")
    require(head["exit"] == 0 and head["stdout"].strip() == expected_sha, "published Source SHA")
    def document(relative):
        actual = safe_file(source, relative).read_bytes()
        committed = subprocess.run(["git", "-C", str(source), "show", expected_sha + ":" + relative], capture_output=True)
        require(committed.returncode == 0 and actual == committed.stdout, "published bytes")
        exact = decode_json(actual.decode("utf-8"), exact_numbers=True)
        require((ecma_json(exact) + "\n").encode("utf-8") == actual, "published canonical bytes")
        return decode_json(actual.decode("utf-8")), exact
    current, _ = document("data/current.json")
    path = current["path"]
    require(current["gameVersion"] == "1.13.4" and isinstance(path, str)
            and PurePosixPath(path).parts[:1] == ("data",), "published version/path")
    file, exact = document(path + "/" + category + ".json")
    require(file["category"] == category and all(file[k] == current[k] for k in
            ("gameVersion", "schemaVersion", "sourceCommit", "textBatch")), "published metadata")
    status = git_result(source, "status", "--porcelain=v1", "--untracked-files=all")
    require(status["exit"] == 0 and status["stdout"] == "", "published Source dirty")
    return current, file, exact


def bind_published(input_value, provenance, current, file, exact, item_id):
    """Authenticate item text, numeric data and script provenance before other comparisons."""
    item = one_item(file, item_id)
    category = file["category"]
    require(item["explanation"].get("effectOrigin") == "official", "published official effect required")
    expected_item = {k: item[k] for k in ("id", "key", "name", "official", "values", "source") if k in item}
    prior = dict(gameVersion=current["gameVersion"], **{k: item[k] for k in
                 ("name", "official", "values", "explanation", "errata", "citations") if k in item})
    require(canonical(input_value["item"]) == canonical(expected_item), "published official/values/source")
    require(canonical(input_value["previous"]) == canonical(prior), "published previous")
    require(input_value.get("lockedEffect") == item["explanation"]["effect"]
            and "effectTask" not in input_value, "published lockedEffect")
    require(input_value.get("schemaVersion") == "1.0.0" and input_value.get("dataSchemaVersion") == file["schemaVersion"]
            and input_value.get("change") == "changed" and input_value.get("category") == category
            and input_value.get("id") == item_id
            and all(input_value.get(k) == current[k] for k in ("gameVersion", "sourceCommit", "textBatch")),
            "published input metadata")
    expected_hash = input_hash(category, one_item(exact, item_id), item["explanation"]["effect"])
    require(input_value["inputHash"] == expected_hash, "published inputHash")
    expected_provenance = dict(id=item_id, category=category, inputSource="published-data@1.13.4",
        publishedPath=current["path"] + "/" + category + ".json", simulatedPrevious=True,
        simulatedPreviousGameVersion="1.13.3", **{k: current[k] for k in ("gameVersion", "sourceCommit", "textBatch")})
    require(all(k in provenance and canonical(provenance[k]) == canonical(v) for k, v in expected_provenance.items()),
            "published provenance")
    return item, expected_hash


def optional_json(path):
    try:
        value = read_json(path)
        return value if isinstance(value, dict) else None
    except (OSError, ValueError, UnicodeError):
        return None


def write_json(path, value):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(canonical(value) + "\n", encoding="utf-8")


def nonnegative_integer(value):
    return type(value) is int and value >= 0


def drill_gate(summary, exit_code):
    require(exit_code == 0 and isinstance(summary, dict), "drill exit/summary")
    require(summary.get("status") == "passed" and summary.get("verifyResult") == "degraded"
            and summary.get("keptPrevious") is True and summary.get("apiCallsStatus") == "known"
            and type(summary.get("apiCalls")) is int and summary["apiCalls"] == 0, "drill gate")


def call_evidence(summary, outcome):
    if outcome == "skipped":
        return {"status": "known", "count": 0}
    if outcome in ("success", "failure") and isinstance(summary, dict):
        count = summary.get("apiCalls")
        if summary.get("apiCallsStatus") == "known" and type(count) is int and count in (0, 1):
            return {"status": "known", "count": count}
    return {"status": "unknown", "upperBound": 1}


def offline_cases(text, exit_code):
    require(exit_code == 0, "offline test exit")
    require(not re.search(r"^\s*not ok\b|^# fail [1-9]", text, re.M), "offline test failure")
    results = {}
    for case in RUNNER_CASES:
        lines = [line for line in text.splitlines()
                 if re.match(r"^\s*ok \d+ - " + case + r"\b", line)]
        require(len(lines) == 1 and not re.search(r"#\s*(SKIP|TODO)\b", lines[0], re.I),
                "offline required case " + case)
        results[case] = "passed"
    return results


def workflow_guard(text):
    """Conservative static guard for this one checked-in workflow, not a YAML parser."""
    for forbidden in ("SYNC_PAT", "WEB_HANDOFF_TOKEN", "NEXUS_API_KEY", "continue-on-error",
                      "git push", "gh ", "pull_request:", "schedule:", "contents: write"):
        require(forbidden not in text, "workflow forbidden " + forbidden)
    for token in ("workflow_dispatch:", "source_sha:", "skill_sha:", "item_id:",
                  "group: syp-365-runner-proof", "cancel-in-progress: false", "timeout-minutes: 15",
                  "python-version: '3.12'", "node-version: '24'", "--max-tokens 8192", "--timeout 300",
                  "ref: ${{ github.sha }}", "ref: ${{ inputs.source_sha }}", "ref: ${{ inputs.skill_sha }}",
                  "path: ${{ steps.audit.outputs.staging_path }}", "retention-days: 14",
                  "if: steps.drill_gate.outcome == 'success'", "id: formal", "id: drill_gate",
                  "--transport anthropic", "--failure-drill", "FORMAL_OUTCOME: ${{ steps.formal.outcome }}"):
        require(token in text, "workflow missing " + token)
    require(text.count("contents: read") == 2, "workflow permissions")
    require(text.count("persist-credentials: false") == 3, "workflow checkout credentials")
    require(text.count("actions/checkout@v4") == 3, "workflow checkout count")
    require(text.count("ANTHROPIC_API_KEY:") == 1 and text.count("secrets.") == 1, "workflow secret scope")
    require(text.count("--transport anthropic") == 1, "workflow single attempt")
    require(text.count("SYP365_SKILL_DIR: ${{ env.SKILL_DIR }}") == 2, "workflow offline skill bindings")
    for token in ('snapshot_exit=0', 'snapshot audit || snapshot_exit=$?',
                  'PRE_AUDIT_SNAPSHOT_EXIT="$snapshot_exit"'):
        require(token in text, "workflow current pre-audit outcome")
    steps = text.split("      - ")
    offline = next((s for s in steps if "id: offline" in s), "")
    drill = next((s for s in steps if "id: drill\n" in s), "")
    formal = next((s for s in steps if "id: formal\n" in s), "")
    for step in (offline, drill):
        require("SYP365_SKILL_DIR: ${{ env.SKILL_DIR }}" in step and "ANTHROPIC" not in step,
                "workflow offline environment")
    require("ANTHROPIC_API_KEY:" in formal and "if: steps.drill_gate.outcome == 'success'" in formal,
            "workflow formal gate")
    require(text.index("id: offline") < text.index("id: drill\n") < text.index("id: drill_gate")
            < text.index("id: formal\n") < text.index("id: audit\n"), "workflow ordering")
    require("if: always() && steps.audit.outputs.upload_ready == 'true'" in next(
        (s for s in steps if "actions/upload-artifact@v4" in s), ""),
            "workflow failure upload")
    require("(steps.audit.outcome == 'success' || steps.audit.outputs.audit_status == 'failed')" in next(
        (s for s in steps if "actions/upload-artifact@v4" in s), ""), "workflow native upload outcome")
    # audit itself captures post-audit after it has inspected and staged the payload.
    for phase in PHASES[:-1]:
        require("snapshot " + phase in text, "workflow snapshot " + phase)


def safe_file(root, relative):
    root = Path(root).resolve(strict=True)
    rel = PurePosixPath(relative)
    require(not rel.is_absolute() and all(p not in (".", "..", "") for p in rel.parts)
            and "\\" not in relative and ":" not in relative, "unsafe relative path")
    path = root
    for part in rel.parts:
        path = path / part
        # lstat also rejects dangling symlinks and Windows junctions.
        info = path.lstat()
        require(not stat.S_ISLNK(info.st_mode) and not path.is_junction(), "linked evidence")
    require(path.resolve().is_relative_to(root) and path.is_file(), "non-regular evidence")
    return path


def file_inventory(root, names=None):
    root = Path(root).resolve(strict=True)
    if names is None:
        names = []
        def enumeration_error(error):
            raise error
        for parent, directories, files in os.walk(root, followlinks=False, onerror=enumeration_error):
            for name in directories:
                path = Path(parent) / name
                require(not path.is_symlink() and not path.is_junction(), "linked directory")
            names.extend((Path(parent) / name).relative_to(root).as_posix() for name in files)
    require(len(names) == len(set(names)), "duplicate inventory path")
    entries = []
    for name in sorted(names):
        path = safe_file(root, name)
        first = path.read_bytes()
        require(digest(first) == digest(path.read_bytes()), "file changed while hashing")
        entries.append({"path": name, "sha256": digest(first)})
    return {"count": len(entries), "sha256": digest(canonical(entries).encode("utf-8")), "files": entries}


def git_result(root, *args):
    process = subprocess.run(["git", "-C", str(root), *args], capture_output=True)
    return {"exit": process.returncode, "stdout": process.stdout.decode("utf-8"),
            "stderr": process.stderr.decode("utf-8")}


def checkout_snapshot(root):
    ignored = git_result(root, "ls-files", "--others", "--ignored", "--exclude-standard", "-z")
    require(ignored["exit"] == 0, "ignored enumeration")
    inventory = file_inventory(root, [name for name in ignored["stdout"].split("\0") if name])
    return {"head": git_result(root, "rev-parse", "HEAD"),
            "status": git_result(root, "status", "--porcelain=v1", "--untracked-files=all"),
            "ignoredCommand": {"exit": ignored["exit"], "stderr": ignored["stderr"]},
            "ignored": inventory}


def compare_snapshots(before, after, expected_sha):
    require(re.fullmatch(SHA_PATTERN, expected_sha) is not None, "expected SHA")
    for snapshot in (before, after):
        require(snapshot["head"]["exit"] == 0 and snapshot["head"]["stdout"].strip() == expected_sha,
                "checkout SHA")
        require(snapshot["status"]["exit"] == 0 and snapshot["status"]["stdout"] == "", "checkout dirty")
        require(snapshot["ignoredCommand"]["exit"] == 0, "ignored exit")
        inventory = snapshot["ignored"]
        require(inventory["count"] == len(inventory["files"])
                and inventory["sha256"] == digest(canonical(inventory["files"]).encode("utf-8")),
                "ignored inventory integrity")
    require(before["ignored"] == after["ignored"], "ignored content changed")


def validate_boundary_sequence(boundaries, expected, phases=PHASES, run_id=None):
    require(isinstance(boundaries, list) and all(isinstance(b, dict) for b in boundaries)
            and [b.get("phase") for b in boundaries] == list(phases), "artifact boundary phases")
    require(all(not b.get("missing") and b.get("errors") == [] for b in boundaries), "missing/failed boundary")
    if run_id is not None:
        require(all(b.get("runId") == run_id for b in boundaries), "private snapshot run identity")
    first = boundaries[0]
    for boundary in boundaries:
        for name in ("mods", "source", "skill"):
            compare_snapshots(first["checkouts"][name], boundary["checkouts"][name], expected[name])
        require(first["data"] == boundary["data"], "artifact boundary/data")


def public_boundary(boundary):
    # Per-capture run binding is private; the artifact retains its existing root runId.
    return {key: value for key, value in boundary.items() if key != "runId"}


def failure_set(report):
    rows = report["items"]
    require(isinstance(rows, list), "report items")
    require(len({row["id"] for row in rows}) == len(rows), "duplicate report id")
    items = [{"id": row["id"], "codes": sorted({f["code"] for f in row["failures"]})}
             for row in rows if row["failures"]]
    items.sort(key=lambda row: row["id"])
    ids = [row["id"] for row in items]
    return {"items": items, "ids": ids, "sha256": digest("".join(i + "\n" for i in ids).encode("utf-8"))}


def whitelist(version, category):
    require(version == "1.13.4" and category in ("skills", "blessings"), "artifact version/category")
    paths = [f"{run}/{name}" for run in ("success", "drill") for name in TOP_FILES]
    paths += ["success/baseline/verify-report.json"]
    paths += [f"{prefix}/data/{version}/{c}.json" for prefix in
              ("success/baseline/verify/out", "success/verify/out", "drill/verify/out") for c in CATEGORIES]
    paths += [f"{run}/candidate/{category}.json" for run in ("success", "drill")]
    paths += [f"success/simulated-previous/{category}.json"]
    require(len(paths) == 26 and len(set(paths)) == 26, "artifact whitelist count")
    return sorted(paths)


def create_staging(root, stage, checkouts=()):
    """Own a newly created directory; subsequent checks are not a filesystem race lock."""
    root = Path(root).resolve(strict=True)
    stage = Path(os.path.abspath(stage))
    physical = stage.resolve()
    require(root.is_dir() and stage.parent == root and physical == stage
            and all(not physical.is_relative_to(p) and not Path(p).is_relative_to(physical)
                    for p in checkouts), "staging destination boundary")
    require(not stage.exists() and not stage.is_symlink() and not stage.is_junction(), "staging must be new")
    stage.mkdir()  # Exclusive creation: never reuse a rejected or pre-existing directory.
    info = stage.lstat()
    owned = dict(root=root, path=stage, checkouts=tuple(checkouts), identity=(info.st_dev, info.st_ino))
    verify_staging(owned)
    return owned


def verify_staging(owned):
    root, path = owned["root"], owned["path"]
    info = path.lstat()
    require(root.resolve() == root and path.resolve() == path and path.parent == root
            and stat.S_ISDIR(info.st_mode) and not path.is_symlink() and not path.is_junction()
            and (info.st_dev, info.st_ino) == owned["identity"]
            and all(not path.is_relative_to(p) and not Path(p).is_relative_to(path)
                    for p in owned["checkouts"]), "staging ownership")
    return path


def write_staged_audit(owned, value):
    stage = verify_staging(owned)
    destination = stage / "audit.json"
    require(destination.resolve() == destination and (not destination.exists() or destination.is_file()),
            "audit metadata destination")
    descriptor, name = tempfile.mkstemp(prefix=".syp365-audit-", dir=stage)
    os.close(descriptor)
    temporary = Path(name)
    try:
        write_json(temporary, value)
        require(canonical(read_json(temporary)) == canonical(value), "audit metadata serialization")
        verify_staging(owned)
        os.replace(temporary, destination)
        temporary = None
    finally:
        if temporary is not None:
            verify_staging(owned)
            temporary.unlink(missing_ok=True)


def enable_upload(owned, paths):
    stage = verify_staging(owned)
    files = [entry["path"] for entry in file_inventory(stage)["files"]]
    require(set(files) <= set(paths) | {"audit.json"} and "audit.json" in files, "upload whitelist")
    report = read_json(safe_file(stage, "audit.json"))
    require(report.get("status") in ("passed", "failed") and isinstance(report.get("stagedFiles"), list)
            and sorted(report["stagedFiles"]) == files, "upload manifest")
    require(report["status"] != "passed" or len(files) == 27, "upload missing passed files")
    if os.environ.get("GITHUB_OUTPUT"):
        require("\n" not in str(stage) and "\r" not in str(stage), "upload path encoding")
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as stream:
            stream.write("staging_path=" + str(stage) + "\naudit_status=" + report["status"] + "\nupload_ready=true\n")


def stage_files(root, stage, paths, ownership=None, rejected=None):
    root = Path(root).resolve()
    for relative in paths:
        rel = PurePosixPath(relative)
        require(not rel.is_absolute() and ".." not in rel.parts and "\\" not in relative
                and ":" not in relative, "unsafe staging path")
    require(len(paths) == len(set(paths)), "duplicate staging path")
    owned = ownership if ownership is not None else create_staging(root, stage)
    stage = verify_staging(owned)
    require(owned["root"] == root, "staging source root")
    copied = []
    rejected = rejected if rejected is not None else []
    for relative in paths:
        temporary = None
        try:
            source = safe_file(root, relative)
            content = source.read_bytes()
            verify_staging(owned)
            destination = stage / relative
            destination.parent.mkdir(parents=True, exist_ok=True)
            require(destination.resolve().is_relative_to(stage) and not destination.exists(), "staging file boundary")
            descriptor, name = tempfile.mkstemp(prefix=".syp365-", dir=stage)
            os.close(descriptor)
            temporary = Path(name)
            shutil.copyfile(source, temporary)
            require(temporary.read_bytes() == content and source.read_bytes() == content, "staging copy mismatch")
            verify_staging(owned)
            os.replace(temporary, destination)  # Publish a checked complete file, never an in-progress copy.
            temporary = None
            copied.append(relative)
        except (OSError, ValueError, UnicodeError) as error:
            rejected.append(dict(path=relative, check=type(error).__name__))
        finally:
            if temporary is not None:
                try:
                    verify_staging(owned)
                    temporary.unlink(missing_ok=True)
                except (OSError, ValueError) as error:
                    rejected.append(dict(path=relative, check="temporary cleanup " + type(error).__name__))
    return copied


def schema_check(value, schema, schemas, document):
    """Fail-closed subset used by fixed ai-output/common erratum/citation schemas."""
    if isinstance(schema, bool):
        require(schema, "schema false")
        return
    if "$ref" in schema:
        file, _, pointer = schema["$ref"].partition("#")
        document = file or document
        node = schemas[document]
        for part in pointer.split("/")[1:]:
            node = node[part.replace("~1", "/").replace("~0", "~")]
        schema_check(value, node, schemas, document)
        return
    allowed = {"type", "properties", "required", "additionalProperties", "items", "minItems",
               "uniqueItems", "minLength", "pattern", "enum", "const", "minimum", "maximum",
               "anyOf", "allOf", "if", "then", "else", "not", "$defs", "$schema"}
    require(set(schema) <= allowed, "unsupported output schema keyword")
    if "type" in schema:
        kinds = schema["type"] if isinstance(schema["type"], list) else [schema["type"]]
        types = {"object": isinstance(value, dict), "array": isinstance(value, list),
                 "string": isinstance(value, str), "integer": type(value) is int,
                 "number": type(value) in (int, float), "boolean": type(value) is bool, "null": value is None}
        require(any(types[k] for k in kinds), "output schema type")
    for key in ("const", "enum"):
        if key in schema:
            candidates = [schema[key]] if key == "const" else schema[key]
            require(any(canonical(value) == canonical(candidate) for candidate in candidates), "output schema " + key)
    if isinstance(value, dict):
        require(set(schema.get("required", [])) <= set(value), "output schema required")
        properties = schema.get("properties", {})
        for key, item in value.items():
            child = properties.get(key, schema.get("additionalProperties", True))
            schema_check(item, child, schemas, document)
    if isinstance(value, list):
        require(len(value) >= schema.get("minItems", 0), "output schema minItems")
        if schema.get("uniqueItems"):
            require(len({canonical(v) for v in value}) == len(value), "output schema uniqueItems")
        for item in value:
            schema_check(item, schema.get("items", True), schemas, document)
    if isinstance(value, str):
        require(len(value) >= schema.get("minLength", 0), "output schema minLength")
        if "pattern" in schema:
            require(re.search(schema["pattern"], value) is not None, "output schema pattern")
    if type(value) in (int, float):
        require(value >= schema.get("minimum", value) and value <= schema.get("maximum", value), "output schema bounds")
    def matches(child):
        try:
            schema_check(value, child, schemas, document)
            return True
        except ValueError:
            return False
    if "anyOf" in schema:
        require(any(matches(child) for child in schema["anyOf"]), "output schema anyOf")
    for child in schema.get("allOf", []):
        schema_check(value, child, schemas, document)
    if "not" in schema:
        require(not matches(schema["not"]), "output schema not")
    if "if" in schema:
        schema_check(value, schema.get("then" if matches(schema["if"]) else "else", True), schemas, document)


def one_item(file, item_id):
    rows = file["items"]
    require(len({row["id"] for row in rows}) == len(rows), "duplicate data id")
    found = [row for row in rows if row["id"] == item_id]
    require(len(found) == 1, "target missing/duplicate")
    return found[0]


def audit_payload(root, item_id, source, source_sha=None):
    """Recompute original reports and artifacts. A fake success with known 0 fails."""
    root, source = Path(root), Path(source)
    inputs = {run: read_json(safe_file(root, f"{run}/ai-input.json")) for run in ("success", "drill")}
    version, category = inputs["success"]["gameVersion"], inputs["success"]["category"]
    paths = whitelist(version, category)
    files = {p: read_json(safe_file(root, p)) for p in paths}
    schemas = {name: read_json(source / "pipeline/schema" / name)
               for name in ("ai-output.schema.json", "common.schema.json")}
    source_sha = source_sha if source_sha is not None else DEFAULT_SOURCE_SHA
    current, published, exact = published_data(source, source_sha, category)
    baseline = files["success/baseline/verify-report.json"]
    base = failure_set(baseline)
    require(len(base["ids"]) == BASELINE_COUNT and base["sha256"] == BASELINE_HASH, "B count/hash")
    require(item_id not in base["ids"], "target in B")
    require(baseline["result"] == "degraded" and baseline["issues"] == []
            and baseline["gates"]["output"]["errors"] == [], "baseline result/output/issues")
    require(one_item(baseline, item_id)["decision"] == "pass", "baseline target")
    previous_file = files[f"success/simulated-previous/{category}.json"]
    require(previous_file["gameVersion"] == "1.13.3", "previous version")
    previous = one_item(previous_file, item_id)
    require(canonical(previous) == canonical(one_item(published, item_id)), "published simulated previous")
    counters, non_target, fidelity = {}, {}, {}
    for run in ("success", "drill"):
        input_value = inputs[run]
        summary, output, report, provenance = (files[f"{run}/{n}.json"] for n in
                                               ("run-summary", "ai-output", "verify-report", "input-provenance"))
        _, recomputed_hash = bind_published(input_value, provenance, current, published, exact, item_id)
        require(input_value["id"] == item_id and input_value["category"] == category
                and input_value["gameVersion"] == version, "input identity/version")
        require(re.fullmatch(r"[0-9a-f]{64}", input_value["inputHash"]) is not None, "inputHash")
        require(summary["status"] == "passed" and summary["itemId"] == item_id
                and summary["model"] == "claude-sonnet-5-5"
                and summary["inputSource"] == "published-data@1.13.4"
                and summary["verifyResult"] == "degraded", "run summary")
        require(all(nonnegative_integer(summary.get(k)) for k in ("inputTokens", "outputTokens")), "token usage")
        counters[run] = call_evidence(summary, "success")
        require(counters[run] == {"status": "known", "count": 1 if run == "success" else 0}, "formal/drill calls")
        if run == "drill":
            drill_gate(summary, 0)
        require(summary["baseline"] == dict(base, result="degraded"), "summary B")
        require(report["result"] == "degraded" and report["issues"] == []
                and report["gates"]["output"]["errors"] == [], "verify result/output/issues")
        failures = failure_set(report)
        expected = base["items"] + ([{"id": item_id, "codes": ["T_NUMBER"]}] if run == "drill" else [])
        require(failures["items"] == sorted(expected, key=lambda row: row["id"]), "verify failure set/codes")
        row = one_item(report, item_id)
        require(row["decision"] == "pass" if run == "success" else
                row["decision"] in ("kept-previous", "combined"), "target decision")
        schema_check(output, schemas["ai-output.schema.json"], schemas, "ai-output.schema.json")
        require(output["id"] == item_id and output["inputHash"] == input_value["inputHash"], "output identity/hash")
        require(provenance["id"] == item_id and provenance["category"] == category
                and provenance["gameVersion"] == version and provenance["inputSource"] == "published-data@1.13.4"
                and provenance["simulatedPrevious"] is True
                and provenance["simulatedPreviousGameVersion"] == "1.13.3", "provenance")
        candidate_file = files[f"{run}/candidate/{category}.json"]
        candidate = one_item(candidate_file, item_id)
        final = one_item(files[f"{run}/verify/out/data/{version}/{category}.json"], item_id)
        baseline_item = one_item(files[f"success/baseline/verify/out/data/{version}/{category}.json"], item_id)
        for key in ("id", "key", "name", "official", "values", "source"):
            require(input_value["item"][key] == baseline_item[key] == candidate[key] == final[key], "official/value/source fidelity")
        for item in (output, candidate, final):
            require(set(SECTIONS) <= set(item["explanation"])
                    and all(isinstance(item["explanation"][k], str) for k in SECTIONS)
                    and item["explanation"]["effect"] == input_value["lockedEffect"], "effect/sections")
        require(candidate["explanation"]["effectOrigin"] == final["explanation"]["effectOrigin"] == "official", "effect origin")
        require({k: v for k, v in candidate["explanation"].items() if k != "effectOrigin"} == output["explanation"]
                and candidate["errata"] == output["errata"]
                and candidate.get("citations") == output.get("citations"), "candidate response")
        # Previous is simulated by changing only the header, never target content.
        require(previous == baseline_item, "simulated previous item")
        if run == "success":
            require(final == candidate and candidate["explanation"] != previous["explanation"], "new explanation adoption")
        else:
            require({k: v for k, v in final.items() if k != "retainedFrom"} ==
                    {k: v for k, v in previous.items() if k != "retainedFrom"}, "drill retained content")
            if "retainedFrom" in final:
                require(final["retainedFrom"] == {k: previous_file[k] for k in
                                                   ("gameVersion", "sourceCommit", "textBatch")}, "retainedFrom")
            # Recreate the agreed single numeric corruption, preserving reference identifiers.
            expected_candidate = json.loads(canonical(previous))
            section = next((s for s in SECTIONS[1:] if re.search(r"\d", previous["explanation"][s])), None)
            require(section is not None, "drill numeric section")
            old = previous["explanation"][section]
            match = re.search(r"\d+(?:\.\d+)?", old)
            expected_candidate["explanation"][section] = old[:match.start()] + "987654321" + old[match.end():]
            for citation in expected_candidate.get("citations", []):
                if citation["section"] != section:
                    continue
                start = old.find(citation["text"])
                if 0 <= start <= match.start() and start + len(citation["text"]) >= match.end():
                    offset = match.start() - start
                    citation["text"] = citation["text"][:offset] + "987654321" + citation["text"][offset + len(match[0]):]
            require(candidate == expected_candidate, "drill candidate mutation")
        fidelity[run] = True
    # Compare ordered canonical non-target items across all three observed outputs.
    for c in CATEGORIES:
        groups = [files[f"{prefix}/data/{version}/{c}.json"] for prefix in
                  ("success/baseline/verify/out", "success/verify/out", "drill/verify/out")]
        vectors = []
        for file in groups:
            require(file["category"] == c and file["gameVersion"] == version, "data header")
            require(len({i["id"] for i in file["items"]}) == len(file["items"]), "duplicate non-target id")
            vectors.append([canonical(i) for i in file["items"] if i["id"] != item_id])
        require(vectors[0] == vectors[1] == vectors[2], "non-target " + c)
        non_target[c] = {"count": len(vectors[0]), "baselineSuccess": True,
                         "baselineDrill": True, "successDrill": True}
    return {"version": version, "category": category, "baseline": dict(base, count=len(base["ids"])),
            "nonTarget": non_target, "fidelity": fidelity, "calls": counters, "files": paths,
            "sourceBinding": {"sha": source_sha, "inputHash": recomputed_hash,
                              "officialValuesSource": "published-data@1.13.4"}}


def config():
    roots = {name: Path(os.environ[name.upper() + "_DIR"]).resolve(strict=True)
             for name in ("mods", "source", "skill")}
    expected = {name: os.environ["EXPECTED_" + name.upper() + "_SHA"] for name in roots}
    require(all(re.fullmatch(SHA_PATTERN, sha) for sha in expected.values()), "input SHA")
    require(re.fullmatch(ID_PATTERN, os.environ["ITEM_ID"]) is not None, "item id")
    root = Path(os.environ["PROOF_ROOT"]).resolve()
    require(all(not root.is_relative_to(checkout) and not checkout.is_relative_to(root)
                for checkout in roots.values()), "temporary checkout boundary")
    require(len(set(roots.values())) == 3 and all(not a.is_relative_to(b) for a in roots.values()
                                                for b in roots.values() if a != b), "checkout overlap")
    return roots, expected, root


def recheck_artifact(stage, source, source_sha=None, *, run_id=None, mods_sha=None, skill_sha=None):
    """Reinspect exactly the 27 downloaded files, without running any producer."""
    metadata = dict(mods=mods_sha, source=source_sha, skill=skill_sha)
    require(isinstance(run_id, str) and re.fullmatch(r"[1-9][0-9]*", run_id) is not None
            and all(isinstance(sha, str) and re.fullmatch(SHA_PATTERN, sha) for sha in metadata.values()),
            "independent Actions metadata required: run ID and all three SHAs")
    stage = Path(stage)
    input_value = read_json(safe_file(stage, "success/ai-input.json"))
    paths = whitelist(input_value["gameVersion"], input_value["category"]) + ["audit.json"]
    inventory = file_inventory(stage)
    require({row["path"] for row in inventory["files"]} == set(paths), "artifact file set")
    recorded = read_json(safe_file(stage, "audit.json"))
    manifest = recorded.get("stagedFiles")
    require(isinstance(manifest, list) and all(isinstance(path, str) for path in manifest)
            and sorted(manifest) == [row["path"] for row in inventory["files"]], "artifact staged manifest")
    require(recorded["expectedSha"]["source"] == source_sha, "published Source SHA expectation")
    require(recorded["runId"] == run_id and recorded["expectedSha"] == metadata, "Actions metadata mismatch")
    require(recorded["status"] == "passed" and recorded["failedChecks"] == [], "artifact audit failed")
    require(recorded["permissions"] == "passed" and recorded["temporaryBoundary"] is True,
            "artifact permissions/boundary")
    require(recorded["offlineCases"] == {case: "passed" for case in RUNNER_CASES}, "artifact offline cases")
    boundaries = recorded["boundaries"]
    validate_boundary_sequence(boundaries, recorded["expectedSha"])
    require(recorded.get("auditBoundary") == dict(before="audit", after="post-audit", status="passed", dataUnchanged=True),
            "artifact audit post boundary")
    first = boundaries[0]
    result = audit_payload(stage, input_value["id"], source, source_sha)
    require(all(isinstance(recorded.get(key), str) and recorded[key] == value for key, value in
                (("itemId", input_value["id"]), ("version", result["version"]), ("category", result["category"]))),
            "artifact audit identity")
    require(first["data"] == file_inventory(Path(source) / "data"), "published data inventory")
    require(recorded["calls"] == result["calls"] and recorded["baseline"] == result["baseline"]
            and recorded["nonTarget"] == result["nonTarget"] and recorded["fidelity"] == result["fidelity"]
            and recorded.get("sourceBinding") == result["sourceBinding"],
            "artifact recorded/recomputed mismatch")
    return result


def snapshot(phase):
    roots, expected, root = config()
    target = root / "state" / (phase + ".json")
    physical_target = target.resolve()
    require(physical_target.is_relative_to(root) and all(not physical_target.is_relative_to(checkout)
            for checkout in roots.values()), "snapshot output boundary")
    require(not target.exists(), "snapshot already exists")
    result = {"phase": phase, "runId": os.environ.get("GITHUB_RUN_ID", "local-offline"), "checkouts": {}, "errors": []}
    for name, checkout in roots.items():
        try:
            result["checkouts"][name] = checkout_snapshot(checkout)
            compare_snapshots(result["checkouts"][name], result["checkouts"][name], expected[name])
        except (OSError, ValueError, KeyError) as error:
            result["errors"].append(name + ":" + type(error).__name__)
    try:
        result["data"] = file_inventory(roots["source"] / "data")
    except (OSError, ValueError) as error:
        result["errors"].append("data:" + type(error).__name__)
    write_json(target, result)
    require(not result["errors"], "snapshot failed")
    return result


def source_guard(source):
    fixture = (source / "pipeline/ai-describe/lib/fixture.mjs").read_text(encoding="utf-8")
    prove = (source / "pipeline/ai-describe/prove.mjs").read_text(encoding="utf-8")
    require("'--issues', 'off'" in fixture and "await outsideRepository(root, dirs[key])" in fixture
            and "await outsideRepository(root, out)" in prove
            and "runVerifyExplicit({ root, dirs" in prove, "source verify issues/path guards")


def audit():
    roots, expected, root = config()
    try:
        owned = create_staging(root, root / "staging", tuple(roots.values()))
        stage = verify_staging(owned)
    except (OSError, ValueError):
        print("failed: rejected staging destination; upload disabled")
        return 1
    calls = {run: call_evidence(optional_json(root / run / "run-summary.json"),
                               os.environ.get("FORMAL_OUTCOME" if run == "success" else "DRILL_OUTCOME", ""))
             for run in ("success", "drill")}
    result = {"status": "failed", "failedChecks": [], "itemId": os.environ["ITEM_ID"],
              "runId": os.environ.get("GITHUB_RUN_ID", "local-offline"), "expectedSha": expected,
              "calls": calls, "boundaries": [], "temporaryBoundary": True,
              "limitations": "Observation ends after independent audit, whitelist staging and provisional failed audit. "
                              "Excludes final metadata serialization, empty directories, transient/restored writes and external actions."}
    def check(name, operation):
        try:
            return operation()
        except (OSError, ValueError, KeyError, TypeError, StopIteration, IndexError):
            result["failedChecks"].append(name)
            return None
    check("workflow permissions/secret/layout", lambda: workflow_guard(
        (roots["mods"] / ".github/workflows/syp-365-runner-proof.yml").read_text(encoding="utf-8")))
    check("source issues/path guards", lambda: source_guard(roots["source"]))
    result["permissions"] = "passed" if not result["failedChecks"] else "failed"
    check("pre-audit snapshot outcome", lambda: require(os.environ.get("PRE_AUDIT_SNAPSHOT_EXIT") == "0",
                                                        "current pre-audit snapshot failed or unknown"))
    initial = optional_json(root / "state/initial.json")
    private_boundaries = []
    for phase in PHASES[:-1]:
        boundary = optional_json(root / "state" / (phase + ".json"))
        private_boundaries.append(boundary or {"phase": phase, "missing": True})
        result["boundaries"].append(public_boundary(private_boundaries[-1]))
        check("boundary " + phase, lambda: validate_boundary_sequence(private_boundaries, expected,
              PHASES[:len(private_boundaries)], result["runId"]))
    result["offlineCases"] = check("offline D1/F1/O1", lambda: offline_cases(
        (root / "offline.tap").read_text(encoding="utf-8"), int((root / "offline.exit").read_text())))
    check("drill pre-secret gate", lambda: drill_gate(optional_json(root / "drill/run-summary.json"),
                                                     int((root / "drill.exit").read_text())))
    check("formal outcome/exit", lambda: require(os.environ.get("FORMAL_OUTCOME") == "success"
                                                and int((root / "formal.exit").read_text()) == 0, "formal execution"))
    payload = check("independent payload", lambda: audit_payload(root, os.environ["ITEM_ID"], roots["source"], expected["source"]))
    if payload:
        result.update({k: v for k, v in payload.items() if k != "files"})
    # A corrupt/missing input cannot expand the diagnostic upload whitelist.
    input_value = optional_json(root / "success/ai-input.json") or optional_json(root / "drill/ai-input.json") or {}
    category = "skills" if os.environ["ITEM_ID"].startswith("darktide:skill:") else "blessings"
    paths = whitelist("1.13.4", category)
    rejected = []
    copied = check("safe staging", lambda: stage_files(root, stage, paths, owned, rejected)) or []
    result["failedChecks"].extend("staging " + r["path"] + ": " + r["check"] for r in rejected)
    actual = check("staging inventory", lambda: file_inventory(verify_staging(owned)))
    present = [entry["path"] for entry in actual["files"]] if actual else []
    check("staging complete files", lambda: require(set(present) == set(copied) and set(present) <= set(paths),
                                                    "staging inventory mismatch"))
    result["stagedFiles"] = sorted(present + ["audit.json"])
    result.setdefault("version", input_value.get("gameVersion"))
    if len(copied) != 26:
        result["failedChecks"].append("missing whitelist files")
    # Complete payload staging and preserve a failing provisional audit first.
    # Only this outside-checkout metadata file is updated after the post snapshot.
    pending = dict(result, failedChecks=[*result["failedChecks"], "boundary post-audit pending"])
    try:
        write_staged_audit(owned, pending)
    except (OSError, ValueError, TypeError):
        print("failed: provisional audit unavailable; upload disabled")
        return 1
    before_post_checks = len(result["failedChecks"])
    check("post-audit snapshot", lambda: snapshot("post-audit"))
    post = optional_json(root / "state/post-audit.json")
    private_boundaries.append(post or {"phase": "post-audit", "missing": True})
    result["boundaries"].append(public_boundary(private_boundaries[-1]))
    pre = optional_json(root / "state/audit.json")
    def validate_post():
        validate_boundary_sequence(private_boundaries, expected, PHASES, result["runId"])
    check("boundary post-audit", validate_post)
    data_unchanged = (pre is not None and post is not None and pre.get("data") is not None
                      and pre["data"] == post.get("data"))
    check("data post-audit", lambda: require(data_unchanged, "audit data inventory changed or missing"))
    result["auditBoundary"] = dict(before="audit", after="post-audit",
        status="passed" if len(result["failedChecks"]) == before_post_checks else "failed",
        dataUnchanged=data_unchanged)
    # Auxiliary usage is informational; never fill unavailable values with zero.
    lines = ["SYP-365 proof: final result requires audit.json and native audit step outcome.",
             "Final metadata serialization occurs after this summary.", "", *[f"{n}: {s}" for n, s in expected.items()],
             "", "item: " + os.environ["ITEM_ID"], "version: " + str(result.get("version")),
             "checks: " + (", ".join(result["failedChecks"]) or "passed")]
    for run in ("success", "drill"):
        summary = optional_json(root / run / "run-summary.json") or {}
        lines.append(f"{run}: model={summary.get('model', '未取得')}; inputTokens={summary.get('inputTokens', '未取得')}; "
                     f"outputTokens={summary.get('outputTokens', '未取得')}; verifyResult={summary.get('verifyResult', '未取得')}")
    def write_summary():
        if os.environ.get("GITHUB_STEP_SUMMARY"):
            with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as stream:
                stream.write("\n".join(lines) + "\n")
    check("step summary", write_summary)
    result["status"] = "failed" if result["failedChecks"] else "passed"
    try:
        write_staged_audit(owned, result)
    except (OSError, ValueError, TypeError):
        # Atomic replacement left the checked provisional failure in place.
        # Only enable diagnostics if that existing file still verifies as failed.
        try:
            require(read_json(safe_file(verify_staging(owned), "audit.json")).get("status") == "failed",
                    "provisional failure unavailable")
            enable_upload(owned, paths)
        except (OSError, ValueError, KeyError, TypeError):
            pass
        print("failed: final audit serialization")
        return 1
    try:
        enable_upload(owned, paths)
    except (OSError, ValueError, KeyError, TypeError):
        result["failedChecks"].append("upload validation")
        result["status"] = "failed"
        try:
            write_staged_audit(owned, result)
        except (OSError, ValueError, TypeError):
            pass  # No output capability, or native failure with audit_status=passed, prevents upload.
        return 1
    print(result["status"] + ": " + ", ".join(result["failedChecks"]))
    return 0 if result["status"] == "passed" else 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("snapshot", "offline-check", "drill-gate", "audit", "source-guard", "recheck"))
    parser.add_argument("phase", nargs="?", choices=PHASES)
    parser.add_argument("--artifact", type=Path)
    parser.add_argument("--source", type=Path)
    parser.add_argument("--source-sha", help="Source SHA from independently verified Actions metadata")
    parser.add_argument("--mods-sha", help="Mods SHA from independently verified Actions metadata")
    parser.add_argument("--skill-sha", help="Skill SHA from independently verified Actions metadata")
    parser.add_argument("--run-id", help="Native Actions run ID obtained independently of the artifact")
    args = parser.parse_args()
    try:
        if args.command == "recheck":
            require(args.artifact is not None and args.source is not None, "recheck paths")
            recheck_artifact(args.artifact, args.source, args.source_sha, run_id=args.run_id,
                             mods_sha=args.mods_sha, skill_sha=args.skill_sha)
            print("Artifact recheck passed")
            return 0
        roots, _, root = config()
        if args.command == "snapshot":
            require(args.phase in PHASES, "snapshot phase")
            snapshot(args.phase)
        elif args.command == "offline-check":
            offline_cases((root / "offline.tap").read_text(encoding="utf-8"), int((root / "offline.exit").read_text()))
        elif args.command == "drill-gate":
            drill_gate(optional_json(root / "drill/run-summary.json"), int((root / "drill.exit").read_text()))
        elif args.command == "source-guard":
            source_guard(roots["source"])
            require((roots["skill"] / "packages/claude-runner/claude_runner/client.py").is_file(), "missing runner")
        else:
            return audit()
        return 0
    except (OSError, ValueError, KeyError, TypeError):
        print("Proof guard failed: " + args.command)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
