import Foundation

/// How often an expense recurs. Every cadence can be normalized to a
/// monthly-equivalent cost so totals and charts always compare like with like.
enum Cadence: String, CaseIterable, Codable, Identifiable, Sendable {
    case monthly
    case weekly
    case biweekly
    case quarterly
    case yearly
    case oneTime

    var id: String { rawValue }

    var title: String {
        switch self {
        case .monthly: String(localized: "Monthly")
        case .weekly: String(localized: "Weekly")
        case .biweekly: String(localized: "Every 2 weeks")
        case .quarterly: String(localized: "Quarterly")
        case .yearly: String(localized: "Yearly")
        case .oneTime: String(localized: "One-time")
        }
    }

    /// Compact suffix for row display, e.g. "$12/wk".
    var shortSuffix: String {
        switch self {
        case .monthly: String(localized: "/mo")
        case .weekly: String(localized: "/wk")
        case .biweekly: String(localized: "/2wk")
        case .quarterly: String(localized: "/qtr")
        case .yearly: String(localized: "/yr")
        case .oneTime: String(localized: " once")
        }
    }

    var isRecurring: Bool { self != .oneTime }

    /// Monthly multiplier expressed as an exact fraction so we can multiply
    /// before dividing and avoid accumulating Decimal rounding error.
    /// One-time expenses count in full, but only in the month of their
    /// `chargeDate`; `ExpenseCalculator.counts(_:inMonthOf:)` enforces that.
    var monthlyFraction: (numerator: Decimal, denominator: Decimal) {
        switch self {
        case .monthly: (1, 1)
        case .weekly: (52, 12)
        case .biweekly: (26, 12)
        case .quarterly: (1, 3)
        case .yearly: (1, 12)
        case .oneTime: (1, 1)
        }
    }

    /// Normalizes `amount` billed at this cadence to its monthly equivalent.
    func monthlyEquivalent(of amount: Decimal) -> Decimal {
        let fraction = monthlyFraction
        return (amount * fraction.numerator) / fraction.denominator
    }

    /// One billing period back from `date`: where the charge before a known
    /// one fell, if the expense was already running. Nil for one-time.
    func periodBefore(_ date: Date, calendar: Calendar) -> Date? {
        switch self {
        case .monthly: calendar.date(byAdding: .month, value: -1, to: date)
        case .weekly: calendar.date(byAdding: .day, value: -7, to: date)
        case .biweekly: calendar.date(byAdding: .day, value: -14, to: date)
        case .quarterly: calendar.date(byAdding: .month, value: -3, to: date)
        case .yearly: calendar.date(byAdding: .year, value: -1, to: date)
        case .oneTime: nil
        }
    }

    /// Whether a charge known to fall on `chargeDay` is the first of this
    /// cadence as seen from the month containing `date`: one billing period
    /// back from it is still a later month, so no charge can have fallen in
    /// or before that month. The form asks for the next charge and a CSV
    /// column says "next payment", so a date within one period ("12
    /// January", entered in December) is the next charge of an expense
    /// already running; "15 March", entered in December, has not started.
    func isFirstCharge(_ chargeDay: Date, asOf date: Date, calendar: Calendar) -> Bool {
        guard let previous = periodBefore(chargeDay, calendar: calendar) else { return false }
        return calendar.compare(previous, to: date, toGranularity: .month) == .orderedDescending
    }
}
