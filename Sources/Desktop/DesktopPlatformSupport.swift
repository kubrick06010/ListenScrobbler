import Foundation

/// Per-platform hook: which helper process reports the desktop's media
/// sessions. Each experimental port branch fills in its own case.
enum DesktopPlatformSupport {
    static var platformName: String {
#if os(Linux)
        "GNU/Linux"
#elseif os(Windows)
        "Windows"
#elseif os(macOS)
        "macOS"
#else
        "unknown"
#endif
    }

    /// The default media-session source for this platform, or nil when the
    /// platform has no adapter yet.
    static func defaultPlayerSource() -> PlayerLineSource? {
#if os(Linux)
        return LinuxMPRISSource.make()
#else
        return nil
#endif
    }

    /// Human-readable checks for `listenscrobbler doctor`.
    static func diagnostics() -> [String] {
        guard let source = defaultPlayerSource() else {
#if os(Linux)
            return ["playerctl NOT FOUND on PATH — install it (apt/dnf/pacman install playerctl)"]
#else
            return ["no media-session adapter for \(platformName) yet"]
#endif
        }
        let exists = FileManager.default.isExecutableFile(atPath: source.executableURL.path)
        return ["\(source.name): \(source.executableURL.path) \(exists ? "found" : "NOT FOUND")"]
    }

    /// Finds an executable on `PATH` (`:` on POSIX, `;` on Windows).
    static func findExecutable(_ name: String, extensions: [String] = [""]) -> URL? {
        let environment = ProcessInfo.processInfo.environment
        let path = environment["PATH"] ?? environment["Path"] ?? ""
#if os(Windows)
        let separator: Character = ";"
#else
        let separator: Character = ":"
#endif
        for directory in path.split(separator: separator) {
            for ext in extensions {
                let candidate = URL(fileURLWithPath: String(directory)).appendingPathComponent(name + ext)
                if FileManager.default.isExecutableFile(atPath: candidate.path) {
                    return candidate
                }
            }
        }
        return nil
    }
}
