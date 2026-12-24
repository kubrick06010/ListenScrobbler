# Windows Port — Feasibility Study (experimental)

Branch: `experimental/windows-port` (branched from the shared portable-core
commit, independent of `experimental/linux-port`). Status: **feasible for a
headless scrobbler. It builds and its tests pass on Windows (GitHub Actions),
and the SMTC helper runs there. It has not yet been tried with real playback
on a desktop PC.**

## Verdict

Swift has official Windows toolchains, and swift-corelibs-foundation on Windows
provides `URLSession` (libcurl), `Process`, `FileManager`, `UserDefaults` and
Dispatch. So the same portable subset that builds on GNU/Linux
(ListenBrainz/MusicBrainz clients, artwork resolution, offline queue, timing
rules) builds unchanged; this was confirmed on `windows-latest`. The macOS UI (SwiftUI/AppKit/WebKit/
Charts, ~10.8 k lines) and `ScrobbleService` (Combine) do not port, for the
same reasons as on Linux. See `docs/LINUX_PORT.md` on the Linux branch for the
layer-by-layer table. The shared commit is identical on both branches.

| Concern | Windows answer in this branch |
| --- | --- |
| What is playing | System Media Transport Controls (SMTC), the API behind the volume-flyout media card |
| Calling WinRT from Swift | Windows PowerShell 5.1 helper (`powershell.exe -EncodedCommand`), built into Windows 10/11; emits the shared snapshot line format |
| Supported players | Anything that publishes an SMTC session: Spotify, Media Player, Apple Music, iTunes, browsers, foobar2000, MusicBee, AIMP, TIDAL, VLC 4… |
| Launch at login | Task Scheduler "At log on" task, or a shortcut in `shell:startup` (see below) |
| Token storage | `%LOCALAPPDATA%\ListenScrobbler\Secrets\listenbrainz-token` or `LISTENBRAINZ_TOKEN`, in plain text. Only the access list that Windows puts on the user profile protects it (the user, SYSTEM and administrators). Should move to Windows Credential Manager (`CredWriteW`) |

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

## Verification (2026-11-27)

- **Windows, GitHub Actions `windows-latest`, Swift 6.1**
  ([run 46001165042](https://github.com/kubrick06010/ListenScrobbler/actions/runs/46001165042)):
  - `swift build -c release` OK.
  - `swift test`: **88 tests passed, 0 failed**, all in one process. The
    URLProtocol hang seen on Linux does not occur here.
  - `listenscrobbler doctor` selects the SMTC adapter and finds
    `C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe`.
  - `listenscrobbler watch` for 20 s printed a single `Stopped` snapshot, the
    expected result on a runner with no media session. The script stops on its
    first error (`$ErrorActionPreference = 'Stop'`), so this output means WinRT
    type projection and `GlobalSystemMediaTransportControlsSessionManager.RequestAsync()`
    both succeeded.
- **End to end on `windows-latest` (2026-12-24)**
  ([run 51508023233](https://github.com/kubrick06010/ListenScrobbler/actions/runs/51508023233)):
  `script/windows_e2e.ps1` plays through a simulated media session against a
  local stand-in for ListenBrainz. Login through a pipe, a pause, a server that
  is down, a change of account and a restart all behave: each listen arrives
  once, for the account that heard it.
- The adapter is written as plain Swift, so its tests also run on macOS; only its
  selection is `#if os(Windows)`. An earlier version of this page reported 88
  tests passing in a GNU/Linux container. `script/linux_test.sh` was executing
  none of them at the time, so that result did not count. The script is fixed,
  but this branch has not been run again on Linux.
- First CI run failed at link time: the targets `ListenScrobbler` and
  `listenscrobbler` differ only by case and shared a build directory on NTFS.
  Fixed by renaming the executable target to `ListenScrobblerCLI`.
- **Not verified yet:** real players (Spotify, Media Player, a browser) on an
  interactive desktop, and a real ListenBrainz `login`/submission.

## Risks to check first on Windows

1. POSIX permissions do not protect files on Windows:
   `FileManager.setAttributes([.posixPermissions: 0o600])` succeeds there (the
   test suite covers it) but only controls the read-only flag. The token and
   the queue rely on the access list of `%LOCALAPPDATA%`. The fix is
   Credential Manager.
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
.build\release\listenscrobbler.exe login           # asks for the ListenBrainz user token
.build\release\listenscrobbler.exe run

# Start at logon (current user). A console window stays open; closing it stops
# the scrobbler:
$exe = (Resolve-Path .build\release\listenscrobbler.exe).Path
$action = New-ScheduledTaskAction -Execute $exe -Argument 'run'
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
# The defaults stop a task after three days and on battery power.
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) `
    -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew
Register-ScheduledTask -TaskName ListenScrobbler -Action $action -Trigger $trigger -Settings $settings
```

Do not start a second `listenscrobbler run` by hand while the task is active:
unlike on GNU/Linux, nothing prevents it yet and listens would be counted twice.
A track on repeat is counted once, because the helper only reports changes.

`login` writes the token and, in `account.json`, its user name. With
`LISTENBRAINZ_TOKEN` the name is asked from ListenBrainz at each start.

`status` shows pending listens, listens held for another account and listens
that ListenBrainz refused. All of them stay in `scrobble-queue.json`.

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
