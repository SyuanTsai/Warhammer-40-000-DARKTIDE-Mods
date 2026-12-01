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
from datetime import datetime, timezone
from functools import lru_cache
from pathlib import Path
from threading import Lock

from scripts import test_env

from .blocking import classify_workset_result, is_blocked_workset_result, is_ready_workset_result
from .loc_layout import literal_has_boundary_quote, unwrap_literal_outer_double_quotes
from .report import blocked_units
from .reviewed import (
    TERMINOLOGY_CORRECTION, TerminologyEvidence, canonical_json, verify_resume, verify_terminology_proof,
)
from .tree import is_localization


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

    def generate(self, new_files):
        locations = [path for path in new_files if is_localization(path)]
        if len(locations) != 1:
            raise LocalizationError("unsupported-localization-layout：須有唯一靜態本地化檔")
        self.relative = locations[0]
        staged = self.stage / self.relative
        staged.parent.mkdir(parents=True)
        self.artifacts.mkdir()
        staged.write_bytes(new_files[self.relative])
        (self.artifacts / "new.lua").write_bytes(new_files[self.relative])
        result = self.powershell(
            "New-LocalizationWorkset", "-RepositoryRoot", self.root, "-BaseOid", self.base_oid,
            "-ModRelativePath", self.mod_path, "-StagingModPath", self.stage,
            "-OutputPath", self.workset, "-SourceId", self.source_id, "-TranslationMode", "update",
        )
        if is_blocked_workset_result(result):
            raise LocalizationBlocked(classify_workset_result(result))
        if not is_ready_workset_result(result):
            raise LocalizationError("unsupported-localization-layout：Skill 無法建立靜態工作集")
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
        merged = self.artifacts / "merged.lua"
        shutil.copyfile(self.stage / self.relative, merged)
        checked = self.powershell(
            "Test-LocalizationWorksetReceipt", "-WorksetPath", self.workset,
            "-NewPath", self.artifacts / "new.lua", "-MergedPath", merged,
            "-RunRoot", self.run, "-RepositoryRoot", self.root,
            "-ExpectedBaseOid", self.base_oid, "-ExpectedModRelativePath", self.mod_path,
        )
        if checked.get("result") != "passed":
            raise LocalizationError("Receipt 未通過")
        return merged.read_bytes(), unquoted_keys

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
        applied = staged.read_bytes()
        merged.write_bytes(applied)
        checked = self.powershell("Test-LocalizationWorksetReceipt", *options,
                                  "-RunRoot", self.run, "-MergedPath", merged)
        if not isinstance(checked, dict) or checked.get("result") != "passed":
            raise LocalizationError("terminology Receipt did not pass")
        if canonical_json(checked.get(TERMINOLOGY_CORRECTION)) != proof_bytes:
            raise LocalizationError("terminology Receipt proof differs from Apply proof")
        verify_artifacts()
        raw_output = merged.read_bytes()
        if raw_output != applied:
            raise LocalizationError("Skill changed merged terminology bytes during Receipt")
        raw_sha256 = checked.get("outputSha256")
        if raw_sha256 != hashlib.sha256(raw_output).hexdigest():
            raise LocalizationError("terminology Receipt outputSha256 does not match the raw merged bytes")
        return raw_output, TerminologyEvidence(request.raw, proof, raw_sha256)
