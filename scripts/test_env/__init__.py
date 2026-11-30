"""Resolve and validate the repository's pinned test tools."""

import getpass
import json
import os
from pathlib import Path
import platform
import shutil
import stat
import subprocess


CONFIG_PATH = Path(__file__).resolve().parents[2] / "config" / "test-environment.json"
INSTALL_COMMAND = "pwsh -NoProfile -File scripts/test_env/Install-LuaJIT.ps1"


def _load_config(config):
    if config is None:
        return json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
    if isinstance(config, (str, os.PathLike)):
        return json.loads(Path(config).read_text(encoding="utf-8"))
    return config


def _tool_root(config, environ):
    settings = config["toolRoot"]
    override = environ.get(settings["environmentOverride"])
    if override:
        return Path(override).expanduser()
    default = settings.get("windows") if os.name == "nt" else settings.get(platform.system().lower())
    return Path(default).expanduser() if default else None


def resolve_luajit(config=None, environ=os.environ):
    """Resolve LuaJIT by explicit override, managed ToolRoot, then PATH."""
    executable, _ = _resolve_luajit(_load_config(config), environ)
    return executable


def _resolve_luajit(settings, environ):
    luajit = settings["luajit"]
    explicit = environ.get(luajit["environmentOverride"])
    if explicit:
        candidate = Path(explicit).expanduser()
        if candidate.is_file():
            return str(candidate.resolve()), None

    tool_root = _tool_root(settings, environ)
    if tool_root is not None:
        executable = "luajit.exe" if os.name == "nt" else "luajit"
        candidate = tool_root / "luajit" / luajit["commit"] / executable
        if candidate.is_file():
            return str(candidate.resolve()), candidate

    found = shutil.which("luajit", path=environ.get("PATH"))
    return (str(Path(found).resolve()) if found else None), None


def resolve_luajit_with_receipt(config=None, environ=os.environ):
    """從同一次解析取得 LuaJIT 執行檔與可用的本機安裝收據。"""
    executable, managed = _resolve_luajit(_load_config(config), environ)
    if managed is not None:
        try:
            tool_root = managed.parents[2]
            absolute_root = tool_root.resolve()
            expected = absolute_root / managed.relative_to(tool_root)
            if Path(executable).parent.name == managed.parent.name and os.path.samefile(executable, expected):
                receipt = absolute_root / "install-receipt.json"
                if stat.S_ISREG(receipt.lstat().st_mode):
                    return executable, str(receipt)
        except OSError:
            pass
    return executable, None


def resolve_luajit_receipt(config=None, environ=os.environ):
    """回傳受管理 LuaJIT 的絕對收據路徑（如有）。"""
    _, receipt = resolve_luajit_with_receipt(config, environ)
    return receipt


def validate_skill_luajit_pin(skill_root, config=None):
    """Require the MOD build and Skill scanner to agree on the LuaJIT pin."""
    path = Path(skill_root) / "skills/auto-update-darktide-mod/assets/luajit-pin.json"
    expected = _load_config(config)["luajit"]
    try:
        pin = _load_config(path)
        recorded = pin["luajit"]
        if pin["schemaVersion"] != 1 or not isinstance(recorded, dict):
            raise ValueError("unsupported LuaJIT pin schema")
    except (OSError, ValueError, KeyError, TypeError) as error:
        raise ValueError(f"無法讀取 Skill LuaJIT pin {path}：{error}") from error
    for field in ("commit", "expectedVersion"):
        if recorded.get(field) != expected[field]:
            raise ValueError(
                f"LuaJIT pin {field} 不一致：MOD {expected[field]}，Skill {recorded.get(field)}"
            )


def _first_line(completed):
    output = completed.stdout or completed.stderr or ""
    return output.splitlines()[0].strip() if output.splitlines() else ""


def check(config=None, environ=os.environ, run=subprocess.run):
    """Return machine-readable evidence for the pinned LuaJIT environment."""
    settings = _load_config(config)
    expected = settings["luajit"]["expectedVersion"]
    executable, receipt = resolve_luajit_with_receipt(settings, environ)
    actual = "找不到 LuaJIT"
    version = None
    status = "BLOCKED"

    if executable:
        try:
            completed = run([executable, "-v"], capture_output=True, text=True, check=False)
            actual = _first_line(completed) or f"luajit -v 結束碼 {completed.returncode}，無版本輸出"
            version = actual
            if completed.returncode == 0 and actual.startswith(expected):
                status = "READY"
        except OSError as error:
            actual = f"無法執行 LuaJIT：{error}"

    override = settings["luajit"]["environmentOverride"]
    remediation = ""
    if status == "BLOCKED":
        remediation = (
            f"執行 `{INSTALL_COMMAND}`，或將 `{override}` 設為符合固定版本的 LuaJIT 可執行檔。"
        )
    checks = [{
        "id": "luajit",
        "status": status,
        "expected": expected,
        "actual": actual,
        "remediation": remediation,
    }]
    if "SKILL_ROOT" in environ:
        pin_check = {
            "id": "skill-luajit-pin",
            "status": "READY",
            "expected": "commit 與 expectedVersion 和 MOD 設定一致",
            "actual": "一致",
            "remediation": "",
        }
        try:
            validate_skill_luajit_pin(environ["SKILL_ROOT"], settings)
        except ValueError as error:
            pin_check.update(status="BLOCKED", actual=str(error),
                             remediation="確認 SKILL_ROOT 指向固定的 Skill checkout，並核對兩端 pin。")
        checks.append(pin_check)
    tool_root = _tool_root(settings, environ)
    return {
        "schemaVersion": 1,
        "report": "darktide-mods-test-environment-v1",
        "result": "READY" if all(check["status"] == "READY" for check in checks) else "BLOCKED",
        "checks": checks,
        "environment": {
            "os": platform.platform(),
            "python": platform.python_version(),
            "luajit": {
                "path": executable,
                "version": version,
                "receipt": receipt,
                "integrity": ("receipt available (not verified by this check)" if receipt
                              else "no receipt (no integrity evidence)"),
            },
            "toolRoot": str(tool_root.resolve()) if tool_root else None,
            "user": getpass.getuser(),
        },
    }
