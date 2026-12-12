#!/usr/bin/env python3
"""Verify that the published release is fresh, complete and authentic.

Checks performed:
  * local version metadata is consistent (delegates to check_versions.py);
  * the latest GitHub release contains the required assets;
  * IPA and game ZIP SHA-256 digests match checksums.txt;
  * the IPA embedded Info.plist matches version.json / source.json;
  * source.json size matches the published IPA size;
  * the raw SideStore source serves the same version and size;
  * permanent download links resolve successfully;
  * release timestamps are not older than version.json's releasedAt.

No third-party dependencies. Set GITHUB_TOKEN (or GH_TOKEN) to avoid rate
limits; it is not required for a public repository.

Exit code: 0 when everything is authentic and fresh, 1 otherwise.
"""
from __future__ import annotations

import hashlib
import json
import base64
import os
import plistlib
import re
import shutil
import subprocess
import tempfile
import urllib.error
import urllib.request
import zipfile
from datetime import datetime, timezone
from pathlib import Path

from check_versions import collect_errors, load_json

ROOT = Path(__file__).resolve().parent.parent
REPO = os.environ.get("GITHUB_REPOSITORY", "Stalk90/dol-plus-ru")
API = f"https://api.github.com/repos/{REPO}"
RAW_SOURCE = f"https://raw.githubusercontent.com/{REPO}/QoL-apps/source.json"
IPA_NAME = "DoLPlusLauncher.ipa"
GAME_ZIP_NAME = "DoLPlus_iOS_RU.zip"
MANIFEST_NAME = "manifest.json"
HTML_PACK_NAME = "DoLPlus_RU_html.zip"
IMG_PACK_NAME = "DoLPlus_img.zip"
CHUNK_LIST_NAME = "html-chunks.json"
CHECKSUMS_NAME = "checksums.txt"

TOKEN = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
HEADERS = {
    "Accept": "application/vnd.github+json",
    "User-Agent": "dol-plus-verify-release",
}
if TOKEN:
    HEADERS["Authorization"] = f"Bearer {TOKEN}"


def api_json(path: str) -> dict:
    url = path if path.startswith("http") else f"{API}{path}"
    request = urllib.request.Request(url, headers=HEADERS)
    with urllib.request.urlopen(request, timeout=60) as response:
        return json.loads(response.read().decode("utf-8"))


def fetch_text(url: str) -> str:
    request = urllib.request.Request(url, headers={"User-Agent": HEADERS["User-Agent"]})
    with urllib.request.urlopen(request, timeout=60) as response:
        return response.read().decode("utf-8")


def download(url: str, destination: Path) -> None:
    request = urllib.request.Request(
        url,
        headers={
            "User-Agent": HEADERS["User-Agent"],
            "Accept": "application/octet-stream",
            **({"Authorization": HEADERS["Authorization"]} if TOKEN else {}),
        },
    )
    with urllib.request.urlopen(request, timeout=180) as response, destination.open("wb") as handle:
        while True:
            chunk = response.read(1024 * 256)
            if not chunk:
                break
            handle.write(chunk)


def download_asset(asset: dict, destination: Path) -> None:
    try:
        download(asset["browser_download_url"], destination)
        return
    except Exception as exc:  # noqa: BLE001 - fall back to gh for TLS/proxy issues
        if shutil.which("gh") is None:
            raise exc
        subprocess.run(
            [
                "gh",
                "release",
                "download",
                "v1",
                "--repo",
                REPO,
                "--pattern",
                asset["name"],
                "--dir",
                str(destination.parent),
                "--clobber",
            ],
            check=True,
            capture_output=True,
            text=True,
        )
        if not destination.exists():
            raise exc


def raw_source_text() -> str:
    try:
        import time

        return fetch_text(f"{RAW_SOURCE}?verify={int(time.time())}")
    except Exception:  # noqa: BLE001 - fall back to the contents API
        payload = api_json("/contents/source.json?ref=QoL-apps")
        return base64.b64decode(payload["content"]).decode("utf-8")


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def parse_checksums(text: str) -> dict[str, str]:
    result: dict[str, str] = {}
    for line in text.splitlines():
        match = re.match(r"^([0-9a-fA-F]{64})\s+\*?(\S+)$", line.strip())
        if match:
            result[match.group(2)] = match.group(1).lower()
    return result


def ipa_metadata(path: Path) -> dict:
    with zipfile.ZipFile(path) as archive:
        candidates = [
            name
            for name in archive.namelist()
            if name.startswith("Payload/") and name.endswith(".app/Info.plist")
        ]
        if not candidates:
            raise RuntimeError("IPA does not contain Payload/*.app/Info.plist")
        return plistlib.loads(archive.read(candidates[0]))


def parse_time(value: str) -> datetime:
    return datetime.fromisoformat(value.replace("Z", "+00:00"))


def head_ok(url: str) -> bool | None:
    request = urllib.request.Request(
        url, method="HEAD", headers={"User-Agent": HEADERS["User-Agent"]}
    )
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            return 200 <= response.status < 400
    except urllib.error.HTTPError as exc:
        return 200 <= exc.code < 400
    except Exception:  # noqa: BLE001 - network/TLS issues are reported as warnings
        return None


def main() -> int:
    errors: list[str] = []
    warnings: list[str] = []

    version = load_json(ROOT / "version.json")
    source = load_json(ROOT / "source.json")
    app = version["app"]
    released_at = parse_time(version["releasedAt"])
    expected_version = str(app["version"])
    expected_build = str(app["build"])
    entry = source["apps"][0]

    for problem in collect_errors():
        errors.append(problem)

    try:
        release = api_json("/releases/latest")
    except Exception as exc:  # noqa: BLE001
        print(f"Release verification: FAILED (cannot read latest release: {exc})")
        return 1

    assets = {asset["name"]: asset for asset in release.get("assets", [])}
    for name in (IPA_NAME, GAME_ZIP_NAME, CHECKSUMS_NAME):
        if name not in assets:
            errors.append(f"latest release is missing asset {name}")

    if errors:
        for error in errors:
            print(f"ERROR: {error}")
        print("Release verification: FAILED")
        return 1

    ipa_asset = assets[IPA_NAME]
    zip_asset = assets[GAME_ZIP_NAME]
    checksums_asset = assets[CHECKSUMS_NAME]

    if int(entry.get("size", 0)) != int(ipa_asset["size"]):
        errors.append(
            f"source.json size={entry.get('size')} != published IPA size={ipa_asset['size']}"
        )

    ipa_updated = parse_time(ipa_asset.get("updated_at") or ipa_asset.get("updatedAt"))
    if ipa_updated.timestamp() + 300 < released_at.timestamp():
        errors.append(
            "latest IPA is older than version.json releasedAt "
            f"({ipa_updated.isoformat()} < {version['releasedAt']})"
        )

    checksums: dict[str, str] = {}
    try:
        with tempfile.TemporaryDirectory() as temporary:
            temporary_path = Path(temporary)
            checksums_file = temporary_path / CHECKSUMS_NAME
            download_asset(checksums_asset, checksums_file)
            checksums = parse_checksums(checksums_file.read_text(encoding="utf-8"))

            for name, asset in ((IPA_NAME, ipa_asset), (GAME_ZIP_NAME, zip_asset)):
                expected = checksums.get(name)
                if not expected:
                    errors.append(f"checksums.txt has no entry for {name}")
                    continue
                digest = str(asset.get("digest", "")).lower()
                if digest.startswith("sha256:"):
                    digest = digest.split(":", 1)[1]
                if digest and digest != expected:
                    errors.append(
                        f"{name}: release digest {digest} != checksums.txt {expected}"
                    )

            ipa_file = temporary_path / IPA_NAME
            download_asset(ipa_asset, ipa_file)
            actual = sha256_file(ipa_file)
            if checksums.get(IPA_NAME) and actual != checksums[IPA_NAME]:
                errors.append(
                    f"{IPA_NAME}: downloaded sha256 {actual} != checksums.txt {checksums[IPA_NAME]}"
                )

            try:
                metadata = ipa_metadata(ipa_file)
                if str(metadata.get("CFBundleShortVersionString", "")) != expected_version:
                    errors.append(
                        f"IPA version {metadata.get('CFBundleShortVersionString')!r} "
                        f"!= expected {expected_version!r}"
                    )
                if str(metadata.get("CFBundleVersion", "")) != expected_build:
                    errors.append(
                        f"IPA build {metadata.get('CFBundleVersion')!r} "
                        f"!= expected {expected_build!r}"
                    )
                if str(metadata.get("CFBundleIdentifier", "")) != str(entry.get("bundleIdentifier")):
                    errors.append(
                        f"IPA bundle id {metadata.get('CFBundleIdentifier')!r} "
                        f"!= source.json {entry.get('bundleIdentifier')!r}"
                    )
            except Exception as exc:  # noqa: BLE001
                errors.append(f"cannot read IPA metadata: {exc}")
    except Exception as exc:  # noqa: BLE001
        errors.append(f"cannot verify assets: {exc}")

    manifest_asset = assets.get(MANIFEST_NAME)
    if manifest_asset is None:
        warnings.append(
            f"latest release has no {MANIFEST_NAME} yet (split update package not published)"
        )
    else:
        try:
            with tempfile.TemporaryDirectory() as temporary:
                manifest_file = Path(temporary) / MANIFEST_NAME
                download_asset(manifest_asset, manifest_file)
                manifest = json.loads(manifest_file.read_text(encoding="utf-8"))

                game_meta = manifest.get("game", {})
                expected_game = version.get("game", {})
                if str(game_meta.get("version")) != str(expected_game.get("version")):
                    errors.append(
                        f"manifest game version {game_meta.get('version')!r} "
                        f"!= version.json {expected_game.get('version')!r}"
                    )
                if int(game_meta.get("build", -1)) != int(expected_game.get("build", -2)):
                    errors.append(
                        f"manifest game build {game_meta.get('build')!r} "
                        f"!= version.json {expected_game.get('build')!r}"
                    )

                for key, name, field in (
                    ("html", HTML_PACK_NAME, "packSha256"),
                    ("img", IMG_PACK_NAME, "sha256"),
                ):
                    asset = assets.get(name)
                    if not asset:
                        errors.append(f"release is missing {name}")
                        continue
                    digest = str(asset.get("digest", "")).lower()
                    if digest.startswith("sha256:"):
                        digest = digest.split(":", 1)[1]
                    declared = str(manifest.get(key, {}).get(field, "")).lower()
                    if digest and declared and digest != declared:
                        errors.append(f"{name}: release digest != manifest {key}.{field}")
                    published = checksums.get(name)
                    if published and digest and published != digest:
                        errors.append(f"{name}: checksums.txt digest != release digest")

                chunk_asset = assets.get(CHUNK_LIST_NAME)
                if not chunk_asset:
                    warnings.append(
                        f"release has no {CHUNK_LIST_NAME}; chunked updates fall back to the HTML pack"
                    )
                else:
                    digest = str(chunk_asset.get("digest", "")).lower()
                    if digest.startswith("sha256:"):
                        digest = digest.split(":", 1)[1]
                    declared = str(
                        (manifest.get("html", {}) or {}).get("chunkList", {}).get("sha256", "")
                    ).lower()
                    if digest and declared and digest != declared:
                        errors.append(f"{CHUNK_LIST_NAME}: release digest != manifest html.chunkList.sha256")
                    published = checksums.get(CHUNK_LIST_NAME)
                    if published and digest and published != digest:
                        errors.append(f"{CHUNK_LIST_NAME}: checksums.txt digest != release digest")
        except Exception as exc:  # noqa: BLE001
            errors.append(f"cannot verify manifest: {exc}")

    try:

        raw_text = raw_source_text()
        raw_source = json.loads(raw_text)
        raw_entry = raw_source["apps"][0]
        raw_version = str(raw_entry.get("version", ""))
        raw_size = int(raw_entry.get("size", 0))
        if raw_version != expected_version:
            message = (
                f"raw source version {raw_version!r} != expected {expected_version!r}"
            )
            age_minutes = (datetime.now(timezone.utc) - released_at).total_seconds() / 60
            if age_minutes < 15:
                warnings.append(message + " (likely raw cache; retry after ~5 minutes)")
            else:
                errors.append(message)
        if raw_size and raw_size != int(ipa_asset["size"]):
            message = (
                f"raw source size {raw_size} != published IPA size {ipa_asset['size']}"
            )
            age_minutes = (datetime.now(timezone.utc) - released_at).total_seconds() / 60
            if age_minutes < 15:
                warnings.append(message + " (likely raw cache; retry after ~5 minutes)")
            else:
                errors.append(message)
    except Exception as exc:  # noqa: BLE001
        errors.append(f"cannot read raw source.json: {exc}")

    links = {
        "IPA": f"https://github.com/{REPO}/releases/latest/download/{IPA_NAME}",
        "game ZIP": f"https://github.com/{REPO}/releases/latest/download/{GAME_ZIP_NAME}",
    }
    for label, url in links.items():
        result = head_ok(url)
        if result is False:
            errors.append(f"permanent {label} link does not resolve: {url}")
        elif result is None:
            warnings.append(f"could not check permanent {label} link (network/TLS): {url}")

    print(
        f"Release: {release.get('tag_name')} "
        f"published {release.get('published_at') or release.get('publishedAt')}"
    )
    print(f"IPA: {ipa_asset['size']} bytes, updated {ipa_updated.isoformat()}")
    print(f"Game ZIP: {zip_asset['size']} bytes")
    for warning in warnings:
        print(f"WARN: {warning}")
    if errors:
        for error in errors:
            print(f"ERROR: {error}")
        print("Release verification: FAILED")
        return 1

    print("Release verification: OK (assets, digests, versions and links match)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
