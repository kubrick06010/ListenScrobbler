# Windows Port — Feasibility Study (experimental)

Branch: `experimental/windows-port` (branched from the shared portable-core
commit, independent of `experimental/linux-port`). Status: **feasible for a
headless scrobbler; code written and unit-tested off Windows. It has not run on
Windows yet.** `.github/workflows/windows-port.yml` is the first check on real Windows.

## Verdict

Swift has official Windows toolchains, and swift-corelibs-foundation on Windows
provides `URLSession` (libcurl), `Process`, `FileManager`, `UserDefaults` and
Dispatch. So the same portable subset that builds on GNU/Linux
(ListenBrainz/MusicBrainz clients, artwork resolution, offline queue, timing
rules) is expected to build unchanged. The macOS UI (SwiftUI/AppKit/WebKit/
Charts, ~10.8 k lines) and `ScrobbleService` (Combine) do not port, for the
same reasons as on Linux. See `docs/LINUX_PORT.md` on the Linux branch for the
layer-by-layer table. The shared commit is identical on both branches.

| Concern | Windows answer in this branch |
| --- | --- |
| What is playing | System Media Transport Controls (SMTC), the API behind the volume-flyout media card |
| Calling WinRT from Swift | Windows PowerShell 5.1 helper (`powershell.exe -EncodedCommand`), built into Windows 10/11; emits the shared snapshot line format |
| Supported players | Anything that publishes an SMTC session: Spotify, Media Player, Apple Music, iTunes, browsers, foobar2000, MusicBee, AIMP, TIDAL, VLC 4… |
| Launch at login | Task Scheduler "At log on" task, or a shortcut in `shell:startup` (see below) |
| Token storage | `%APPDATA%\ListenScrobbler\Secrets\listenbrainz-token` or `LISTENBRAINZ_TOKEN`. Should move to Windows Credential Manager (`CredWriteW`) |

## What was built (on top of the shared commit)

- `Sources/Desktop/WindowsSMTCSource.swift`: the embedded PowerShell helper,
  `-EncodedCommand` encoding (UTF-16LE Base64, no `.ps1` file, so the
  script-file execution policy does not apply), the `powershell.exe` path from
  `%SystemRoot%`, and friendly names from AppUserModelIDs
  (`SpotifyAB.SpotifyMusic_…!Spotify` → `Spotify`).
- `listenscrobbler watch`: prints the helper's raw snapshot lines for
  diagnosis on a user's machine.
- Log output now goes through `FileHandle.standardOutput` (unbuffered,
  no libc `fflush(stdout)`).
- `.github/workflows/windows-port.yml`: Swift 6.1 on `windows-latest`. It
  builds, runs the test suite, runs the CLI, and smoke-tests the SMTC helper.

## Verification so far (2026-11-27, from macOS)

- Whole package incl. the Windows adapter, in a GNU/Linux container: build OK,
  **88 tests passed, 0 failed**. The adapter is written as plain Swift, so it
  compiles and is tested everywhere; only its selection is `#if os(Windows)`.
- PowerShell helper: **not executed or parsed yet**. A local check was not
  possible from this Mac. The first run of the Windows workflow (the "SMTC helper
  smoke test" step) is its first real test.
- **Not verified:** compiling with the Windows Swift toolchain, WinRT/SMTC at
  runtime, `UserDefaults` persistence location, POSIX-permission calls in
  `ListenBrainzTokenStore` on NTFS, a real ListenBrainz submission.

## Risks to check first on Windows

1. `FileManager.setAttributes([.posixPermissions: 0o600])` in
   `ListenBrainzTokenStore.saveToken` runs inside a `do/catch` that turns any
   error into `invalidResponse`. If corelibs throws on NTFS, `login` fails.
   The fix is to skip POSIX permissions on Windows and use Credential Manager.
2. `GlobalSystemMediaTransportControlsSessionManager.RequestAsync()` needs an
   interactive user session. That is fine for a logon task, but it will not work
   as a Windows *service*.
3. The helper polls once per second. That costs little, but a native WinRT
   client using `CurrentSessionChanged` / `MediaPropertiesChanged` events would
   remove the polling and the PowerShell process. Candidates:
   [swift-winrt](https://github.com/thebrowsercompany/swift-winrt) (generated
   Swift projections), or a tiny C++/WinRT helper.
4. Some apps (notably browsers) report the page title as `Title` and the
   channel as `Artist`. A filter by AppUserModelID may be needed.

## Try it (on Windows)

```powershell
# Swift 6.1 toolchain: winget install --id Swift.Toolchain
swift build -c release --product listenscrobbler
.build\release\listenscrobbler.exe doctor
.build\release\listenscrobbler.exe watch           # play something; Ctrl+C
.build\release\listenscrobbler.exe login <ListenBrainz user token>
.build\release\listenscrobbler.exe run

# Start at logon (current user, hidden window):
$exe = (Resolve-Path .build\release\listenscrobbler.exe).Path
$action = New-ScheduledTaskAction -Execute $exe -Argument 'run'
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
Register-ScheduledTask -TaskName ListenScrobbler -Action $action -Trigger $trigger
```

## Options for a GUI

1. **Tray icon + daemon**: a small Win32 `Shell_NotifyIcon` wrapper (WinSDK is
   importable from Swift on Windows). Smallest native step.
2. **WinUI 3 / Windows App SDK from Swift** via swift-winrt projections
   ([swift-winui](https://github.com/thebrowsercompany/swift-winui)). Native,
   but young tooling and every screen rewritten.
3. **Local web UI** served by the daemon, shared with the Linux port.

Recommendation: same as Linux. Validate this branch on the CI runner and on one
real machine, ship the headless daemon (zip or winget manifest), and move the
token to Credential Manager. Before investing in any non-Apple UI, extract the
UI-free workflows from `ScrobbleService` into a Combine-free core.
