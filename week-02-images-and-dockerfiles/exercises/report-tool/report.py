#!/usr/bin/env python3
"""Tiny CLI used to practise ENTRYPOINT + CMD.

The point of this tool is not what it computes. It is that a containerized CLI
should behave exactly like the native binary:

    report-tool --help
    docker run week02-report:1.0 --help        <- must be identical in spirit
"""

import argparse
import json
import os
import platform
import sys
from datetime import datetime, timezone


def build_report() -> dict:
    return {
        "generated_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "hostname": platform.node(),
        "python_version": platform.python_version(),
        "machine": platform.machine(),
        "pid": os.getpid(),
        "environment": os.environ.get("APP_ENV", "development"),
    }


def render(report: dict, fmt: str) -> str:
    if fmt == "json":
        return json.dumps(report, indent=2)
    width = max(len(k) for k in report)
    return "\n".join(f"{k.ljust(width)}  {v}" for k, v in report.items())


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="report-tool",
        description="Print a small environment report. Used to practise container CLI ergonomics.",
    )
    parser.add_argument(
        "--format",
        choices=("text", "json"),
        default="text",
        help="output format (default: text)",
    )
    parser.add_argument(
        "--fail",
        action="store_true",
        help="exit with code 3, to practise reading container exit codes",
    )
    parser.add_argument("--version", action="version", version="report-tool 1.0.0")

    args = parser.parse_args(argv)

    if args.fail:
        print("deliberate failure requested", file=sys.stderr)
        return 3

    print(render(build_report(), args.format))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
