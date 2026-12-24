# Instructions for coding agents

ListenScrobbler is a SwiftUI app for macOS and iOS that sends listens to
ListenBrainz. `CONTRIBUTING.md` and `docs/ENGINEERING_PRACTICES.md` apply to you
too. This file adds what is easy to miss.

## Where things are

- `Sources/Services`: playback detection, the queue, ListenBrainz, MusicBrainz.
- `Sources/UI` and `Sources/App`: the macOS app.
- `Sources/iOS`, `Sources/iOSWidgets`, and `Sources/Core/Mobile`: the iOS app.
- `Tests`: unit tests. Read `Tests/README.md` before adding one.
- `Resources`: the string catalogs and other bundled files.

The Linux and Windows versions live in `experimental/linux-port` and
`experimental/windows-port`. Open pull requests for them against those branches,
not `main`.

## Build and test

You need a Mac with Xcode to build the app or run its tests:

```bash
xcodebuild test \
  -project ListenScrobbler.xcodeproj \
  -scheme ListenScrobbler \
  -destination 'platform=macOS'
```

Without a Mac you cannot check that a change to the app compiles. Say so in the
pull request and wait for CI. Never write that something was tested when it was
not.

A CI job that ends with "The job was not acquired by Runner" never started:
GitHub had no Mac available. Run it again instead of changing code.

## Rules

- **Xcode project:** edit `project.yml`, never `ListenScrobbler.xcodeproj` by
  hand. After adding, moving, or removing a file, run `xcodegen generate` with
  the version set in `.github/workflows/ci.yml` and commit the result.
- **Dependencies:** the app uses no third-party packages. Ask before adding one.
- **Texts:** every text a person can see goes in `Resources/Localizable.xcstrings`
  in all the published languages. Outside SwiftUI views use
  `AppLocalization.string`. Remove entries that nothing uses any more. See
  `docs/LOCALIZATION.md`.
- **Accessibility:** use a `Button` for anything that can be clicked, not
  `onTapGesture`. Give icon-only buttons a label, and respect Reduce Motion.
- **Changelog:** describe changes people will notice under `## Unreleased` in
  `CHANGELOG.md`, adding that section if it is missing.

## Do not lose or invent listens

- A listen must be sent once. Do not count a track again after a pause, a restart,
  or a repeated player notification.
- Files written by older versions must still load. Never overwrite one that cannot
  be read.
- A listen belongs to the account that was connected when it was played. Never
  send it to another one.
- Cover changes to the queue, playback, or stored files with a test that fails
  without the change.

## Privacy

- This repository is public. Do not commit or post tokens, email addresses,
  ListenBrainz usernames, device identifiers, or paths from someone's computer.
- Tests must not use a real account, the real queue, or the network.
- All requests go through the session that follows the user's proxy settings. Do
  not use `URLSession.shared`.
- If the app contacts a new service or stores new data, update `docs/PRIVACY.md`.

## Pull requests

- One subject per pull request. Use `Closes #N` only if it resolves the whole
  issue.
- Fill in the template, including what you did not test.
- Do not merge, push to `main`, create tags, or publish releases. The maintainer
  does that.
