// swift-tools-version:5.9
//
// Experimental SwiftPM manifest for non-Apple desktop ports (GNU/Linux and
// Windows). The Apple apps keep building from `project.yml` / Xcode; this
// manifest only compiles the portable, UI-free subset of `Sources/` plus a
// headless desktop scrobbler daemon.
import PackageDescription

let portableSources = [
    "Domain/Track.swift",
    "Domain/VaultModels.swift",
    "Services/ArtworkProviderCatalog.swift",
    "Services/ArtworkResolver.swift",
    "Services/ListenBrainzService.swift",
    "Services/MusicBrainzService.swift",
    "Services/PlayerMonitor.swift",
    "Services/PlayerNormalization.swift",
    "Services/ScrobbleQueueStore.swift",
    "Core/ListenBrainzSetupGuide.swift",
    "Desktop",
]

let package = Package(
    name: "ListenScrobbler",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "listenscrobbler", targets: ["ListenScrobblerCLI"]),
    ],
    targets: [
        // Named like the Xcode app module so existing `@testable import
        // ListenScrobbler` tests run unchanged against the portable subset.
        .target(
            name: "ListenScrobbler",
            path: "Sources",
            sources: portableSources,
            swiftSettings: [.define("LISTENSCROBBLER_PORTABLE")]
        ),
        // The target name must differ from `ListenScrobbler` by more than case:
        // on case-insensitive file systems (NTFS, default APFS) both modules
        // would share one `.build/<config>/<name>.build` directory.
        .executableTarget(
            name: "ListenScrobblerCLI",
            dependencies: ["ListenScrobbler"],
            path: "Platforms/CLI"
        ),
        .testTarget(
            name: "ListenScrobblerTests",
            dependencies: ["ListenScrobbler"],
            path: "Tests",
            sources: [
                "ArtworkResolutionTests.swift",
                "ListenBrainzServiceTests.swift",
                "MusicBrainzServiceTests.swift",
                "PlayerNormalizationTests.swift",
                "ScrobbleQueueStoreTests.swift",
                "Desktop",
            ],
            resources: [.copy("Fixtures")],
            swiftSettings: [.define("LISTENSCROBBLER_PORTABLE")]
        ),
    ]
)
