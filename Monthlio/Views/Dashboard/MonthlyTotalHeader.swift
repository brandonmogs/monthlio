import SwiftUI

/// Big headline number. Shows the selected category's share when a slice is
/// highlighted, otherwise the overall total and month-over-month delta. A
/// tap cycles the period, month, year, day; the choice is a device setting
/// so the dashboard opens the way it was left.
struct MonthlyTotalHeader: View {
    let total: Decimal
    let activeCount: Int
    let selectedSlice: CategorySlice?
    var delta: MonthDelta?
    @AppStorage(DeviceSettings.totalPeriodKey, store: SyncPreference.standard) private var periodValue = TotalPeriod.month.rawValue

    private var period: TotalPeriod { TotalPeriod(rawValue: periodValue) ?? .month }

    var body: some View {
        Button {
            periodValue = period.next.rawValue
            Haptics.selection()
        } label: {
            VStack(spacing: 6) {
                Text(headline)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)

                Text(amount.currencyString)
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .contentTransition(.numericText())
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)

                subtitle
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                if selectedSlice == nil, period == .month, let delta {
                    deltaLabel(delta)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .motionAnimation(.snappy, value: selectedSlice)
        .motionAnimation(.snappy, value: periodValue)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(period.next.switchHint))
        .accessibilityIdentifier("dashboard-total")
    }

    private var headline: String {
        guard let selectedSlice else { return period.title }
        return period == .month ? selectedSlice.display.title : "\(selectedSlice.display.title) · \(period.title)"
    }

    private var amount: Decimal {
        period.amount(fromMonthly: selectedSlice?.amount ?? total).roundedForBase
    }

    private var subtitle: Text {
        if let selectedSlice {
            let share = selectedSlice.percentage.formatted(.percent.precision(.fractionLength(0)))
            let whole = period.amount(fromMonthly: total).roundedForBase.currencyString
            return Text("\(share) of \(whole) · ^[\(selectedSlice.count) expense](inflect: true)")
        }
        switch period {
        case .month: return Text("^[\(activeCount) active expense](inflect: true)")
        case .year: return Text("^[\(activeCount) active expense](inflect: true) · twelve months of today's total")
        case .day: return Text("^[\(activeCount) active expense](inflect: true) · an average day")
        }
    }

    private func deltaLabel(_ delta: MonthDelta) -> some View {
        let symbol = delta.isFlat ? "equal" : (delta.isIncrease ? "arrow.up.right" : "arrow.down.right")
        let color: Color = delta.isFlat ? .secondary : (delta.isIncrease ? .red : .green)
        let text: Text = delta.isFlat
            ? Text("Same as \(delta.previousMonthLabel)")
            : Text("\(delta.amount.magnitude.roundedForBase.currencyString) vs \(delta.previousMonthLabel)")

        return Label { text } icon: { Image(systemName: symbol) }
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(color.opacity(0.12), in: Capsule())
            .padding(.top, 2)
    }
}

#Preview {
    VStack {
        MonthlyTotalHeader(
            total: 2345.67,
            activeCount: 8,
            selectedSlice: nil,
            delta: MonthDelta(amount: 153, previousMonthLabel: "Aug")
        )
        MonthlyTotalHeader(
            total: 2345.67,
            activeCount: 8,
            selectedSlice: CategorySlice(category: .housing, amount: 1500, percentage: 0.64, count: 1)
        )
    }
}
