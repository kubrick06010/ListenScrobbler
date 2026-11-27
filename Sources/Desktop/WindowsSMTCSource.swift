import Foundation

/// Windows media sessions via the System Media Transport Controls (SMTC,
/// `Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager`),
/// the API behind the Windows volume flyout. Spotify, the Media Player app,
/// Apple Music, iTunes, browsers, foobar2000, MusicBee, AIMP, TIDAL, etc.
/// publish their sessions there.
///
/// The helper runs on *Windows PowerShell 5.1* (`powershell.exe`, present on
/// every Windows 10/11 install), which can project WinRT types without any
/// extra dependency; PowerShell 7 cannot. The script is passed with
/// `-EncodedCommand`, so no `.ps1` file is shipped and the execution policy for
/// script files does not apply. A native Swift/WinRT client (e.g. swift-winrt)
/// can replace it later behind the same `PlayerLineSource`.
enum WindowsSMTCSource {
    /// Prints one `PlayerSnapshot` line whenever anything but the position
    /// changes. Tick values are 100 ns, so `/ 10` converts to microseconds.
    static let script = #"""
    $ErrorActionPreference = 'Stop'
    # Without this, Add-Type progress records leak to stderr as `#< CLIXML`.
    $ProgressPreference = 'SilentlyContinue'
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    $asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
        $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
        $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
    } | Select-Object -First 1
    function Await($operation, [Type] $resultType) {
        $task = $asTask.MakeGenericMethod($resultType).Invoke($null, @($operation))
        [void] $task.Wait(-1)
        $task.Result
    }
    function Clean([string] $value) {
        if ($null -eq $value) { return '' }
        ($value -replace "[`t`r`n]", ' ').Trim()
    }
    $null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime]
    $managerType = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]
    $propertiesType = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties]
    $manager = Await ($managerType::RequestAsync()) $managerType
    $lastKey = $null
    while ($true) {
        $fields = @('Stopped', '', '', '', '', '', '')
        try {
            $session = $manager.GetCurrentSession()
            if ($null -ne $session) {
                $properties = Await ($session.TryGetMediaPropertiesAsync()) $propertiesType
                $status = [string] $session.GetPlaybackInfo().PlaybackStatus
                if ($status -ne 'Playing' -and $status -ne 'Paused') { $status = 'Stopped' }
                $timeline = $session.GetTimelineProperties()
                $length = [long] (($timeline.EndTime - $timeline.StartTime).Ticks / 10)
                $fields = @(
                    $status,
                    (Clean $session.SourceAppUserModelId),
                    (Clean $properties.Artist),
                    (Clean $properties.Title),
                    (Clean $properties.AlbumTitle),
                    $(if ($length -gt 0) { [string] $length } else { '' }),
                    [string] ([long] ($timeline.Position.Ticks / 10))
                )
            }
        } catch {
            # Sessions can disappear mid-query; report and keep polling.
        }
        $key = ($fields[0..5] -join "`t")
        if ($key -ne $lastKey) {
            [Console]::Out.WriteLine(($fields -join "`t"))
            [Console]::Out.Flush()
            $lastKey = $key
        }
        Start-Sleep -Milliseconds 1000
    }
    """#

    /// `-EncodedCommand` expects Base64 of the UTF-16LE script.
    static var encodedScript: String {
        var bytes = Data()
        for unit in script.utf16 {
            bytes.append(UInt8(unit & 0xFF))
            bytes.append(UInt8(unit >> 8))
        }
        return bytes.base64EncodedString()
    }

    static func powershellURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        let root = environment["SystemRoot"] ?? environment["SYSTEMROOT"] ?? #"C:\Windows"#
        return URL(fileURLWithPath: root)
            .appendingPathComponent("System32")
            .appendingPathComponent("WindowsPowerShell")
            .appendingPathComponent("v1.0")
            .appendingPathComponent("powershell.exe")
    }

    static func make(powershell: URL = powershellURL()) -> PlayerLineSource {
        PlayerLineSource(
            name: "SMTC (Windows PowerShell)",
            executableURL: powershell,
            arguments: [
                "-NoLogo", "-NoProfile", "-NonInteractive",
                "-WindowStyle", "Hidden",
                "-EncodedCommand", encodedScript,
            ],
            displayName: displayName(forAppUserModelID:)
        )
    }

    /// `Spotify.exe` → `Spotify`,
    /// `Microsoft.ZuneMusic_8wekyb3d8bbwe!Microsoft.ZuneMusic` → `Media Player`.
    static func displayName(forAppUserModelID id: String) -> String {
        let lowered = id.lowercased()
        let known: [(String, String)] = [
            ("spotify", "Spotify"),
            ("zunemusic", "Media Player"),
            ("applemusic", "Apple Music"),
            ("itunes", "iTunes"),
            ("tidal", "TIDAL"),
            ("deezer", "Deezer"),
            ("amazonmusic", "Amazon Music"),
            ("foobar2000", "foobar2000"),
            ("musicbee", "MusicBee"),
            ("aimp", "AIMP"),
            ("vlc", "VLC"),
            ("msedge", "Microsoft Edge"),
            ("chrome", "Google Chrome"),
            ("firefox", "Firefox"),
            ("brave", "Brave"),
            ("cider", "Cider"),
            ("plexamp", "Plexamp"),
        ]
        if let match = known.first(where: { lowered.contains($0.0) }) {
            return match.1
        }
        // `Vendor.App_hash!Entry` (packaged) or `app.exe` (desktop).
        let base = id.split(separator: "!").first.map(String.init) ?? id
        let name = base.split(separator: "_").first.map(String.init) ?? base
        let trimmed = name.lowercased().hasSuffix(".exe") ? String(name.dropLast(4)) : name
        return trimmed.split(separator: ".").last.map(String.init) ?? trimmed
    }
}
