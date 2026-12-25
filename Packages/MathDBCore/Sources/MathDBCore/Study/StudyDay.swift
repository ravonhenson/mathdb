import Foundation

/// A study day: like a calendar day, but starting at 4 AM, so a late-night session
/// counts toward the day before and cards due "tomorrow" aren't shown at 12:05 AM.
public struct StudyDay: Hashable, Sendable {
    public static let rolloverHour = 4

    public let start: Date
    public let end: Date

    public init(containing date: Date, calendar: Calendar = .current) {
        let shifted = calendar.date(byAdding: .hour, value: -Self.rolloverHour, to: date) ?? date
        let midnight = calendar.startOfDay(for: shifted)
        start = calendar.date(byAdding: .hour, value: Self.rolloverHour, to: midnight) ?? midnight
        end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
    }

    /// The study day `days` after this one.
    public func adding(days: Int, calendar: Calendar = .current) -> StudyDay {
        StudyDay(containing: calendar.date(byAdding: .day, value: days, to: start) ?? start, calendar: calendar)
    }

    /// Whole study days from this day to the one containing `date` (negative if before).
    public func days(until date: Date, calendar: Calendar = .current) -> Int {
        let other = StudyDay(containing: date, calendar: calendar)
        return calendar.dateComponents([.day], from: start, to: other.start).day ?? 0
    }
}
