#!/usr/bin/env python3
"""Check that the canonical English docs and their Russian copies exist.

Policy: English docs are the working source of truth; Russian files are
user-facing copies updated when needed. This script only enforces presence and
cross-links, not full translation sync.
"""
from __future__ import annotations

import json
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

REQUIRED_ENGLISH = (
    "README.md",
    "AGENTS.md",
    "CHANGELOG.md",
    "RELEASE.md",
    "docs/ai/ARCHITECTURE.md",
    "docs/ai/TROUBLESHOOTING.md",
)
REQUIRED_RUSSIAN = ("README.ru.md", "QA.md")


def last_commit_timestamp(relative: str) -> int | None:
    try:
        result = subprocess.run(
            ["git", "log", "-1", "--format=%ct", "--", relative],
            cwd=ROOT,
            text=True,
            capture_output=True,
            check=False,
        )
    except OSError:
        return None
    value = (result.stdout or "").strip()
    return int(value) if value.isdigit() else None


def main() -> int:
    errors: list[str] = []

    for name in REQUIRED_ENGLISH:
        if not (ROOT / name).is_file():
            errors.append(f"missing English doc: {name}")
    for name in REQUIRED_RUSSIAN:
        if not (ROOT / name).is_file():
            errors.append(f"missing Russian doc: {name}")

    if (ROOT / "QA.md").is_file():
        text = (ROOT / "QA.md").read_text(encoding="utf-8")
        if "docs/ai/TROUBLESHOOTING.md" not in text:
            errors.append("QA.md must link to docs/ai/TROUBLESHOOTING.md")
    if (ROOT / "README.ru.md").is_file():
        text = (ROOT / "README.ru.md").read_text(encoding="utf-8")
        if "README.md" not in text:
            errors.append("README.ru.md must link to README.md")
    if (ROOT / "AGENTS.md").is_file():
        text = (ROOT / "AGENTS.md").read_text(encoding="utf-8")
        if "COLD_START.md" not in text:
            errors.append("AGENTS.md must link to docs/ai/COLD_START.md")

    warnings: list[str] = []
    for english, russian in (
        ("docs/ai/TROUBLESHOOTING.md", "QA.md"),
        ("README.md", "README.ru.md"),
    ):
        english_ts = last_commit_timestamp(english)
        russian_ts = last_commit_timestamp(russian)
        if english_ts and russian_ts and english_ts > russian_ts:
            warnings.append(
                f"{russian} is older than {english}; update the Russian copy when user-facing content changed"
            )

    version_path = ROOT / "version.json"
    if version_path.is_file() and (ROOT / "README.md").is_file():
        version = json.loads(version_path.read_text(encoding="utf-8"))
        app_version = str(version.get("app", {}).get("version", ""))
        readme = (ROOT / "README.md").read_text(encoding="utf-8")
        if app_version and app_version not in readme:
            errors.append(
                f"README.md does not mention the current app version {app_version}"
            )

    if errors:
        print("Docs check: FAILED")
        for error in errors:
            print(f"  - {error}")
        return 1

    for warning in warnings:
        print(f"WARN: {warning}")

    print("Docs check: OK (English canonical docs and Russian copies present)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
