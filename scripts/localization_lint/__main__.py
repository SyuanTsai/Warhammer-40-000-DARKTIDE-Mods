"""Command-line entry point for localization Lua linting."""

import argparse
import subprocess
import sys

from . import LocalizationSyntaxError, lint_changes, lint_paths
from .report import LintReport
from .runtime import LocalizationValidationError, resolve_mood_types
from .skill_classification import (
    assert_classifications_match_requests, localized_source_keys_by_path, read_skill_classifications,
    write_skill_requests,
)


def git(*args, raw=False):
    result = subprocess.run(["git", *args], check=True, stdout=subprocess.PIPE).stdout
    return result if raw else result.decode("utf-8")


def _run_lint(args, localized_keys=None, *, defer_missing=False):
    report = LintReport(strict_dynamic=args.strict_dynamic, strict_new_dynamic=args.strict_new_dynamic)
    requests = []
    lint_error = None
    try:
        options = {"report": report}
        if args.mood_types is not None:
            options["mood_types"] = resolve_mood_types(args.mood_types)
        if args.diff:
            lint_changes(
                git, *args.diff, localized_source_keys_by_path=localized_keys,
                missing_translation_requests=requests,
                defer_missing_translation_errors=defer_missing, **options)
        else:
            lint_paths(args.paths, **options)
    except (LocalizationSyntaxError, LocalizationValidationError, OSError,
            subprocess.CalledProcessError, ValueError) as error:
        report.failed = report.failed or 1
        lint_error = error
    return report, requests, lint_error


def main(argv=None):
    parser = argparse.ArgumentParser(description="Lint changed *_localization.lua files with LuaJIT")
    parser.add_argument("paths", nargs="*")
    parser.add_argument("--diff", nargs=2, metavar=("BASE", "HEAD"))
    parser.add_argument("--mood-types", help="Override mood types used by localization validation")
    parser.add_argument("--strict-dynamic", action="store_true", help="Fail when changed dynamic localization is unverified")
    parser.add_argument("--strict-new-dynamic", action="store_true",
                        help="Fail only on unverified dynamic localization the PR adds, compared with the merge-base")
    parser.add_argument("--skill-request-out", help="Write structured missing-zh-tw requests for Skill classification")
    parser.add_argument("--skill-classifications", help="Apply exact, PR-bound Skill classifications from JSON")
    args = parser.parse_args(argv)
    if args.diff and args.paths:
        parser.error("--diff cannot be combined with positional paths")
    if args.strict_new_dynamic and not args.diff:
        parser.error("--strict-new-dynamic requires --diff BASE HEAD")
    if args.skill_request_out and args.skill_classifications:
        parser.error("--skill-request-out and --skill-classifications cannot be combined")
    if (args.skill_request_out or args.skill_classifications) and not args.diff:
        parser.error("Skill classification options require --diff BASE HEAD")

    classification_data = None
    classification_error = None
    if args.skill_classifications:
        try:
            pr_base, pr_head = args.diff
            merge_base = git("merge-base", pr_base, pr_head).strip()
            classification_data = read_skill_classifications(
                args.skill_classifications, pr_base_oid=pr_base, base_oid=merge_base, head_oid=pr_head)
        except (OSError, ValueError, subprocess.CalledProcessError) as error:
            classification_error = error

    candidate_keys = localized_source_keys_by_path(classification_data) if classification_data else None
    report, requests, lint_error = _run_lint(
        args, candidate_keys, defer_missing=bool(args.skill_request_out))
    if classification_data is not None:
        try:
            assert_classifications_match_requests(requests, classification_data)
        except ValueError as error:
            classification_error = error
            # Restore original missing-translation diagnostics after an exact-match failure.
            report, requests, lint_error = _run_lint(args)

    if args.skill_request_out:
        try:
            write_skill_requests(args.skill_request_out, requests)
        except (OSError, ValueError) as error:
            classification_error = classification_error or error
    if classification_error is not None:
        report.failed = report.failed or 1
        print(f"Skill classification rejected: {classification_error}", file=sys.stderr)
    if lint_error is not None:
        print(lint_error, file=sys.stderr)
    report.emit()
    return int(report.failed > 0)


if __name__ == "__main__":
    sys.exit(main())
