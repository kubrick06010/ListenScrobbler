import XCTest
@testable import ListenScrobbler

final class AppLaunchIsolationTests: XCTestCase {
    func testTheAppHostingTheseTestsIsRecognisedAsATestLaunch() {
        // This bundle is hosted by the real app, so if the check fails here the
        // host has started with the developer's player, token, and queue.
        XCTAssertTrue(AppLaunchIsolation.isTestLaunch())
    }

    func testOnlyXCTestVariablesOrTheUITestArgumentMarkATestLaunch() {
        XCTAssertFalse(
            AppLaunchIsolation.isTestLaunch(
                environment: ["HOME": "/Users/tester", "PATH": "/usr/bin"],
                arguments: ["/Applications/ListenScrobbler.app/Contents/MacOS/ListenScrobbler"]
            ),
            "A normal launch must keep using the real services."
        )
        XCTAssertTrue(
            AppLaunchIsolation.isTestLaunch(environment: ["XCTestConfigurationFilePath": ""], arguments: []),
            "Some Xcode versions set the variable without a value."
        )
        XCTAssertTrue(
            AppLaunchIsolation.isTestLaunch(environment: [:], arguments: ["ListenScrobbler", "--ui-test"])
        )
    }

    @MainActor
    func testIsolatedServiceStartsWithoutAccountPlaybackOrQueue() async {
        // When the app builds the service it uses under test.
        let service = AppLaunchIsolation.makeScrobbleService(isTestLaunch: true)
        try? await Task.sleep(nanoseconds: 50_000_000)

        // Then nothing from the developer's Mac is visible or playing.
        XCTAssertNil(service.currentTrack, "The monitor must not announce a preview track.")
        XCTAssertFalse(service.isAuthenticated)
        XCTAssertFalse(service.listenBrainzEnabled)
        XCTAssertNil(service.listenBrainzUsername)
        XCTAssertTrue(service.storedAccounts.isEmpty)
        XCTAssertTrue(service.queuedSubmissionJobs.isEmpty)
        XCTAssertEqual(service.queueFilePath, "/dev/null", "The real queue file must not be opened.")
    }

    @MainActor
    func testIsolatedServiceDoesNotKeepTheSubmissionsSwitch() {
        // Given a UI test that switches submissions off.
        let key = "scrobbling.enabled"
        let stored = UserDefaults.standard.object(forKey: key) as? Bool
        AppLaunchIsolation.makeIsolatedScrobbleService().toggleScrobbling()

        // Then neither the developer's app nor the next test notices.
        XCTAssertEqual(UserDefaults.standard.object(forKey: key) as? Bool, stored)
        XCTAssertTrue(AppLaunchIsolation.makeIsolatedScrobbleService().scrobblingEnabled)
    }

    @MainActor
    func testIsolatedServiceCannotReachListenBrainzEvenWithAToken() async {
        // Given a UI test that types a token into Settings.
        let service = AppLaunchIsolation.makeIsolatedScrobbleService()
        await service.configureListenBrainz(
            token: "typed-by-a-ui-test",
            baseURL: URL(string: "https://api.listenbrainz.org")!,
            isEnabled: true,
            submitNowPlaying: true,
            submitListens: true
        )

        // When the app contacts ListenBrainz.
        await service.validateListenBrainz()

        // Then the request fails locally instead of reaching the network.
        XCTAssertFalse(service.listenBrainzAuthenticated)
        XCTAssertNotNil(service.listenBrainzLastError)
    }

    func testInMemoryUserDefaultsRoundTripsValuesWithoutSharingThem() {
        let defaults = InMemoryUserDefaults.make()

        defaults.set(true, forKey: "flag")
        defaults.set(3, forKey: "count")
        defaults.set(Data([1, 2]), forKey: "data")
        defaults.set("text", forKey: "string")

        XCTAssertTrue(defaults.bool(forKey: "flag"))
        XCTAssertEqual(defaults.integer(forKey: "count"), 3)
        XCTAssertEqual(defaults.data(forKey: "data"), Data([1, 2]))
        XCTAssertEqual(defaults.string(forKey: "string"), "text")
        XCTAssertNil(InMemoryUserDefaults.make().object(forKey: "flag"), "Each test needs its own empty settings.")

        defaults.removeObject(forKey: "flag")
        XCTAssertFalse(defaults.bool(forKey: "flag"))
    }
}
