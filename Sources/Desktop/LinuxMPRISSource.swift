import Foundation

/// GNU/Linux media sessions via MPRIS (D-Bus), read through `playerctl`.
///
/// `playerctl` is packaged by every major distribution (Debian/Ubuntu, Fedora,
/// Arch, openSUSE…) and handles player discovery, appearance/disappearance and
/// D-Bus signal plumbing, so the Swift side needs no D-Bus bindings. A native
/// D-Bus client can replace it later behind the same `PlayerLineSource`.
enum LinuxMPRISSource {
    /// `{{status}}\t{{playerName}}\t…` in the shared `PlayerSnapshot` format.
    /// Real tab characters are passed in argv; no shell is involved.
    static let format = [
        "{{status}}", "{{playerName}}", "{{artist}}", "{{title}}",
        "{{album}}", "{{mpris:length}}", "{{position}}",
    ].joined(separator: "\t")

    static func make(playerctl: URL? = DesktopPlatformSupport.findExecutable("playerctl")) -> PlayerLineSource? {
        guard let playerctl else { return nil }
        return PlayerLineSource(
            name: "MPRIS (playerctl)",
            executableURL: playerctl,
            arguments: ["--all-players", "--follow", "metadata", "--format", format],
            displayName: displayName(forPlayer:)
        )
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
