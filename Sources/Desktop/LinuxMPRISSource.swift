import Foundation

/// GNU/Linux media sessions via MPRIS (D-Bus), read through `playerctl`.
///
/// `playerctl` is packaged by every major distribution (Debian/Ubuntu, Fedora,
/// Arch, openSUSE…) and handles player discovery, appearance/disappearance and
/// D-Bus signal plumbing, so the Swift side needs no D-Bus bindings. A native
/// D-Bus client can replace it later behind the same `PlayerLineSource`.
enum LinuxMPRISSource {
    /// `{{status}}\t{{playerInstance}}\t…` in the shared `PlayerSnapshot` format.
    /// The instance tells two windows of the same player apart.
    /// Real tab characters are passed in argv; no shell is involved.
    static let format = [
        "{{status}}", "{{playerInstance}}", "{{artist}}", "{{title}}",
        "{{album}}", "{{mpris:length}}", "{{position}}",
    ].joined(separator: "\t")

    static func make(playerctl: URL? = DesktopPlatformSupport.findExecutable("playerctl")) -> PlayerLineSource? {
        guard let playerctl else { return nil }
        return PlayerLineSource(
            name: "MPRIS (playerctl)",
            executableURL: playerctl,
            arguments: ["--all-players", "--follow", "metadata", "--format", format],
            displayName: displayName(forPlayer:),
            isStillPlaying: { isPlaying($0, playerctl: playerctl) }
        )
    }

    /// `--follow` only reports the player that changed last. When that one is
    /// silent, this tells whether the one being counted still plays.
    static func isPlaying(_ player: String, playerctl: URL) -> Bool {
        let process = Process()
        let output = Pipe()
        process.executableURL = playerctl
        process.arguments = ["--all-players", "--player=\(player)", "status"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // On Linux `waitUntilExit()` can miss the end of a short process and
        // never return.
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do {
            try process.run()
        } catch {
            return true
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        exited.wait()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").contains("Playing")
    }

    /// `spotify` → `Spotify`, `firefox.instance_2_45` → `Firefox`.
    static func displayName(forPlayer player: String) -> String {
        let base = player.split(separator: ".").first.map(String.init)?.lowercased() ?? player
        let known: [String: String] = [
            "spotify": "Spotify", "spotifyd": "Spotify", "ncspot": "Spotify",
            "vlc": "VLC", "mpv": "mpv", "rhythmbox": "Rhythmbox", "elisa": "Elisa",
            "strawberry": "Strawberry", "clementine": "Clementine", "audacious": "Audacious",
            "lollypop": "Lollypop", "amarok": "Amarok", "cmus": "cmus", "quodlibet": "Quod Libet",
            "firefox": "Firefox", "chromium": "Chromium", "chrome": "Google Chrome",
            "brave": "Brave", "tidal-hifi": "TIDAL", "cider": "Cider", "plexamp": "Plexamp",
            "feishin": "Feishin", "supersonic": "Supersonic", "gapless": "Gapless",
        ]
        return known[base] ?? (base.prefix(1).uppercased() + base.dropFirst())
    }
}
