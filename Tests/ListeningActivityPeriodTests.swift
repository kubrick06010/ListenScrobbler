import XCTest
@testable import ListenScrobbler

final class ListeningActivityPeriodTests: XCTestCase {
    private let english = Locale(identifier: "en_US")
    private let day: TimeInterval = 86_400

    /// The endpoint returns the previous period first, then the selected one.
    func testWeekKeepsOnlyTheSelectedWeek() {
        // Monday 13 to Sunday 26 April 2020, UTC.
        let activity = (0..<14).map { entry(1_586_736_000 + Double($0) * day, count: 100 - $0) }

        let selected = ListeningActivityPeriod.selected(activity, range: .week)

        XCTAssertEqual(selected.map(\.listenCount), [93, 92, 91, 90, 89, 88, 87])
        XCTAssertEqual(ListeningActivityPeriod.peak(selected)?.listenCount, 93)
        XCTAssertEqual(label(selected.first, .week), "Monday, April 20, 2020")
    }

    func testMonthKeepsEveryDayOfTheSelectedMonth() {
        // 1 February to 31 March 2021, UTC.
        let activity = (0..<59).map { entry(1_612_137_600 + Double($0) * day, count: $0) }

        let selected = ListeningActivityPeriod.selected(activity, range: .month)

        XCTAssertEqual(selected.count, 31)
        XCTAssertEqual(selected.first?.listenCount, 28)
        XCTAssertEqual(selected.last?.listenCount, 58)
    }

    func testYearKeepsTheTwelveMonthsOfTheSelectedYear() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let activity = (0..<24).map { index -> ListenBrainzListeningActivity in
            let date = calendar.date(from: DateComponents(year: 2024 + index / 12, month: index % 12 + 1))!
            return entry(date.timeIntervalSince1970, count: index)
        }

        let selected = ListeningActivityPeriod.selected(activity, range: .year)

        XCTAssertEqual(selected.map(\.listenCount), Array(12..<24))
    }

    func testAllTimeKeepsEveryYear() {
        let activity = (0..<40).map { entry(Double($0) * 366 * day, count: $0) }

        XCTAssertEqual(ListeningActivityPeriod.selected(activity, range: .allTime).count, 40)
    }

    func testLabelsUseUTCInAnyTimeZone() {
        let original = NSTimeZone.default
        defer { NSTimeZone.default = original }

        for identifier in ["America/Los_Angeles", "UTC", "Pacific/Auckland"] {
            NSTimeZone.default = TimeZone(identifier: identifier)!
            let monday = entry(1_587_945_600, count: 26)
            XCTAssertEqual(label(monday, .week), "Monday, April 27, 2020", identifier)
            XCTAssertEqual(axis(monday, .week), "27", identifier)

            let january = entry(1_735_689_600, count: 1)
            XCTAssertEqual(axis(january, .year), "Jan", identifier)
            XCTAssertEqual(label(january, .year), "January 2025", identifier)
            XCTAssertEqual(axis(january, .allTime), "2025", identifier)
        }
    }

    func testPeriodWithoutListensHasNoPeak() {
        XCTAssertNil(ListeningActivityPeriod.peak([entry(0, count: 0)]))
        XCTAssertNil(ListeningActivityPeriod.peak([]))
    }

    func testListenDateShowsTheDayUnlessItIsToday() {
        let now = Date()
        let lastWeek = now.addingTimeInterval(-7 * day)

        XCTAssertEqual(
            ListenDate.label(for: now, now: now),
            AppLocalization.date(now, date: .omitted, time: .shortened)
        )
        XCTAssertEqual(
            ListenDate.label(for: lastWeek, now: now),
            AppLocalization.date(lastWeek, date: .abbreviated, time: .shortened)
        )
    }

    private func entry(_ from: TimeInterval, count: Int) -> ListenBrainzListeningActivity {
        ListenBrainzListeningActivity(
            id: "\(from)",
            label: "label",
            listenCount: count,
            from: Date(timeIntervalSince1970: from),
            to: nil
        )
    }

    private func label(_ entry: ListenBrainzListeningActivity?, _ range: ListenBrainzStatsRange) -> String? {
        entry.map { ListeningActivityPeriod.fullLabel(for: $0, range: range, locale: english) }
    }

    private func axis(_ entry: ListenBrainzListeningActivity, _ range: ListenBrainzStatsRange) -> String {
        ListeningActivityPeriod.axisLabel(for: entry, range: range, locale: english)
    }
}
