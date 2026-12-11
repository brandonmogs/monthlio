import Foundation

/// A charge date is a day, not a moment: "the 20th", the same day wherever
/// the user happens to be when they look. `Expense.chargeDate` stores that
/// day as noon UTC of the day and reads it back by its UTC calendar day, so
/// the reader's time zone never enters into it.
///
/// Versions 1.4 to 1.6 stored local noon of the day instead, which stays on
/// the day for a zone difference of up to 11 hours. Tokyo and New York are
/// 14 apart: a one-time charge saved on the 1st in Tokyo read as the 31st
/// in New York, moved into the previous month's total, and two synced
/// devices froze different histories. Those rows are told apart by their
/// UTC time, which is 12:00 only in UTC itself (where either reading is
/// the same day); they are read as they always were, by the device's
/// calendar, and rewritten once at launch by `Expense.adoptCivilChargeDays`.
enum ChargeDay {
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }()

    /// The stored form of the day containing `date` in `calendar`: noon UTC
    /// of that calendar day.
    static func stored(_ date: Date, calendar: Calendar = .gregorianLocal) -> Date {
        let day = gregorian(calendar).dateComponents([.year, .month, .day], from: date)
        return utc.date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: 12)) ?? date
    }

    /// Whether `stored` is a day in the stored form: noon UTC, to the second.
    static func isCivil(_ stored: Date) -> Bool {
        abs(stored.timeIntervalSince(utc.startOfDay(for: stored)) - 12 * 3600) < 1
    }

    /// The day a stored charge date means, as noon of that day in
    /// `calendar`, so day arithmetic and display in that calendar land on
    /// it. A row from before civil days keeps its instant, which the
    /// device's calendar reads as it did before.
    static func local(_ stored: Date, calendar: Calendar = .gregorianLocal) -> Date {
        guard isCivil(stored) else { return stored }
        let day = utc.dateComponents([.year, .month, .day], from: stored)
        return gregorian(calendar).date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: 12)) ?? stored
    }

    /// Days are Gregorian whatever calendar the device displays; a caller's
    /// calendar supplies only its time zone.
    private static func gregorian(_ calendar: Calendar) -> Calendar {
        guard calendar.identifier != .gregorian else { return calendar }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return gregorian
    }
}
