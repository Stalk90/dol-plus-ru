import json
import plistlib
import sys
import zipfile
from argparse import Namespace
from pathlib import Path


sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "scripts"))

import check_versions  # noqa: E402
import release  # noqa: E402
import verify_release  # noqa: E402


def test_bump_build():
    version = {"app": {"version": "1.2.3", "build": 7}}
    assert release.bump_version(Namespace(bump="build", version=None), version) == ("1.2.3", 8)


def test_bump_patch():
    version = {"app": {"version": "1.2.3", "build": 7}}
    assert release.bump_version(Namespace(bump="patch", version=None), version) == ("1.2.4", 8)


def test_bump_minor():
    version = {"app": {"version": "1.2.3", "build": 7}}
    assert release.bump_version(Namespace(bump="minor", version=None), version) == ("1.3.0", 8)


def test_explicit_version_keeps_bump_semantics():
    version = {"app": {"version": "1.2.3", "build": 7}}
    assert release.bump_version(Namespace(bump="patch", version="2.0.0"), version) == ("2.0.0", 8)


def test_simulate_updates_all_files():
    release.simulate(Namespace(bump="patch", version=None))


def test_parse_checksums():
    text = (
        "a" * 64 + "  DoLPlusLauncher.ipa\n"
        + "b" * 64 + " *DoLPlus_iOS_RU.zip\n"
        + "not a checksum line\n"
    )
    parsed = verify_release.parse_checksums(text)
    assert parsed["DoLPlusLauncher.ipa"] == "a" * 64
    assert parsed["DoLPlus_iOS_RU.zip"] == "b" * 64


def test_parse_time_utc():
    parsed = verify_release.parse_time("2026-12-11T22:53:11Z")
    assert parsed.tzinfo is not None
    assert (parsed.year, parsed.month, parsed.day, parsed.hour) == (2026, 12, 11, 22)


def test_ipa_metadata(tmp_path):
    ipa = tmp_path / "app.ipa"
    info = {
        "CFBundleShortVersionString": "1.9.1",
        "CFBundleVersion": "12",
        "CFBundleIdentifier": "com.stalker.dolplusru",
    }
    with zipfile.ZipFile(ipa, "w") as archive:
        archive.writestr("Payload/DoLPlusLauncher.app/Info.plist", plistlib.dumps(info))
    parsed = verify_release.ipa_metadata(ipa)
    assert parsed["CFBundleShortVersionString"] == "1.9.1"
    assert parsed["CFBundleVersion"] == "12"


def test_resolved_bundle_id_placeholder(tmp_path, monkeypatch):
    (tmp_path / "project.yml").write_text(
        "settings:\n  base:\n    PRODUCT_BUNDLE_IDENTIFIER: com.example.app\n",
        encoding="utf-8",
    )
    monkeypatch.setattr(check_versions, "ROOT", tmp_path)
    assert check_versions.resolved_bundle_id({"CFBundleIdentifier": "$(PRODUCT_BUNDLE_IDENTIFIER)"}) == "com.example.app"
    assert check_versions.resolved_bundle_id({"CFBundleIdentifier": "com.real.id"}) == "com.real.id"


def _minimal_repo(tmp_path: Path) -> None:
    (tmp_path / "Support").mkdir()
    version = {
        "app": {"version": "1.0.0", "build": 1},
        "game": {"version": "0.5.12.11", "build": 74},
        "releasedAt": "2026-12-11T00:00:00Z",
    }
    (tmp_path / "version.json").write_text(json.dumps(version), encoding="utf-8")
    info = {
        "CFBundleShortVersionString": "1.0.0",
        "CFBundleVersion": "1",
        "CFBundleIdentifier": "com.example.app",
    }
    (tmp_path / "Support" / "Info.plist").write_bytes(plistlib.dumps(info))
    source = {
        "apps": [
            {
                "name": "App",
                "bundleIdentifier": "com.example.app",
                "developerName": "Dev",
                "subtitle": "Sub",
                "localizedDescription": "Desc",
                "iconURL": "https://example.com/icon.png",
                "category": "utilities",
                "version": "1.0.0",
                "versionDate": "2026-12-11T00:00:00Z",
                "downloadURL": "https://example.com/DoLPlusLauncher.ipa",
                "size": 123,
                "minOSVersion": "15.0",
                "versions": [
                    {
                        "version": "1.0.0",
                        "date": "2026-12-11T00:00:00Z",
                        "size": 123,
                    }
                ],
            }
        ]
    }
    (tmp_path / "source.json").write_text(json.dumps(source), encoding="utf-8")
    (tmp_path / "README.md").write_text("game 0.5.12.11", encoding="utf-8")


def test_check_versions_ok(tmp_path, monkeypatch):
    _minimal_repo(tmp_path)
    monkeypatch.setattr(check_versions, "ROOT", tmp_path)
    assert check_versions.collect_errors() == []


def test_check_versions_detects_mismatch(tmp_path, monkeypatch):
    _minimal_repo(tmp_path)
    version = json.loads((tmp_path / "version.json").read_text(encoding="utf-8"))
    version["app"]["build"] = 99
    (tmp_path / "version.json").write_text(json.dumps(version), encoding="utf-8")
    monkeypatch.setattr(check_versions, "ROOT", tmp_path)
    errors = check_versions.collect_errors()
    assert any("CFBundleVersion" in error for error in errors)
