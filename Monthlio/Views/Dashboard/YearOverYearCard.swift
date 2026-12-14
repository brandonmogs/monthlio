import SwiftUI

/// January's card: what the subscriptions that were already running a
/// year ago cost then and cost now, from the price history. A year of
/// small increases is invisible month to month and plain here.
struct YearOverYearCard: View {
    let comparison: PriceHistory.YearOverYear

    /// Shown in January, the month people look back; the comparison
    /// itself works in any month and is tested.
    static func isSeason(_ now: Date = .now, calendar: Calendar = .gregorianLocal) -> Bool {
        calendar.component(.month, from: now) == 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label("A year on", systemImage: "calendar.badge.clock")
                    .font(.headline)
                Spacer()
                Text(percentText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(color)
                    .monospacedDigit()
            }
            Text(headline)
                .font(.subheadline)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    private var percent: String {
        abs(comparison.fraction).formatted(.percent.precision(.fractionLength(0)))
    }

    private var percentText: String {
        if comparison.change > 0 { return "+" + percent }
        if comparison.change < 0 { return "−" + percent }
        return percent
    }

    private var color: Color {
        comparison.change > 0 ? .orange : (comparison.change < 0 ? .green : .secondary)
    }

    private var headline: String {
        if comparison.change > 0 {
            return String(localized: "Your recurring expenses cost \(percent) more than last \(comparison.thenLabel).")
        }
        if comparison.change < 0 {
            return String(localized: "Your recurring expenses cost \(percent) less than last \(comparison.thenLabel).")
        }
        return String(localized: "Your recurring expenses cost the same as last \(comparison.thenLabel).")
    }

    private var detail: String {
        let then = comparison.then.roundedForBase.currencyString
        let now = comparison.now.roundedForBase.currencyString
        return String(localized: "\(then) a month then, \(now) now, across ^[\(comparison.count) expense](inflect: true) that were already running; ^[\(comparison.changed) of them changed](inflect: true) price.")
    }
}

#Preview {
    YearOverYearCard(comparison: PriceHistory.YearOverYear(then: 212, now: 229, count: 6, changed: 3, thenLabel: "December"))
        .padding()
        .background(Color(.systemGroupedBackground))
}
