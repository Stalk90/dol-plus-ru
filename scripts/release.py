#!/usr/bin/env python3
"""One-command release for the DoL+ RU launcher.

What it does:
  1. bumps version.json (build by default; optionally patch/minor or explicit);
  2. writes the same version into Support/Info.plist and source.json;
  3. commits and pushes the bump;
  4. triggers the GitHub Actions build and waits for it;
  5. downloads the IPA and verifies the embedded Info.plist;
  6. uploads the IPA and a checksums.txt asset to the latest release;
  7. writes the real IPA size back into source.json and pushes it;
  8. runs scripts/verify_release.py.

Usage (from the repository root):
    python scripts/release.py
    python scripts/release.py --bump patch
    python scripts/release.py --version 2.0.0
    python scripts/release.py --bump build --no-verify

Requires: git, gh (authenticated), python 3.9+.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import time
import zipfile
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPO = "Stalk90/dol-plus-ru"
BRANCH = "QoL-apps"
RELEASE_TAG = "v1"
WORKFLOW = "build-ios.yml"
ARTIFACT = "DoLPlusLauncher-ipa"
IPA_NAME = "DoLPlusLauncher.ipa"
GAME_ZIP_NAME = "DoLPlus_iOS_RU.zip"
MANIFEST_NAME = "manifest.json"
HTML_PACK_NAME = "DoLPlus_RU_html.zip"
IMG_PACK_NAME = "DoLPlus_img.zip"
CHUNK_LIST_NAME = "html-chunks.json"
CHECKSUMS_NAME = "checksums.txt"


def run(command: list[str], *, capture: bool = False) -> str:
    result = subprocess.run(
        command,
        cwd=ROOT,
        text=True,
        capture_output=capture,
        check=False,
    )
    if result.returncode != 0:
        if capture and result.stdout:
            print(result.stdout)
        if capture and result.stderr:
            print(result.stderr, file=sys.stderr)
        raise SystemExit(f"command failed ({result.returncode}): {' '.join(command)}")
    return (result.stdout or "").strip()


def read_json(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def write_json(path: Path, data: dict) -> None:
    path.write_text(
        json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )


def bump_version(args: argparse.Namespace, version: dict) -> tuple[str, int]:
    current = str(version["app"]["version"])
    build = int(version["app"]["build"]) + 1

    if args.version:
        return args.version, build

    parts = current.split(".")
    while len(parts) < 3:
        parts.append("0")
    major, minor, patch = (int(part) for part in parts[:3])

    if args.bump == "patch":
        return f"{major}.{minor}.{patch + 1}", build
    if args.bump == "minor":
        return f"{major}.{minor + 1}.0", build
    return current, build


def update_info_plist(version: str, build: int) -> None:
    path = ROOT / "Support" / "Info.plist"
    data = plistlib.loads(path.read_bytes())
    data["CFBundleShortVersionString"] = version
    data["CFBundleVersion"] = str(build)
    path.write_bytes(plistlib.dumps(data, fmt=plistlib.FMT_XML, sort_keys=False))


def update_source(version: str, released_at: str) -> None:
    path = ROOT / "source.json"
    source = read_json(path)
    day = released_at[:10] + "T00:00:00Z"
    entry = source["apps"][0]
    entry["version"] = version
    entry["versionDate"] = day
    if entry.get("versions"):
        entry["versions"][0]["version"] = version
        entry["versions"][0]["date"] = day
    write_json(path, source)


def update_readme(version: str, build: int) -> None:
    path = ROOT / "README.md"
    if path.is_file():
        text = path.read_text(encoding="utf-8")
        text = re.sub(
            r"Current app version: \*\*[^*]+\*\*",
            f"Current app version: **{version} (build {build})**",
            text,
        )
        path.write_text(text, encoding="utf-8")

    russian = ROOT / "README.ru.md"
    if russian.is_file():
        text = russian.read_text(encoding="utf-8")
        text = re.sub(
            r"Версия приложения: \*\*[^*]+\*\*",
            f"Версия приложения: **{version} (build {build})**",
            text,
        )
        russian.write_text(text, encoding="utf-8")


def wait_for_run(head_sha: str) -> str:
    started = time.time()
    while time.time() - started < 180:
        raw = run(
            [
                "gh",
                "run",
                "list",
                "--repo",
                REPO,
                "--workflow",
                WORKFLOW,
                "--limit",
                "5",
                "--json",
                "databaseId,headSha,createdAt,status",
            ],
            capture=True,
        )
        for item in json.loads(raw or "[]"):
            if item.get("headSha") == head_sha:
                return str(item["databaseId"])
        time.sleep(10)
    raise SystemExit("could not find the triggered workflow run")


def ipa_metadata(path: Path) -> dict:
    with zipfile.ZipFile(path) as archive:
        candidates = [
            name
            for name in archive.namelist()
            if name.startswith("Payload/") and name.endswith(".app/Info.plist")
        ]
        if not candidates:
            raise SystemExit("IPA does not contain Payload/*.app/Info.plist")
        return plistlib.loads(archive.read(candidates[0]))


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def release_assets() -> dict:
    raw = run(
        [
            "gh",
            "release",
            "view",
            RELEASE_TAG,
            "--repo",
            REPO,
            "--json",
            "assets",
        ],
        capture=True,
    )
    return {asset["name"]: asset for asset in json.loads(raw)["assets"]}


def simulate(args: argparse.Namespace) -> int:
    """Exercise the version/source updates in a temporary copy."""
    global ROOT
    original_root = ROOT
    with tempfile.TemporaryDirectory() as temporary:
        root = Path(temporary)
        (root / "Support").mkdir()
        for relative in ("version.json", "source.json", "README.md", "project.yml"):
            shutil.copy2(original_root / relative, root / relative)
        shutil.copy2(original_root / "Support" / "Info.plist", root / "Support" / "Info.plist")

        ROOT = root
        try:
            version = read_json(root / "version.json")
            version["app"]["version"], version["app"]["build"] = bump_version(args, version)
            version["releasedAt"] = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
            write_json(root / "version.json", version)

            app_version = str(version["app"]["version"])
            app_build = int(version["app"]["build"])
            update_info_plist(app_version, app_build)
            update_source(app_version, version["releasedAt"])
            update_readme(app_version, app_build)

            info = plistlib.loads((root / "Support" / "Info.plist").read_bytes())
            source = read_json(root / "source.json")
            readme = (root / "README.md").read_text(encoding="utf-8")
            assert info["CFBundleShortVersionString"] == app_version
            assert str(info["CFBundleVersion"]) == str(app_build)
            assert source["apps"][0]["version"] == app_version
            assert source["apps"][0]["versions"][0]["version"] == app_version
            assert f"**{app_version} (build {app_build})**" in readme
        finally:
            ROOT = original_root

    print(f"Simulation OK: {app_version} (build {app_build})")
    print("Updated in temp copy: version.json, Support/Info.plist, source.json, README.md")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Release DoL+ RU launcher")
    parser.add_argument(
        "--bump",
        choices=("build", "patch", "minor"),
        default="patch",
        help="version bump (default: patch; use build for a rebuild without a version change)",
    )
    parser.add_argument("--version", help="explicit app version, e.g. 2.0.0")
    parser.add_argument(
        "--no-verify", action="store_true", help="skip verify_release.py at the end"
    )
    parser.add_argument(
        "--dry-run", action="store_true", help="show the next version and exit"
    )
    parser.add_argument(
        "--simulate",
        action="store_true",
        help="run the version/source updates in a temp copy and exit",
    )
    args = parser.parse_args()

    if args.dry_run:
        planned = read_json(ROOT / "version.json")
        version, build = bump_version(args, planned)
        print(f"Next release: {version} (build {build})")
        return 0

    if args.simulate:
        return simulate(args)

    if shutil.which("gh") is None:
        raise SystemExit("gh CLI is required")

    if run(["git", "status", "--porcelain"], capture=True) != "":
        raise SystemExit("working tree is dirty; commit or stash changes first")

    version_path = ROOT / "version.json"
    version = read_json(version_path)
    version["app"]["version"], version["app"]["build"] = bump_version(args, version)
    version["releasedAt"] = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    app_version = str(version["app"]["version"])
    app_build = int(version["app"]["build"])
    write_json(version_path, version)

    update_info_plist(app_version, app_build)
    update_source(app_version, version["releasedAt"])
    update_readme(app_version, app_build)

    run([sys.executable, str(ROOT / "scripts" / "check_versions.py")])
    run([sys.executable, str(ROOT / "scripts" / "check_docs.py")])

    run(["git", "add", "version.json", "Support/Info.plist", "source.json", "README.md", "README.ru.md"])
    run(["git", "commit", "-m", f"release: app {app_version} ({app_build})"])
    run(["git", "push", "origin", BRANCH])
    head_sha = run(["git", "rev-parse", "HEAD"], capture=True)
    if not head_sha:
        raise SystemExit("cannot read HEAD commit")

    print(f"Triggering {WORKFLOW} for {head_sha[:8]}...")
    run(["gh", "workflow", "run", WORKFLOW, "--repo", REPO, "--ref", BRANCH])
    run_id = wait_for_run(head_sha)
    run(["gh", "run", "watch", run_id, "--repo", REPO, "--exit-status"])

    with tempfile.TemporaryDirectory() as temporary:
        temporary_path = Path(temporary)
        run(
            [
                "gh",
                "run",
                "download",
                run_id,
                "--repo",
                REPO,
                "--name",
                ARTIFACT,
                "--dir",
                str(temporary_path),
            ]
        )
        ipa = temporary_path / IPA_NAME
        if not ipa.exists():
            raise SystemExit(f"artifact does not contain {IPA_NAME}")

        metadata = ipa_metadata(ipa)
        if str(metadata.get("CFBundleShortVersionString")) != app_version:
            raise SystemExit("IPA version does not match version.json")
        if str(metadata.get("CFBundleVersion")) != str(app_build):
            raise SystemExit("IPA build does not match version.json")

        ipa_sha = sha256_file(ipa)
        run(["gh", "release", "upload", RELEASE_TAG, str(ipa), "--repo", REPO, "--clobber"])

        assets = release_assets()
        sizes = {name: int(asset["size"]) for name, asset in assets.items()}
        if IPA_NAME not in assets:
            raise SystemExit("uploaded IPA is not visible in the release")
        if sizes[IPA_NAME] != ipa.stat().st_size:
            raise SystemExit("published IPA size differs from the local file")

        zip_sha = str(assets.get(GAME_ZIP_NAME, {}).get("digest", "")).split(":")[-1]
        checksums = f"{ipa_sha}  {IPA_NAME}\n"
        if zip_sha and len(zip_sha) == 64:
            checksums += f"{zip_sha}  {GAME_ZIP_NAME}\n"
        for name in (MANIFEST_NAME, HTML_PACK_NAME, IMG_PACK_NAME, CHUNK_LIST_NAME):
            digest = str(assets.get(name, {}).get("digest", "")).split(":")[-1]
            if digest and len(digest) == 64:
                checksums += f"{digest}  {name}\n"
        checksums_file = temporary_path / CHECKSUMS_NAME
        checksums_file.write_text(checksums, encoding="ascii")
        run(
            [
                "gh",
                "release",
                "upload",
                RELEASE_TAG,
                str(checksums_file),
                "--repo",
                REPO,
                "--clobber",
            ]
        )

        source_path = ROOT / "source.json"
        source = read_json(source_path)
        source["apps"][0]["size"] = sizes[IPA_NAME]
        if source["apps"][0].get("versions"):
            source["apps"][0]["versions"][0]["size"] = sizes[IPA_NAME]
        write_json(source_path, source)

        # `releasedAt` is written before the upload and must stay there:
        # verify_release.py fails when the published IPA is older than it, and
        # rewriting it after the upload makes that comparison flaky by seconds.

        run([sys.executable, str(ROOT / "scripts" / "check_versions.py")])
        run([sys.executable, str(ROOT / "scripts" / "check_docs.py")])
        run(["git", "add", "source.json", "version.json"])
        run(["git", "commit", "-m", f"source: update size for {app_version}"])
        run(["git", "push", "origin", BRANCH])

    if not args.no_verify:
        run([sys.executable, str(ROOT / "scripts" / "verify_release.py")])

    print("Released:")
    print(f"  version: {app_version} ({app_build})")
    print(f"  IPA: https://github.com/{REPO}/releases/latest/download/{IPA_NAME}")
    print(f"  game: https://github.com/{REPO}/releases/latest/download/{GAME_ZIP_NAME}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
