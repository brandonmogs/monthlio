import Foundation

/// The period the dashboard's headline figure is shown per. The monthly
/// total is what Monthlio computes; a year is twelve of it and a day is
/// its share of an average day, so a tap on the headline turns "$3,459
/// a month" into "$41,508 a year" and "$114 a day" without a new sum.
enum TotalPeriod: String, CaseIterable, Identifiable {
    case month
    case year
    case day

    var id: String { rawValue }

    /// Days in an average month over the four-year cycle.
    static let daysPerMonth = Decimal(365.25) / 12

    /// The period a tap goes to: month, year, day, and round again.
    var next: TotalPeriod {
        switch self {
        case .month: .year
        case .year: .day
        case .day: .month
        }
    }

    /// A monthly figure as this period's.
    func amount(fromMonthly monthly: Decimal) -> Decimal {
        switch self {
        case .month: monthly
        case .year: monthly * 12
        case .day: monthly / Self.daysPerMonth
        }
    }

    var title: String {
        switch self {
        case .month: String(localized: "Per month")
        case .year: String(localized: "Per year")
        case .day: String(localized: "Per day")
        }
    }

    /// What a tap does, for VoiceOver.
    var switchHint: String {
        switch self {
        case .month: String(localized: "Shows the figure per month")
        case .year: String(localized: "Shows the figure per year")
        case .day: String(localized: "Shows the figure per day")
        }
    }
}
