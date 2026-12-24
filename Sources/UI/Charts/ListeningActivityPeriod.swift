import Foundation

/// Picks and labels the buckets of ListenBrainz's listening-activity endpoint.
///
/// The server cuts the buckets at UTC midnight (days for week and month, months
/// for year, years for all time) and returns the selected period preceded by the
/// one before it. Both the grouping and the labels must therefore use UTC.
enum ListeningActivityPeriod {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }()

    /// The buckets of the selected period, oldest first, without the previous one.
    static func selected(
        _ activity: [ListenBrainzListeningActivity],
        range: ListenBrainzStatsRange
    ) -> [ListenBrainzListeningActivity] {
        let component: Calendar.Component
        switch range {
        case .week: component = .weekOfYear
        case .month: component = .month
        case .year: component = .year
        case .allTime: return activity
        }

        guard let latest = activity.compactMap(\.from).max() else { return activity }
        return activity
            .filter { entry in
                entry.from.map { calendar.isDate($0, equalTo: latest, toGranularity: component) } ?? false
            }
            .sorted { ($0.from ?? .distantPast) < ($1.from ?? .distantPast) }
    }

    /// The busiest bucket, or `nil` when nothing was played.
    static func peak(_ activity: [ListenBrainzListeningActivity]) -> ListenBrainzListeningActivity? {
        activity.max { $0.listenCount < $1.listenCount }.flatMap { $0.listenCount > 0 ? $0 : nil }
    }

    static func axisLabel(
        for entry: ListenBrainzListeningActivity,
        range: ListenBrainzStatsRange,
        locale: Locale = preferredAppLocale()
    ) -> String {
        guard let from = entry.from else { return String(entry.label.prefix(3)) }
        let style = utcStyle(locale)
        switch range {
        case .week, .month: return from.formatted(style.day())
        case .year: return from.formatted(style.month(.abbreviated))
        case .allTime: return from.formatted(style.year())
        }
    }

    static func fullLabel(
        for entry: ListenBrainzListeningActivity,
        range: ListenBrainzStatsRange,
        locale: Locale = preferredAppLocale()
    ) -> String {
        guard let from = entry.from else { return entry.label }
        let style = utcStyle(locale)
        switch range {
        case .week, .month:
            return from.formatted(style.weekday(.wide).day().month(.wide).year())
        case .year:
            return from.formatted(style.month(.wide).year())
        case .allTime:
            return from.formatted(style.year())
        }
    }

    private static func utcStyle(_ locale: Locale) -> Date.FormatStyle {
        Date.FormatStyle(locale: locale, timeZone: calendar.timeZone)
    }
}
