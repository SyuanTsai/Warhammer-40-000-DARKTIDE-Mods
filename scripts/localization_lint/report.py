"""彙整存續驗證結果及 GitHub Actions 輸出。"""

from collections import Counter
from contextlib import contextmanager
from dataclasses import dataclass
import os
from pathlib import Path
import re
import sys


DETAIL_LIMIT = 50


@dataclass(frozen=True)
class Unverified:
    subject: str
    reason: str
    strict_failure: bool = True


_LINE_NUMBER = re.compile(r"第 \d+ 行 ?")


def identity(path, item):
    """增量 strict 的穩定鍵：檔案、key 路徑與欄位、類別與正規化後的運算式；不含行號（SYP-736）。"""
    return path, _LINE_NUMBER.sub("", item.subject), _LINE_NUMBER.sub("", item.reason)


def _describes_base(item):
    """比對時針對 OLD 欄位產生的診斷（「舊版欄位」）描述的是 base 既有的動態值，不是 PR 新增的寫法。"""
    return " 舊版欄位 " in item.subject


def _single_line(text):
    return text.replace("\r", r"\r").replace("\n", r"\n")


def _actions_message(text):
    return text.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


class LintReport:
    def __init__(self, *, strict_dynamic=False, strict_new_dynamic=False):
        full = os.environ.get("LOCALIZATION_LINT_STRICT_DYNAMIC") == "1" or strict_dynamic
        # 完整 strict 優先：環境變數或 --strict-dynamic 不會被增量模式放寬。
        self.strict_new_only = strict_new_dynamic and not full
        self.strict_dynamic = full or strict_new_dynamic
        self.verified = 0
        self.unverified = []
        self.failed = 0
        self.baselines = {}
        self.touched = []
        self._sources = []
        self._counted = 0
        self._strict = None

    def record_unverified(self, path, item, *, revision=None):
        location = f"{revision} {path}" if revision else path
        self.unverified.append((location, item))
        self._sources.append((path, revision))
        if self.strict_dynamic and item.strict_failure and not self.strict_new_only:
            self.failed += 1

    def record_baseline(self, path, items):
        """base 在 merge-base 上即時算出的 NOT VERIFIED 多重集合；None 表示算不出來，該檔退回完整 strict。"""
        self.baselines[path] = None if items is None else Counter(identity(path, item) for item in items)

    def record_touched(self, path, item):
        self.touched.append((path, item))

    def _strict_items(self):
        if self._strict is not None:
            return self._strict
        items = [(location, item, path, revision)
                 for (location, item), (path, revision) in zip(self.unverified, self._sources)
                 if item.strict_failure]
        if self.strict_new_only:
            remaining, new = {}, []
            for entry in items:
                location, item, path, revision = entry
                if revision == "OLD" or _describes_base(item):
                    continue  # base 本身的內容一律是既有項目。
                baseline = self.baselines.get(path)
                if baseline is None:
                    new.append(entry)  # 新檔或 base 算不出來：完整 strict。
                    continue
                counter = remaining.setdefault(path, Counter(baseline))
                key = identity(path, item)
                if counter[key] > 0:
                    counter[key] -= 1
                else:
                    new.append(entry)
            items = new
        self._strict = items
        return items

    def finalize(self):
        """增量 strict 只在全部檔案記錄完後才知道哪些是新增；回傳新增的失敗數。"""
        if not self.strict_new_only:
            return 0
        added = len(self._strict_items()) - self._counted
        self._counted += added
        self.failed += added
        return added

    @staticmethod
    def detail(path, item):
        return _single_line(f"NOT VERIFIED {path} {item.subject}：{item.reason}")

    def strict_errors(self):
        if not self.strict_dynamic:
            return []
        self.finalize()
        strict_items = [(location, item) for location, item, _, _ in self._strict_items()]
        label = "嚴格動態檢查（新增的無法驗證寫法）" if self.strict_new_only else "嚴格動態檢查"
        errors = [f"{label}：{self.detail(path, item)}" for path, item in strict_items[:DETAIL_LIMIT]]
        total = len(strict_items)
        if total > DETAIL_LIMIT:
            errors.append(f"嚴格動態檢查共 {total} 項，另有 {total - DETAIL_LIMIT} 項未列出")
        return errors

    def emit(self):
        self.finalize()
        total = len(self.unverified)
        details = self.unverified[:DETAIL_LIMIT]
        touched = [f"{path} {item.subject}" for path, item in self.touched]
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
                        if touched:
                            summary.write(f"\n本 PR 觸及 {len(touched)} 個無法驗證的既有項目，需人工核對：\n\n"
                                          + "".join(f"- `{line}`\n" for line in touched[:DETAIL_LIMIT]))
                except OSError as error:
                    print(f"無法寫入 GitHub Actions 步驟摘要：{error}", file=sys.stderr)
        print(f"存續驗證摘要：已驗證 {self.verified} 個欄位；NOT VERIFIED {total} 項；失敗 {self.failed} 項",
              file=sys.stderr)
        for path, item in details:
            print(self.detail(path, item), file=sys.stderr)
        if touched:
            print(f"本 PR 觸及 {len(touched)} 個無法驗證的既有項目，需人工核對：", file=sys.stderr)
            for line in touched[:DETAIL_LIMIT]:
                print(_single_line(f"需人工核對 {line}"), file=sys.stderr)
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
