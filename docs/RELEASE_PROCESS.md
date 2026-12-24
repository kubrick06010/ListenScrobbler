# Release Process

ListenScrobbler releases are published by GitHub Actions from version tags.

## Repository Prerequisite

Publish releases only from the new single GitHub repository:

- `kubrick06010/ListenScrobbler`

The previous `OpenScrobbler` repository was removed during the rebrand. Do not
push release tags, release assets, or documentation links to that old remote.
Before a release, verify:

```bash
git remote -v
```

The remote should point to `ListenScrobbler`, and the release tag should be
created from the validated `main` branch.

## Pre-Release Checklist

- [ ] CI is green on the `main` commit to be tagged, including the "macOS
      release build", "iOS build", and "Xcode project matches project.yml" jobs.
- [ ] `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` are raised in
      `project.yml` and the project is regenerated.
- [ ] `CHANGELOG.md` has a section for the version, with today's date. The
      release notes are made from it.
- [ ] [`PRIVACY.md`](PRIVACY.md) and [`USER_GUIDE.md`](USER_GUIDE.md) match any
      change to stored data, network requests, permissions, or installation.
- [ ] The Release build plays, detects, and submits a track from Music and from
      Spotify, after macOS asks for permission. Only a person can check this: the
      hardened runtime blocks the players without the entitlement in
      `scripts/ListenScrobbler.release.entitlements`.
- [ ] Upgrading from the previous release keeps the account, queue, and vaults.
- [ ] The tag does not exist yet. Never move or reuse a published tag.

## Normal Flow

1. Update `MARKETING_VERSION` in `project.yml`.
2. Update `CURRENT_PROJECT_VERSION` in `project.yml` if the build number should advance.
   iOS may override these settings in the `ListenScrobbleriOS` target when its
   first-release version differs from the macOS line.
3. Regenerate the Xcode project if `project.yml` changed:

   ```bash
   xcodegen generate
   ```

   CI regenerates the project and fails if the result differs. Use the XcodeGen
   version set as `XCODEGEN_VERSION` in `.github/workflows/ci.yml`. To move to a
   newer one, change that value and its SHA-256 and commit the regenerated
   project together.

4. Add a new section to `CHANGELOG.md` using the version number without `v`:

   ```markdown
   ## 1.1.8 - YYYY-MM-DD
   ```

5. Update public documentation when release behavior, architecture, or supported workflows changed:

   - `README.md`
   - `ROADMAP.md`
   - `docs/ENGINEERING_PRACTICES.md`
   - integration docs under `docs/`

6. Run build and tests locally:

   ```bash
   xcodebuild build \
     -project ListenScrobbler.xcodeproj \
     -scheme ListenScrobbler \
     -destination 'platform=macOS'
   ```

   ```bash
   xcodebuild test \
     -project ListenScrobbler.xcodeproj \
     -scheme ListenScrobbler \
     -destination 'platform=macOS'
   ```

   For UI-affecting releases, also run the signed macOS UI target and the iOS
   Simulator UI target:

   ```bash
   xcodebuild test \
     -project ListenScrobbler.xcodeproj \
     -scheme ListenScrobbler \
     -destination 'platform=macOS' \
     -only-testing:ListenScrobblerUITests
   ```

   ```bash
   xcodebuild test \
     -project ListenScrobbler.xcodeproj \
     -scheme ListenScrobbleriOS \
     -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
     -only-testing:ListenScrobbleriOSUITests
   ```

7. Open a release pull request and merge it after review, unless this is the
   first import into the new repository.
8. Create and push the release tag from the validated `main` commit:

   ```bash
   git tag -a v1.1.8 -m "ListenScrobbler 1.1.8"
   git push origin v1.1.8
   ```

The `Release` workflow then does the rest. It stops, and publishes nothing, if
any step fails.

## What The Workflow Does

The `build` job runs with read-only access to the repository. It:

1. accepts only tags like `v1.2.3`, and checks out that tag;
2. fails if the tag differs from the `MARKETING_VERSION` of the macOS app;
3. runs the macOS tests and builds the Release app;
4. signs it with `scripts/sign-macos-app.sh`: hardened runtime, and only the
   Apple events entitlement needed to read Music and Spotify;
5. with Apple credentials, uses a Developer ID and notarizes and staples the app
   (`scripts/notarize-macos-app.sh`);
6. zips the app, unzips it again, and runs `scripts/verify-macos-app.sh` on the
   result. It fails on an invalid signature, a missing hardened runtime, a wrong
   version, or the `get-task-allow` entitlement, which would let other processes
   read the app's memory, where the ListenBrainz token is;
7. writes the SHA-256 file and the release notes, which say whether the app is
   notarized.

The `publish` job is the only one that can write to the repository. It runs no
project code: it checks the SHA-256 and creates the GitHub release.

The CI job "macOS release build" runs the same signing and checks on every pull
request, without Apple credentials.

You can run the checks on any app:

```bash
scripts/verify-macos-app.sh path/to/ListenScrobbler.app 1.1.8
```

## Release Assets

- `ListenScrobbler-<version>-macOS.zip`
- `ListenScrobbler-<version>-macOS.zip.sha256`

## Manual Re-run

If the tag exists but publishing failed, re-run the failed workflow run, or run
the `Release` workflow manually with the existing tag, such as `v1.1.8`. If the
release already exists, its files are replaced, so do not do this after people
have started to download it; publish a new version instead.

The workflow uses the scripts in the tag. Tags up to `v1.1.7` do not have them
and cannot be published again. If a script in the tag is broken, fix it and
publish a new version.

## Developer ID And Notarization

Without Apple credentials the app is signed ad-hoc: the signature protects its
contents, but does not say who made it. macOS blocks the first launch, and the
[user guide](USER_GUIDE.md#open-it-the-first-time) explains how to open it.

An ad-hoc signed app with the hardened runtime can load only Apple's libraries.
If a framework or dynamic library is ever embedded, `sign-macos-app.sh` stops,
because the app could not start.

To notarize, a paid Apple Developer Program membership is needed. Add these
repository secrets, all of them; the workflow fails if only some are set:

| Secret | Value |
| --- | --- |
| `MACOS_CERTIFICATE_P12_BASE64` | "Developer ID Application" certificate with its private key, exported as `.p12` and encoded with `base64` |
| `MACOS_CERTIFICATE_PASSWORD` | Password of the `.p12` file |
| `NOTARY_KEY_P8` | Contents of the App Store Connect API key file (`.p8`) |
| `NOTARY_KEY_ID` | Key ID of that API key |
| `NOTARY_ISSUER_ID` | Issuer ID shown above the list of API keys |

The first release that uses them needs a close look, because this path cannot be
tested without the credentials.

## GitHub Settings

These are not in the repository. An owner has to turn them on, under Settings:

- **Branch protection for `main`** (Rules > Rulesets, or Branches): require a
  pull request and these status checks, and block force pushes and deletion:
  "macOS tests", "macOS release build", "iOS build", and "Xcode project matches
  project.yml".
- **Tag protection** (Rules > Rulesets): for `v*`, block updates and deletion,
  so that a published version cannot change.
- **Private vulnerability reporting** (Advanced Security): gives reporters the
  button described in [`SECURITY.md`](../SECURITY.md).
- **Dependabot alerts and security updates** (Advanced Security). Monthly updates
  of the pinned actions are already set up in `.github/dependabot.yml`.
- **Actions permissions** (Actions > General): read-only default workflow
  permissions, and require actions to be pinned to a full-length commit SHA.

## iOS Release Track

iOS is not published by the current GitHub Actions workflow. Before tagging an
iOS release or TestFlight build:

1. Refresh Apple Developer credentials in Xcode.
2. Run `tools/ios_device_validation.sh` against a paired physical iPhone.
3. Complete the beta gate in `docs/IOS_DEVELOPMENT_PATH.md`.
4. Capture current-build device traces under `tmp/device-traces/`.
5. Archive/sign through Xcode or a future CI workflow with App Store Connect
   credentials.

Before publishing an iOS `1.0.0` release candidate, repeat hardware validation
for manual submission, Music library baseline/delta behavior, duplicate
prevention, retry persistence, and current device traces.

## Future Automation

- Turn on notarization by adding the secrets above once an Apple Developer
  Program membership is available.
- Add a version-bump workflow once the project has a stable branching/review policy.
