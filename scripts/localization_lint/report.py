"""彙整存續驗證結果及 GitHub Actions 輸出。"""

from contextlib import contextmanager
from dataclasses import dataclass
import os
from pathlib import Path
import sys


DETAIL_LIMIT = 50


@dataclass(frozen=True)
class Unverified:
    subject: str
    reason: str
    strict_failure: bool = True


def _single_line(text):
    return text.replace("\r", r"\r").replace("\n", r"\n")


def _actions_message(text):
    return text.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


class LintReport:
    def __init__(self, *, strict_dynamic=False):
        self.strict_dynamic = strict_dynamic or os.environ.get("LOCALIZATION_LINT_STRICT_DYNAMIC") == "1"
        self.verified = 0
        self.unverified = []
        self.failed = 0

    def record_unverified(self, path, item, *, revision=None):
        location = f"{revision} {path}" if revision else path
        self.unverified.append((location, item))
        if self.strict_dynamic and item.strict_failure:
            self.failed += 1

    @staticmethod
    def detail(path, item):
        return _single_line(f"NOT VERIFIED {path} {item.subject}：{item.reason}")

    def strict_errors(self):
        if not self.strict_dynamic:
            return []
        strict_items = [(path, item) for path, item in self.unverified if item.strict_failure]
        errors = [f"嚴格動態檢查：{self.detail(path, item)}" for path, item in strict_items[:DETAIL_LIMIT]]
        total = len(strict_items)
        if total > DETAIL_LIMIT:
            errors.append(f"嚴格動態檢查共 {total} 項，另有 {total - DETAIL_LIMIT} 項未列出")
        return errors

    def emit(self):
        total = len(self.unverified)
        details = self.unverified[:DETAIL_LIMIT]
        if os.environ.get("GITHUB_ACTIONS") == "true":
            encoding = sys.stdout.encoding or "utf-8"
            for path, item in details:
                message = _actions_message(f"{path}: {item.subject}：{item.reason}")
                annotation = f"::warning title=NOT VERIFIED::{message}"
                print(annotation.encode(encoding, errors="backslashreplace").decode(encoding), flush=True)
            if summary_path := os.environ.get("GITHUB_STEP_SUMMARY"):
                try:
                    with Path(summary_path).open("a", encoding="utf-8") as summary:
                        summary.write("\n\n| 存續驗證結果 | 數量 |\n| --- | ---: |\n"
                                      f"| 已驗證欄位 | {self.verified} |\n| NOT VERIFIED | {total} |\n"
                                      f"| 失敗 | {self.failed} |\n")
                except OSError as error:
                    print(f"無法寫入 GitHub Actions 步驟摘要：{error}", file=sys.stderr)
        print(f"存續驗證摘要：已驗證 {self.verified} 個欄位；NOT VERIFIED {total} 項；失敗 {self.failed} 項",
              file=sys.stderr)
        for path, item in details:
            print(self.detail(path, item), file=sys.stderr)
        if total > DETAIL_LIMIT:
            print(f"NOT VERIFIED 共 {total} 項，另有 {total - DETAIL_LIMIT} 項未列出", file=sys.stderr)


@contextmanager
def lint_reporting(report):
    if report is not None:
        yield report
        return
    report = LintReport()
    try:
        yield report
    except Exception:
        report.failed = report.failed or 1
        raise
    finally:
        report.emit()
