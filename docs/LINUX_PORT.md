# GNU/Linux Port — Feasibility Study (experimental)

Branch: `experimental/linux-port`. Status: **feasible for a headless
scrobbler (working and verified); a full GUI requires a new UI layer.**

## Verdict

| Layer | Portable? | Notes |
| --- | --- | --- |
| Domain models (`Track`, vault models) | Yes, unchanged | |
| ListenBrainz / MusicBrainz / artwork clients | Yes | Only needed `import FoundationNetworking` behind `#if canImport` |
| Offline queue (`ScrobbleQueueStore`) | Yes, unchanged | Same JSON job format as macOS |
| Player event normalization | Yes, unchanged | |
| Scrobble timing rules | Re-implemented | `DesktopScrobbleSession` mirrors `ScrobbleService` policy (50 % / 240 s cap / 30 s minimum) |
| Player detection | New adapter | MPRIS over D-Bus via `playerctl` |
| Localization | Shim | `LocalizedStringResource` / `String(localized:)` are Apple-only; English for now |
| `ScrobbleService` (3.7 k lines) | No | `@MainActor ObservableObject` (Combine) mixing UI state with workflows |
| SwiftUI / AppKit UI (~10.8 k lines) | No | SwiftUI, AppKit, WebKit, Charts do not exist on Linux |
| Compatibility adapter | Not attempted | CryptoKit → `swift-crypto` would make it portable |
| Vault stores, `AppLanguage`, mobile store | Not yet | Combine (`ObservableObject`/`@Published`); OpenCombine or `@Observable`-free stores would fix it |
| Launch at login | Replaced | systemd user unit (`Platforms/Linux/listenscrobbler.service`) |

## What was built

- `Package.swift`: SwiftPM manifest compiling the portable subset of `Sources/`
  as module `ListenScrobbler` (so existing `@testable import ListenScrobbler`
  tests run unchanged) plus the `listenscrobbler` executable. Xcode targets are
  untouched; `project.yml` excludes `Sources/Desktop`.
- `Sources/Desktop/`: CLI (`login`, `logout`, `status`, `doctor`, `run
  [--dry-run]`, `submit`, `parse`), daemon loop, timing state machine,
  process-based player monitor and the shared snapshot line protocol.
- `Sources/Desktop/LinuxMPRISSource.swift`: runs
  `playerctl --all-players --follow metadata --format …`, which covers Spotify,
  VLC, mpv, Rhythmbox, Elisa, Strawberry, browsers, etc.
- `Platforms/Linux/listenscrobbler.service`: systemd **user** unit (MPRIS is on
  the session bus).
- `script/linux_test.sh`: builds and runs the full test suite in a
  `swift:6.1-jammy` container.

## Verification (2026-11-27, Docker `swift:6.1-jammy`, aarch64)

- `swift build -c release` — OK. The package also builds on macOS with SwiftPM.
- End to end: `dbus-run-session` + `mpv` with `mpv-mpris` playing a 60 s tagged
  file, `listenscrobbler run --dry-run`, then `playerctl pause` for 8 s and
  `playerctl play`. The daemon announced now-playing immediately and emitted the
  listen at exactly threshold + paused time (30 s − 2 s already played + 8 s).
- Not verified: a real submission against api.listenbrainz.org (needs a user
  token), desktop sessions other than a bare D-Bus session, x86_64.

Until 2026-12-24 `script/linux_test.sh` executed no test and still reported them
as passed, so earlier results from it do not count.

## Verification (2026-12-24, Docker `swift:6.1-jammy`, aarch64)

- `script/linux_test.sh`: 125 tests passed, 0 failed.
- End to end with `playerctl` 2.4.1, two `mpv` windows, and a local server in
  place of ListenBrainz: login through a pipe, pause and resume, daemon
  restarted in the middle of a track, server down, change of account, two
  windows of the same player, and a player killed while another was paused.
  Every listen arrived once and with the right account.
- Not verified: the real ListenBrainz, the systemd unit, a desktop session,
  x86_64.

## Runtime layout

- Token: `~/.local/share/ListenScrobbler/Secrets/listenbrainz-token` (0600), or
  `LISTENBRAINZ_TOKEN` in the environment (wins over the file).
- Queue: `~/.local/share/ListenScrobbler/scrobble-queue.json` (0600, folder
  0700). Every listen is written there before it is sent. `status` shows
  pending listens, listens held for another account and listens that
  ListenBrainz refused; none of them is deleted. A queue file that cannot be
  read is kept as `scrobble-queue.unreadable-*.json`.
- `last-listen.json` and `daemon.lock` in the same folder keep a restarted or
  second daemon from counting a play twice.
- `account.json` in the same folder has the user name of the stored token. With
  `LISTENBRAINZ_TOKEN` the name is asked from ListenBrainz at each start, and
  listens of a named account wait until it is known.
- Logs: stdout → `journalctl --user -u listenscrobbler`.

## Try it

```bash
swift build -c release --product listenscrobbler      # on a Linux box with Swift 6
sudo apt install playerctl                             # or dnf / pacman
.build/release/listenscrobbler doctor
.build/release/listenscrobbler login                   # asks for the ListenBrainz user token
.build/release/listenscrobbler run                     # or install the systemd unit
```

## Known issues

- On swift-corelibs-foundation, running many `URLProtocol`-stubbed
  `URLSession`s in one test process can hang; every test passes in isolation,
  so `script/linux_test.sh` runs each test in its own process.
- A track repeated back to back is a new play only if the player reports its
  position reaching the end and going back to the start.
- UI strings are English only. `Resources/Localizable.xcstrings` is JSON and
  could be loaded at runtime for literal keys.
- No GUI, charts, social, vaults or artwork display.

## Options for a GUI

1. **Keep the daemon + add a tray icon** (StatusNotifierItem over D-Bus). Smallest step.
2. **GTK4 / libadwaita in Swift** (`adwaita-swift`, SwiftGtk) reusing this
   package. Native look, but every screen is rewritten.
3. **Local web UI** served by the daemon. One UI for Linux and Windows, at the cost of a browser-based UI.

Recommendation: ship the headless daemon first (packaged as a static binary via
the Swift Static Linux SDK, then AUR/.deb/Flatpak with
`--talk-name=org.mpris.MediaPlayer2.*`). Then extract the non-UI workflows from
`ScrobbleService` into a Combine-free core, which every future UI (Apple or
not) can share.
