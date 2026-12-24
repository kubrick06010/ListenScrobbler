import Foundation

enum ListenDate {
    /// The time for today's listens, and the date as well for any other day.
    static func label(for date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        AppLocalization.date(
            date,
            date: calendar.isDate(date, inSameDayAs: now) ? .omitted : .abbreviated,
            time: .shortened
        )
    }
}
