# Release process

## Standard release (one command)

```bash
python scripts/release.py
```

This bumps the patch version by default. Use `--bump build` only for a
rebuild that should keep the same marketing version, or `--bump minor` for a
feature release.

This performs the full flow:

1. checks that the working tree is clean;
2. bumps `version.json` (`app.build` by default, or `--bump patch/minor`,
   or `--version X.Y.Z`);
3. updates `Support/Info.plist` and `source.json` from `version.json`;
4. runs `scripts/check_versions.py`;
5. commits and pushes `QoL-apps`;
6. triggers `build-ios.yml` and waits for it;
7. downloads `DoLPlusLauncher-ipa`, verifies the embedded Info.plist;
8. uploads the IPA to release `v1` with `--clobber`;
9. uploads `checksums.txt` (SHA-256 of IPA, game ZIP, manifest and packs);
10. writes the real IPA size into `source.json`, commits and pushes;
11. runs `scripts/verify_release.py` and prints the permanent links.

Do not edit version fields by hand in only one file. If the tree is dirty,
commit or stash first.

## Manual release (fallback)

1. Update `version.json` (`app.version`, `app.build`, `releasedAt`);
2. `python scripts/check_versions.py` (will fail until step 3);
3. update `Support/Info.plist` and `source.json` from `version.json`
   (`release.py` does this automatically);
4. commit and push;
5. `gh workflow run build-ios.yml --repo Stalk90/dol-plus-ru --ref QoL-apps`;
6. `gh run watch <RUN_ID> --repo Stalk90/dol-plus-ru --exit-status`;
7. `gh run download <RUN_ID> --repo Stalk90/dol-plus-ru --name DoLPlusLauncher-ipa --dir <dir>`;
8. verify the IPA plist (`CFBundleShortVersionString`, `CFBundleVersion`);
9. `gh release upload v1 <ipa> --repo Stalk90/dol-plus-ru --clobber`;
10. update `source.json` `size` in both places and push;
11. upload `checksums.txt` with the IPA, game ZIP, manifest and pack digests;
12. run `python scripts/verify_release.py`.

## Game package release (split assets)

The game assets are built in `E:\AI_projects\dol+` and uploaded to the same `v1` release:

```powershell
cd E:\AI_projects\dol+
python final_build.py         # rebuild the HTML
copy D:\Games\DoLPlus\game\DoLPlus_0.5.12.11.html `
     D:\Games\DoLPlus\game\iPhone_package\DoLPlus_iOS\DoLPlus_RU.html
python make_ios_zip.py        # legacy full ZIP for launcher <= 1.9.1
python build_game_packs.py --upload   # manifest + html pack + img pack + chunks
gh release upload v1 <new DoLPlus_iOS_RU.zip> --repo Stalk90/dol-plus-ru --clobber
python tools\update_artifacts.py
python tools\verify_artifacts.py
```

After a game-only release, refresh `checksums.txt` in the `v1` release with the
current asset digests (IPA, `DoLPlus_iOS_RU.zip`, `manifest.json`,
`DoLPlus_RU_html.zip`, `DoLPlus_img.zip`, `html-chunks.json`), otherwise
`verify_artifacts.py` fails on the old game ZIP hash. Update `paths.json`
(`game.build`, `game.zip`), the launcher `version.json` (`game.build`) and
`CURRENT.md`/`README` numbers in the same change.

`manifest.json` is the contract with the launcher: bumping the game must update
`html.sha256` (and `img.sha256` when art changed) or the app will keep
reporting an update. Launcher code only trusts hashes from the manifest.
Changed HTML chunks are fetched from the raw `DoLPlus_RU.html` asset, so keep it
published alongside the manifest; `--upload` skips the image pack when its
digest is unchanged.

## Dry runs and tests

```bash
python scripts/release.py --dry-run   # print the next version
python scripts/release.py --simulate  # update a temp copy and verify all files
python -m pytest                      # Python tests
ruff check scripts tests              # lint
```

`--simulate` does not touch the repository, GitHub or the release.

## Versioning rules

- `app.version` — `MAJOR.MINOR.PATCH`; `app.build` always increments.
- `game.version`/`game.build` — upstream DoL+ version and RU build number
  (for example `0.5.12.11`, build `74`).
- Git tags: `app-<version>-b<build>` and `game-<version>-r<build>`.
- `releasedAt` is an ISO-8601 UTC timestamp set when the release starts.

## Invariants

- Latest release tag: `v1` (permanent links depend on it).
- Asset names: `DoLPlusLauncher.ipa`, `DoLPlus_iOS_RU.zip` (legacy full
  package), `manifest.json`, `DoLPlus_RU.html` (raw, for Range reads),
  `DoLPlus_RU_html.zip`, `DoLPlus_img.zip`, `checksums.txt`.
- `source.json` `apps[0].size` (and `versions[0].size`) equals the IPA size.
- `source.json` `version` equals `version.json` app version.
- Bundle ID `com.stalker.dolplusru` and game path
  `Documents/game/DoLPlus_RU.html` never change.
- Markdown links stay in the source `description` and app/version
  descriptions so SideStore "About" remains useful.

## Freshness and authenticity automation

- `.github/workflows/validate.yml` runs on push/PR: compiles scripts and checks
  version consistency.
- `.github/workflows/healthcheck.yml` runs daily and on demand:
  - reads the latest GitHub release;
  - verifies `checksums.txt` against release asset digests;
  - downloads the IPA and compares its SHA-256 and embedded plist;
  - compares `source.json` size with the published IPA;
  - checks the raw source version/size (warns during the 5-minute CDN cache);
  - checks that permanent download links resolve;
  - fails if the release is older than `releasedAt`.
- Run the same checks locally with:

```bash
python scripts/verify_release.py
```

Set `GITHUB_TOKEN` (or `GH_TOKEN`) to avoid API rate limits.

## Documentation policy

English files are canonical: `README.md`, `AGENTS.md`, `CHANGELOG.md`,
`RELEASE.md`, `docs/ai/*`. Russian files (`README.ru.md`, `QA.md`) are
user-facing copies updated when their content changes.
