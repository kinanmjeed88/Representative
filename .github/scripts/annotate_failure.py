#!/usr/bin/env python3
"""Emit bounded CI annotations for the useful part of a failed command log.

GitHub Actions log downloads are not always available to repository users. This
helper keeps the normal command output intact and additionally publishes short,
line-numbered failure excerpts as workflow annotations. It never reads secrets
or executes the command whose log it receives.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path


ANSI = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
FAILURE = re.compile(
    r"(?:✗|Test failed:|Expected:|Actual:|error:|Error:|Exception|"
    r"FAILED|Compilation failed|\be:)",
    re.IGNORECASE,
)
MAX_ANNOTATIONS = 40
MAX_LINES_PER_ANNOTATION = 80
MAX_CHARS_PER_ANNOTATION = 12_000


def escaped(value: str) -> str:
    """Escape a GitHub workflow-command message without losing newlines."""
    return value.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def failure_ranges(lines: list[str]) -> list[tuple[int, int]]:
    indices = [index for index, line in enumerate(lines) if FAILURE.search(line)]
    if not indices:
        return [(max(0, len(lines) - 160), len(lines))]

    ranges: list[tuple[int, int]] = []
    for index in indices:
        start = max(0, index - 4)
        end = min(len(lines), index + 21)
        if ranges and start <= ranges[-1][1]:
            ranges[-1] = (ranges[-1][0], max(ranges[-1][1], end))
        else:
            ranges.append((start, end))
    return ranges


def main() -> int:
    if len(sys.argv) != 3:
        print("usage: annotate_failure.py LOG_FILE TITLE", file=sys.stderr)
        return 2

    log_path = Path(sys.argv[1])
    title = sys.argv[2]
    if not log_path.is_file():
        print(f"log file not found: {log_path}", file=sys.stderr)
        return 0

    text = ANSI.sub("", log_path.read_text(encoding="utf-8", errors="replace"))
    lines = text.splitlines()
    if not lines:
        lines = ["<empty log>"]

    annotations: list[str] = []
    for start, end in failure_ranges(lines):
        chunk_start = start
        while chunk_start < end and len(annotations) < MAX_ANNOTATIONS:
            chunk_end = min(end, chunk_start + MAX_LINES_PER_ANNOTATION)
            while chunk_end > chunk_start + 1:
                chunk = lines[chunk_start:chunk_end]
                if len("\n".join(chunk)) <= MAX_CHARS_PER_ANNOTATION:
                    break
                chunk_end -= 1
            chunk = lines[chunk_start:chunk_end]
            if len("\n".join(chunk)) > MAX_CHARS_PER_ANNOTATION:
                chunk = [chunk[0][:MAX_CHARS_PER_ANNOTATION]]
                chunk_end = chunk_start + 1
            message = "\n".join(
                f"{number + 1}: {line}"
                for number, line in enumerate(chunk, start=chunk_start)
            )
            annotations.append(
                f"::error title={escaped(title)}::"
                f"Log lines {chunk_start + 1}-{chunk_start + len(chunk)}%0A"
                f"{escaped(message)}"
            )
            chunk_start = chunk_end

    for annotation in annotations:
        print(annotation, flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
