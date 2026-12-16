"""執行固定版 Skill 的工作集、核准、套用與收據驗證。"""

import base64
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from dataclasses import replace
from datetime import datetime, timezone
from functools import lru_cache
from pathlib import Path
from threading import Lock

from scripts import test_env
from scripts.localization_lint.workset_keys import lint_key_for_workset_unit as _lint_key_for_workset_unit

from .blocking import classify_workset_result, is_blocked_workset_result, is_ready_workset_result
from .loc_layout import literal_has_boundary_quote, unwrap_literal_outer_double_quotes
from .mood_patch import reapply_mood_name_patch, write_mood_list_evidence
from .report import blocked_units
from .reviewed import (
    TERMINOLOGY_CORRECTION, TerminologyEvidence, canonical_json, verify_resume, verify_terminology_proof,
)
from .tree import MODS, is_localization
from .zh_tw_backfill import BACKFILL_BLOCK_CODE, BackfillBlocked, backfill_private_line, verify_backfilled

# SYP-868: the only enemy registry the orchestrator stages beside a localization
# file, keyed by (MOD repository path, Skill source id). Adding an entry needs
# its own Jira issue and counter-example tests.
ENEMY_REGISTRIES = {
    ((MODS / "AnotherScoreboard").as_posix(), "nexus-1203"):
        "scripts/mods/AnotherScoreboard/AnotherScoreboard_enemies.lua",
}
ENEMY_REGISTRY_NEW = "new-enemy-registry.lua"
ENEMY_REGISTRY_MERGED = "merged-enemy-registry.lua"
# SYP-942: raw upstream localization and the evidence of the backfilled private line.
ZH_TW_BACKFILL_UPSTREAM = "upstream-new.lua"
ZH_TW_BACKFILL_EVIDENCE = "zh-tw-backfill.json"


def enemy_registry_path(mod_path, source_id):
    """The allow-listed enemy registry path relative to the MOD root, or None."""
    return ENEMY_REGISTRIES.get((Path(mod_path).as_posix(), source_id))


def zh_tw_masked_paths(mod_path, nexus_id):
    """Paths whose pure zh-tw lines private-fix detection ignores: only the allow-listed registry."""
    registry = enemy_registry_path(mod_path, f"nexus-{nexus_id}")
    return (registry,) if registry is not None else ()


def verified_localized_source_lint_keys(workset, receipt):
    """Return only Receipt-verified Skill units that explicitly need no zh-tw."""
    if (not isinstance(workset, dict) or not isinstance(receipt, dict)
            or receipt.get("result") != "passed"
            or receipt.get("coverageAssurance") != "document-proof-v2"):
        return frozenset()
    units = workset.get("units")
    if not isinstance(units, list):
        return frozenset()
    groups = {}
    for unit in units:
        key = _lint_key_for_workset_unit(unit)
        if key is None:
            continue
        eligible = unit.get("changeType") == "localized_source" and unit.get("action") == "NONE"
        groups.setdefault(key, []).append(eligible)
    return frozenset(key for key, statuses in groups.items() if all(statuses))


def _normalized_workset_path(path, base):
    if not isinstance(path, (str, os.PathLike)) or not str(path).strip():
        return None
    try:
        candidate = Path(path)
        if not candidate.is_absolute():
            candidate = Path(base) / candidate
        return os.path.normcase(os.path.normpath(str(candidate.resolve(strict=False))))
    except (OSError, RuntimeError, TypeError, ValueError):
        return None


_RECEIPT_PARAMETER_QUERY = (
    "$ErrorActionPreference = 'Stop'; "
    "$path = [Text.Encoding]::UTF8.GetString($args[0]); "
    "$script = Get-Item -LiteralPath $path; "
    "(Get-Command -Name $script.FullName -CommandType ExternalScript).Parameters.ContainsKey('LuaJitReceiptPath')"
)


class LocalizationError(ValueError):
    pass


class LocalizationBlocked(LocalizationError):
    def __init__(self, block):
        self.block = block
        super().__init__("unsupported-localization-layout：Skill 無法建立靜態工作集")


COVERAGE_ASSURANCE_V2 = "document-proof-v2"


def require_coverage_v2(result, stage):
    """SYP-738: accept a Skill New/Apply/Receipt result only with document-proof-v2 coverage.

    A workset whose coverage fields were stripped (or one made before coverage
    existed) reports legacy-no-document-proof and is never trusted: the run stops.
    """
    assurance = result.get("coverageAssurance") if isinstance(result, dict) else None
    if assurance != COVERAGE_ASSURANCE_V2:
        raise LocalizationError(
            f"coverage_assurance_not_v2: Skill {stage} reported coverageAssurance={assurance!r} "
            f"instead of {COVERAGE_ASSURANCE_V2}; regenerate the workset")
    return result


def _skill_script_path(skill_root, script):
    return Path(skill_root) / "skills/auto-update-darktide-mod/scripts" / f"{script}.ps1"


@lru_cache(maxsize=128)
def _query_luajit_receipt_parameter(path, size, mtime_ns):
    """依路徑、大小及修改時間快取查詢結果，支援時回傳 None。"""
    # 使用 -EncodedArguments 傳入 CLI XML 位元組陣列，讓路徑維持獨立參數。
    argument = base64.b64encode(path.encode("utf-8")).decode("ascii")
    cli_xml = (
        '<Objs Version="1.1.0.1" xmlns="http://schemas.microsoft.com/powershell/2004/04">'
        f'<Obj RefId="0"><LST><BA>{argument}</BA></LST></Obj></Objs>'
    )
    encoded = base64.b64encode(cli_xml.encode("utf-16-le")).decode("ascii")
    try:
        result = subprocess.run(
            ["pwsh", "-NoProfile", "-NonInteractive", "-EncodedArguments", encoded,
             "-Command", _RECEIPT_PARAMETER_QUERY],
            capture_output=True, timeout=20,
        )
    except subprocess.TimeoutExpired:
        return "pwsh 查詢逾時"
    except OSError:
        return "無法啟動 pwsh"
    if result.returncode:
        return f"pwsh 查詢結束碼 {result.returncode}"
    if result.stderr:
        return "pwsh 查詢發生錯誤"
    output = result.stdout.strip()
    if output == b"True":
        return None
    if output == b"False":
        return "入口未宣告參數"
    return "pwsh 查詢未回傳有效結果"


def _luajit_receipt_unsupported_reason(path):
    try:
        path = path.absolute()
        info = path.stat()
        return _query_luajit_receipt_parameter(str(path), info.st_size, info.st_mtime_ns)
    except (OSError, UnicodeError):
        return "無法讀取 Skill 入口路徑"


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8-sig"))


def _log(message):
    print(f"{datetime.now(timezone.utc).isoformat(timespec='milliseconds')} {message}", flush=True)


@contextmanager
def log_stage(name):
    _log(f"{name} 開始")
    try:
        yield
    finally:
        _log(f"{name} 結束")


def _run_skill(command, cwd, label):
    secrets = {os.environ.get(name, "").strip() for name in (
        "ANTHROPIC_API_KEY", "GITHUB_TOKEN", "GOOGLE_ACCESS_TOKEN", "NEXUS_API_KEY",
    )}
    secrets.discard("")
    secrets = sorted(secrets, key=len, reverse=True)
    log_lock = Lock()

    def drain(stream, channel):
        last = b""
        for raw in stream:
            line = raw.decode("utf-8-sig", errors="replace").rstrip("\r\n")
            if not line.strip():
                continue
            last = raw
            for secret in secrets:
                line = line.replace(secret, "[已遮蔽]")
            # GitHub Actions also recognizes legacy workflow commands inside a line.
            line = line.replace("##[", r"##\x5b")
            with log_lock:
                _log(f"{label} [{channel}] {line if line.isprintable() else repr(line)}")
        return last

    with ThreadPoolExecutor(max_workers=1) as threads, subprocess.Popen(
        command, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
    ) as child:
        diagnostic = threads.submit(drain, child.stderr, "stderr")
        last = drain(child.stdout, "stdout")
        diagnostic.result()
        return child.wait(), last


def _unexpected_quotes(unit):
    if unit["action"] != "AI_REQUIRED" or unit["reviewStatus"] != "approved":
        return False
    old, new = unit.get("old") or {}, unit.get("new") or {}
    source = (new.get("sourceExpression") or {}).get("raw")
    if literal_has_boundary_quote(source) is not False:
        return False
    references = ((side.get("zhTwExpression") or {}).get("raw") for side in (old, new))
    return all(raw is None or literal_has_boundary_quote(raw) is False for raw in references)


class Localization:
    def __init__(self, root, run, workspace, skill, mod_path, base_oid, source_id, cache):
        self.root = root
        self.run = run
        self.workspace = workspace
        self.skill = skill
        self.mod_path = mod_path
        self.base_oid = base_oid
        self.source_id = source_id
        self.cache = cache
        self.stage = run / "staging" / "localization-workset-input" / Path(mod_path).name
        self.artifacts = run / "review-artifacts"
        self.workset = self.artifacts / "localization-workset.json"
        self.summary = workspace / "summary.json"
        self.localized_source_lint_keys = frozenset()
        self.enemy_registry = enemy_registry_path(mod_path, source_id)
        self.enemy_registry_staged = False
        self.enemy_registry_output = None
        self.zh_tw_backfill = None

    def powershell(self, script, *args):
        luajit, receipt = test_env.resolve_luajit_with_receipt()
        if luajit is None:
            raise LocalizationError("找不到 LuaJIT，請執行 python -m scripts.test_env")
        try:
            test_env.validate_skill_luajit_pin(self.skill)
        except ValueError as error:
            raise LocalizationError(str(error)) from error
        path = _skill_script_path(self.skill, script)
        command = ["pwsh", "-NoProfile", "-NonInteractive", "-File", str(path), "-LuaJitPath", luajit]
        if receipt:
            reason = _luajit_receipt_unsupported_reason(path)
            if reason is None:
                command.extend(("-LuaJitReceiptPath", receipt))
            else:
                _log(f"Skill 版本不支援 -LuaJitReceiptPath，略過完整性檢查（{reason}）")
        try:
            status, last = _run_skill([*command, *map(str, args)], self.root, f"Skill {script}")
            if status == 0:
                return json.loads(last.decode("utf-8-sig"))
        except (OSError, ValueError):
            pass
        raise LocalizationError(f"Skill {script} 執行或驗證失敗") from None

    def _localized_source_lint_keys_from_receipt(self, snapshot, snapshot_sha256, invoked_path, receipt):
        if not isinstance(receipt, dict) or receipt.get("result") != "passed":
            return frozenset()
        if receipt.get("coverageAssurance") != "document-proof-v2":
            _log("localization lint exemption denied: Receipt coverageAssurance is not document-proof-v2")
            return frozenset()

        receipt_path = _normalized_workset_path(receipt.get("worksetPath"), self.root)
        if invoked_path is None or receipt_path is None or receipt_path != invoked_path:
            _log("localization lint exemption denied: Receipt worksetPath differs from the invoked path")
            return frozenset()

        # The pinned Skill returns inputSha256 for raw NEW bytes, not a workset digest.
        # Honor an explicit worksetSha256 field before relying on the local post-Receipt read.
        if "worksetSha256" in receipt and receipt.get("worksetSha256") != snapshot_sha256:
            _log("localization lint exemption denied: Receipt worksetSha256 differs from the snapshot")
            return frozenset()

        try:
            current_sha256 = hashlib.sha256(self.workset.read_bytes()).hexdigest()
        except OSError:
            _log("localization lint exemption denied: unable to re-read workset after Receipt")
            return frozenset()
        if current_sha256 != snapshot_sha256:
            _log("localization lint exemption denied: workset changed after Receipt")
            return frozenset()
        if hashlib.sha256(snapshot).hexdigest() != snapshot_sha256:
            _log("localization lint exemption denied: captured workset snapshot digest is inconsistent")
            return frozenset()
        try:
            workset = json.loads(snapshot.decode("utf-8-sig"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            _log("localization lint exemption denied: captured workset snapshot is invalid JSON")
            return frozenset()
        return verified_localized_source_lint_keys(workset, receipt)

    def _snapshot_workset_for_receipt(self):
        try:
            snapshot = self.workset.read_bytes()
        except OSError as error:
            raise LocalizationError("could not snapshot localization workset before Receipt") from error
        return snapshot, hashlib.sha256(snapshot).hexdigest(), _normalized_workset_path(self.workset, self.root)

    def _base_bytes(self, relative):
        """The localization file at the base commit, or None when it is not there."""
        spec = f"{self.base_oid}:{Path(self.mod_path).as_posix()}/{Path(relative).as_posix()}"
        try:
            result = subprocess.run(["git", "show", spec], cwd=self.root, capture_output=True)
        except OSError:
            return None
        return result.stdout if result.returncode == 0 else None

    def _main_blob(self, relative):
        """The localization blob id and bytes at the base (main) commit, or (None, None)."""
        spec = f"{self.base_oid}:{Path(self.mod_path).as_posix()}/{Path(relative).as_posix()}"
        try:
            found = subprocess.run(["git", "rev-parse", "--verify", "--quiet", spec], cwd=self.root, capture_output=True)
            oid = found.stdout.decode("ascii").strip() if found.returncode == 0 else ""
            if not re.fullmatch(r"[0-9a-f]{40}(?:[0-9a-f]{24})?", oid):
                return None, None
            kind = subprocess.run(["git", "cat-file", "-t", oid], cwd=self.root, capture_output=True)
            if kind.returncode != 0 or kind.stdout.strip() != b"blob":
                return None, None
            blob = subprocess.run(["git", "cat-file", "blob", oid], cwd=self.root, capture_output=True)
        except (OSError, UnicodeDecodeError):
            return None, None
        return (oid, blob.stdout) if blob.returncode == 0 else (None, None)

    def _backfill_zh_tw(self, upstream, content):
        """SYP-942: copy main's private enemy-loop zh-tw line into the staged NEW, or block."""
        oid, main = self._main_blob(self.relative)
        module = f"{Path(self.mod_path).name}/{Path(self.enemy_registry).with_suffix('').as_posix()}"
        try:
            backfilled, backfill = backfill_private_line(content, main, oid, self.relative, module.encode("utf-8"))
        except BackfillBlocked as error:
            raise LocalizationBlocked(classify_workset_result({
                "blockingContract": "localization-blockers-v1", "outcome": "needs-human-decision",
                "reason": str(error),
                "blockers": [{"code": BACKFILL_BLOCK_CODE, "detailCode": error.detail, "stage": "staging",
                              "key": self.relative, "missingEvidence": str(error),
                              "humanDecision": {"required": True, "decision":
                                                "確認上游敵人迴圈後，人工處理 main 的私人 zh-tw 行"}}],
            })) from None
        # Evidence names the raw upstream archive bytes, before any staging patch.
        backfill = replace(backfill, upstream_sha256=hashlib.sha256(upstream).hexdigest())
        (self.artifacts / ZH_TW_BACKFILL_UPSTREAM).write_bytes(upstream)
        (self.artifacts / ZH_TW_BACKFILL_EVIDENCE).write_text(
            json.dumps(backfill.record(), ensure_ascii=True, indent=2) + "\n", encoding="utf-8")
        self.zh_tw_backfill = backfill
        return backfilled

    def generate(self, new_files):
        locations = [path for path in new_files if is_localization(path)]
        if len(locations) != 1:
            raise LocalizationError("unsupported-localization-layout：須有唯一靜態本地化檔")
        self.relative = locations[0]
        staged = self.stage / self.relative
        staged.parent.mkdir(parents=True)
        self.artifacts.mkdir()
        upstream = new_files[self.relative]
        # SYP-832 R5: reapply the private mood-name zh-TW patch before the Skill proves NEW.
        content = reapply_mood_name_patch(self._base_bytes(self.relative), upstream)
        registry = self.enemy_registry
        stage_registry = registry is not None and registry != self.relative and registry in new_files
        if stage_registry:
            content = self._backfill_zh_tw(upstream, content)
        new_files[self.relative] = content
        staged.write_bytes(content)
        (self.artifacts / "new.lua").write_bytes(content)
        # SYP-868: only the allow-listed registry is staged, at its own relative path.
        # When NEW lacks it the Skill still blocks with enemy_registry_source_unavailable.
        if stage_registry:
            staged_registry = self.stage / registry
            staged_registry.parent.mkdir(parents=True, exist_ok=True)
            staged_registry.write_bytes(new_files[registry])
            (self.artifacts / ENEMY_REGISTRY_NEW).write_bytes(new_files[registry])
            self.enemy_registry_staged = True
        mood_map = write_mood_list_evidence(self.run / "mood-list", content)
        extra = ("-DynamicListMapPath", mood_map) if mood_map is not None else ()
        result = self.powershell(
            "New-LocalizationWorkset", "-RepositoryRoot", self.root, "-BaseOid", self.base_oid,
            "-ModRelativePath", self.mod_path, "-StagingModPath", self.stage,
            "-OutputPath", self.workset, "-SourceId", self.source_id, "-TranslationMode", "update", *extra,
        )
        if is_blocked_workset_result(result):
            raise LocalizationBlocked(classify_workset_result(result))
        if not is_ready_workset_result(result):
            raise LocalizationError("unsupported-localization-layout：Skill 無法建立靜態工作集")
        require_coverage_v2(result, "New")
        document = read_json(self.workset)
        binding = document.get("translationBinding") or {}
        if not all(binding.get(key) for key in ("rulesSha256", "glossarySha256")):
            raise LocalizationError("工作集缺少規則與詞彙表 SHA")
        return document

    def translate(self, document, *, max_items=None, dry_run=False, adapter=None, gameplay_context=None):
        if not any(unit["action"] == "AI_REQUIRED" for unit in document["units"]):
            return 0, {}, document
        argv = ["run", "--workset", str(self.workset), "--mods-root", str(self.root),
                "--state", str(self.workspace / "state.json"), "--cache-dir", str(self.cache),
                "--summary-out", str(self.summary), "--mode", "update"]
        if max_items is not None:
            argv.extend(["--max-items", str(max_items)])
        if dry_run:
            argv.append("--dry-run")
        if gameplay_context is not None:
            sidecar = gameplay_context.resolve()
            workspace = self.workspace.resolve()
            if (sidecar.parent == workspace or not sidecar.is_relative_to(workspace) or not sidecar.is_file()
                    or sidecar.is_relative_to(self.root.resolve()) or sidecar.is_relative_to(self.skill.resolve())):
                raise LocalizationError("gameplay-context：sidecar must be a local file in a separate temporary workspace")
            argv.extend(["--gameplay-context", str(sidecar)])
        if adapter is None:
            script = self.skill / "packages" / "darktide-translate" / "darktide_translate.py"
            command = [sys.executable, "-B", "-u", "-X", "utf8", str(script)]
            try:
                if gameplay_context is not None:
                    help_result = subprocess.run([*command, "run", "--help"], cwd=self.skill, capture_output=True)
                    if help_result.returncode:
                        raise LocalizationError("gameplay-context：unable to verify the pinned Skill adapter CLI")
                    if not re.search(rb"(?<![\w-])--gameplay-context(?![\w-])", help_result.stdout):
                        raise LocalizationError("gameplay-context：the pinned Skill adapter does not support "
                                                "--gameplay-context v1")
                status, _ = _run_skill([*command, *argv], self.skill, "Skill 翻譯")
            except OSError:
                raise LocalizationError("無法啟動翻譯轉接層") from None
        else:
            status = adapter(argv)
        summary = read_json(self.summary) if self.summary.is_file() else {}
        return status, summary, read_json(self.workset)

    def apply(self, document, summary, *, rewrite_workset=False, reviewed_ids=(), terminology=None):
        self.localized_source_lint_keys = frozenset()
        self.enemy_registry_output = None
        if terminology is not None and self.enemy_registry_staged:
            raise LocalizationError("enemy registry: terminology correction cannot publish the enemy registry")
        if blocked_units(document, summary):
            raise LocalizationError("工作集含未核准或 BLOCKED 項目")
        units = []
        unquoted_keys = []
        for unit in document["units"]:
            if unit["unitId"] not in reviewed_ids and _unexpected_quotes(unit):
                expression = unit.get("suggestedZhTwExpression")
                unwrapped = unwrap_literal_outer_double_quotes(expression)
                if unwrapped is not None and unwrapped != expression:
                    unit = {**unit, "suggestedZhTwExpression": unwrapped}
                    unquoted_keys.append(unit["key"])
            units.append(unit)
        if rewrite_workset or unquoted_keys:
            saved = read_json(self.workset)
            if saved["units"] != units:
                updated = self.workset.with_suffix(".tmp")
                corrected = {**saved, "units": units}
                updated.write_text(json.dumps(corrected, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
                updated.replace(self.workset)
        if terminology is not None:
            applied, evidence = self._apply_terminology({**document, "units": units}, *terminology)
            return applied, unquoted_keys, evidence
        result = self.powershell("Apply-LocalizationWorkset", "-WorksetPath", self.workset)
        if result.get("result") != "passed":
            raise LocalizationError("Apply 未通過")
        require_coverage_v2(result, "Apply")
        if self.zh_tw_backfill is not None:
            self._verify_zh_tw_backfill()
        merged = self.artifacts / "merged.lua"
        shutil.copyfile(self.stage / self.relative, merged)
        workset_snapshot, workset_sha256, workset_path = self._snapshot_workset_for_receipt()
        registry_args, registry_bytes = self._enemy_registry_evidence(workset_snapshot)
        checked = self.powershell(
            "Test-LocalizationWorksetReceipt", "-WorksetPath", self.workset,
            "-NewPath", self.artifacts / "new.lua", "-MergedPath", merged,
            "-RunRoot", self.run, "-RepositoryRoot", self.root,
            "-ExpectedBaseOid", self.base_oid, "-ExpectedModRelativePath", self.mod_path,
            *registry_args,
        )
        if checked.get("result") != "passed":
            raise LocalizationError("Receipt 未通過")
        require_coverage_v2(checked, "Receipt")
        if registry_bytes is not None and (self.artifacts / ENEMY_REGISTRY_MERGED).read_bytes() != registry_bytes:
            raise LocalizationError("enemy registry: merged registry evidence changed during Receipt")
        localized_source_lint_keys = self._localized_source_lint_keys_from_receipt(
            workset_snapshot, workset_sha256, workset_path, checked,
        )
        merged_bytes = merged.read_bytes()
        self.localized_source_lint_keys = localized_source_lint_keys
        self.enemy_registry_output = registry_bytes
        return merged_bytes, unquoted_keys

    def _verify_zh_tw_backfill(self):
        """SYP-942: NEW evidence is still the backfilled bytes and Apply kept the line exactly once."""
        backfill = self.zh_tw_backfill
        try:
            new = (self.artifacts / "new.lua").read_bytes()
            applied = (self.stage / self.relative).read_bytes()
        except OSError:
            raise LocalizationError("zh-tw backfill: unable to read the staged localization") from None
        if hashlib.sha256(new).hexdigest() != backfill.backfilled_sha256:
            raise LocalizationError("zh-tw backfill: NEW evidence differs from the backfilled bytes")
        try:
            verify_backfilled(backfill, new, "NEW evidence")
            verify_backfilled(backfill, applied, "Apply output")
        except ValueError as error:
            raise LocalizationError(str(error)) from None

    def _enemy_registry_evidence(self, workset_snapshot):
        """Bind the staged registry to Apply's receipt and freeze it as Receipt evidence.

        Returns the extra Receipt arguments and the registry bytes to publish, or
        ((), None) when no registry was staged.
        """
        if not self.enemy_registry_staged:
            return (), None
        try:
            workset = json.loads(workset_snapshot.decode("utf-8-sig"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            raise LocalizationError("enemy registry: workset snapshot is invalid JSON") from None
        new = (workset.get("new") or {}).get("enemyRegistry") if isinstance(workset, dict) else None
        applied = (workset.get("apply") or {}).get("enemyRegistry") if isinstance(workset, dict) else None
        if not isinstance(new, dict) or not isinstance(applied, dict):
            raise LocalizationError("enemy registry: Apply produced no enemy registry output")
        staged = self.stage / self.enemy_registry
        if _normalized_workset_path(new.get("path"), self.root) != _normalized_workset_path(staged, self.root):
            raise LocalizationError("enemy registry: workset NEW registry path differs from the staged registry")
        raw_new_path = self.artifacts / ENEMY_REGISTRY_NEW
        try:
            raw_new = raw_new_path.read_bytes()
            output = staged.read_bytes()
        except OSError:
            raise LocalizationError("enemy registry: unable to read the staged registry") from None
        raw_sha256 = hashlib.sha256(raw_new).hexdigest()
        if new.get("sha256") != raw_sha256 or applied.get("inputSha256") != raw_sha256:
            raise LocalizationError("enemy registry: workset input differs from the raw NEW registry")
        output_size = applied.get("outputSize")
        if (applied.get("outputSha256") != hashlib.sha256(output).hexdigest()
                or isinstance(output_size, bool) or output_size != len(output)):
            raise LocalizationError("enemy registry: staged registry differs from Apply outputSha256")
        merged = self.artifacts / ENEMY_REGISTRY_MERGED
        merged.write_bytes(output)
        return ("-EnemyRegistryNewPath", raw_new_path, "-EnemyRegistryMergedPath", merged), output

    def _apply_terminology(self, frozen_workset, request, nexus_id, file_id, frozen_new):
        relative_path = f"{self.mod_path}/{self.relative}"
        path_hash = hashlib.sha256(relative_path.encode("utf-8")).hexdigest()[:16]
        artifacts = self.run / "artifacts" / "localization" / path_hash
        artifacts.mkdir(parents=True)
        request_path = self.run / "artifacts" / "terminology-request.json"
        request_path.write_bytes(request.raw)
        new, merged = artifacts / "new.lua", artifacts / "merged.lua"
        new.write_bytes(frozen_new)
        staged = self.stage / self.relative
        if staged.read_bytes() != frozen_new:
            raise LocalizationError("staged terminology NEW differs from frozen source")
        verify_resume(frozen_workset, read_json(self.workset), actor="staged workset")
        options = (
            "-TerminologyRequestPath", request_path, "-ExpectedNexusId", nexus_id, "-ExpectedMainFileId", file_id,
            "-WorksetPath", self.workset, "-RepositoryRoot", self.root, "-ExpectedBaseOid", self.base_oid,
            "-ExpectedModRelativePath", self.mod_path, "-NewPath", new,
        )
        result = self.powershell("Apply-LocalizationWorkset", *options)
        if not isinstance(result, dict) or result.get("result") != "passed":
            raise LocalizationError("terminology Apply did not pass")
        require_coverage_v2(result, "terminology Apply")
        proof = result.get(TERMINOLOGY_CORRECTION)
        verify_terminology_proof(proof, request, frozen_new, {
            "nexusId": nexus_id, "fileId": file_id, "baseOid": self.base_oid, "modRelativePath": self.mod_path,
            "localizationRelativePath": relative_path, "sourceId": self.source_id,
        })
        proof_bytes = canonical_json(proof)

        def verify_artifacts():
            if request_path.read_bytes() != request.raw or new.read_bytes() != frozen_new:
                raise LocalizationError("Skill changed frozen terminology inputs")
            saved = read_json(self.workset)
            verify_resume(frozen_workset, saved, actor="Skill")
            applied = saved.get("apply")
            if not isinstance(applied, dict) or canonical_json(applied.get(TERMINOLOGY_CORRECTION)) != proof_bytes:
                raise LocalizationError("workset lacks matching terminology Apply proof")

        verify_artifacts()
        workset_snapshot, workset_sha256, workset_path = self._snapshot_workset_for_receipt()
        applied = staged.read_bytes()
        merged.write_bytes(applied)
        checked = self.powershell("Test-LocalizationWorksetReceipt", *options,
                                  "-RunRoot", self.run, "-MergedPath", merged)
        if not isinstance(checked, dict) or checked.get("result") != "passed":
            raise LocalizationError("terminology Receipt did not pass")
        require_coverage_v2(checked, "terminology Receipt")
        localized_source_lint_keys = self._localized_source_lint_keys_from_receipt(
            workset_snapshot, workset_sha256, workset_path, checked,
        )
        if canonical_json(checked.get(TERMINOLOGY_CORRECTION)) != proof_bytes:
            raise LocalizationError("terminology Receipt proof differs from Apply proof")
        verify_artifacts()
        raw_output = merged.read_bytes()
        if raw_output != applied:
            raise LocalizationError("Skill changed merged terminology bytes during Receipt")
        raw_sha256 = checked.get("outputSha256")
        if raw_sha256 != hashlib.sha256(raw_output).hexdigest():
            raise LocalizationError("terminology Receipt outputSha256 does not match the raw merged bytes")
        self.localized_source_lint_keys = localized_source_lint_keys
        return raw_output, TerminologyEvidence(request.raw, proof, raw_sha256)
