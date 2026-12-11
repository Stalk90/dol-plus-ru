#!/usr/bin/env python3
"""Validate version consistency across version.json, Info.plist and source.json.

This is the single local check used by CI (`validate.yml`) and by the release
script before publishing. It does not contact the network.

Exit code: 0 when all checks pass, 1 otherwise.
"""
from __future__ import annotations

import json
import plistlib
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

REQUIRED_SOURCE_APP_KEYS = (
    "name",
    "bundleIdentifier",
    "developerName",
    "subtitle",
    "localizedDescription",
    "iconURL",
    "category",
    "version",
    "versionDate",
    "downloadURL",
    "size",
    "minOSVersion",
    "versions",
)


def load_json(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def resolved_bundle_id(info: dict) -> str:
    value = str(info.get("CFBundleIdentifier", ""))
    if not value.startswith("$("):
        return value
    project = (ROOT / "project.yml").read_text(encoding="utf-8")
    match = re.search(r"PRODUCT_BUNDLE_IDENTIFIER:\s*(\S+)", project)
    return match.group(1) if match else value


def collect_errors() -> list[str]:
    errors: list[str] = []

    try:
        version = load_json(ROOT / "version.json")
        info = plistlib.loads((ROOT / "Support" / "Info.plist").read_bytes())
        source = load_json(ROOT / "source.json")
    except Exception as exc:  # noqa: BLE001 - report anything as a validation error
        return [f"cannot read metadata files: {exc}"]

    app = version.get("app") or {}
    game = version.get("game") or {}
    app_version = str(app.get("version", ""))
    try:
        app_build = int(app.get("build", 0))
    except (TypeError, ValueError):
        app_build = 0
    game_version = str(game.get("version", ""))
    game_build = game.get("build", 0)

    if not app_version:
        errors.append("version.json: app.version is empty")
    if app_build <= 0:
        errors.append("version.json: app.build must be a positive integer")
    if not game_version:
        errors.append("version.json: game.version is empty")
    if not version.get("releasedAt"):
        errors.append("version.json: releasedAt is missing")

    info_version = str(info.get("CFBundleShortVersionString", ""))
    info_build = str(info.get("CFBundleVersion", ""))
    if info_version != app_version:
        errors.append(
            f"Info.plist CFBundleShortVersionString={info_version!r} "
            f"!= version.json app.version={app_version!r}"
        )
    if info_build != str(app_build):
        errors.append(
            f"Info.plist CFBundleVersion={info_build!r} "
            f"!= version.json app.build={app_build}"
        )

    apps = source.get("apps")
    if not isinstance(apps, list) or not apps:
        errors.append("source.json: apps must be a non-empty list")
        return errors

    entry = apps[0]
    for key in REQUIRED_SOURCE_APP_KEYS:
        if key not in entry:
            errors.append(f"source.json: apps[0].{key} is missing")

    bundle_id = str(entry.get("bundleIdentifier", ""))
    expected_bundle_id = resolved_bundle_id(info)
    if bundle_id != expected_bundle_id:
        errors.append(
            f"source.json bundleIdentifier={bundle_id!r} "
            f"!= Info.plist/project bundle id={expected_bundle_id!r}"
        )

    if str(entry.get("version", "")) != app_version:
        errors.append(
            f"source.json apps[0].version={entry.get('version')!r} "
            f"!= version.json app.version={app_version!r}"
        )

    size = entry.get("size")
    if not isinstance(size, int) or size <= 0:
        errors.append("source.json: apps[0].size must be a positive integer")

    download_url = str(entry.get("downloadURL", ""))
    if not download_url.endswith("/DoLPlusLauncher.ipa"):
        errors.append("source.json: downloadURL must end with /DoLPlusLauncher.ipa")

    versions = entry.get("versions")
    if not isinstance(versions, list) or not versions:
        errors.append("source.json: apps[0].versions must be a non-empty list")
    else:
        latest = versions[0]
        if str(latest.get("version", "")) != app_version:
            errors.append(
                f"source.json versions[0].version={latest.get('version')!r} "
                f"!= version.json app.version={app_version!r}"
            )
        if not isinstance(latest.get("size"), int) or latest.get("size", 0) <= 0:
            errors.append("source.json: versions[0].size must be a positive integer")

    if game_version not in ROOT.joinpath("README.md").read_text(encoding="utf-8"):
        # README is allowed to lag, but a mismatch usually means a forgot-to-update
        # entry. Keep it a warning-only check by printing instead of failing.
        print(
            f"WARN: README.md does not mention game version {game_version} "
            f"(build {game_build}); update the docs when convenient."
        )

    return errors


def main() -> int:
    errors = collect_errors()
    if errors:
        print("Version consistency: FAILED")
        for error in errors:
            print(f"  - {error}")
        return 1

    version = load_json(ROOT / "version.json")
    app = version["app"]
    game = version["game"]
    print(
        "Version consistency: OK "
        f"(app {app['version']} build {app['build']}, "
        f"game {game['version']} build {game['build']})"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
