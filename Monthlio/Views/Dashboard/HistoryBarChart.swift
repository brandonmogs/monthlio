import Charts
import SwiftUI

/// Monthly totals for the trailing window, current month emphasized.
struct HistoryBarChart: View {
    @Environment(\.monthlioTint) private var tint
    let snapshots: [MonthSnapshot]

    private var currentKey: String { WidgetSnapshot.monthKey(for: .now) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("History")
                    .font(.headline)
                Spacer()
                Text("Last ^[\(SnapshotService.monthSpan(of: snapshots)) month](inflect: true)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Chart(snapshots, id: \.key) { snapshot in
                BarMark(
                    x: .value("Month", snapshot.monthStart, unit: .month),
                    y: .value("Total", snapshot.total.doubleValue)
                )
                .cornerRadius(4)
                .foregroundStyle(snapshot.key == currentKey ? tint : tint.opacity(0.35))
                .accessibilityLabel(snapshot.monthStart.formatted(.dateTime.month(.wide).year()))
                .accessibilityValue(snapshot.total.roundedForBase.currencyString)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .month, count: snapshots.count > 6 ? 2 : 1)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated), centered: true)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let amount = value.as(Double.self) {
                            Text(CurrencyFormat.wholeString(Decimal(amount)))
                        }
                    }
                }
            }
            .frame(height: 160)
            // Snapshots are keyed on Gregorian months; the chart bins and
            // labels by the environment calendar, which on a Buddhist,
            // Japanese or Islamic device is not the one the keys were cut in.
            .environment(\.calendar, Calendar.gregorianLocal)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

#Preview {
    HistoryBarChart(snapshots: (0..<8).reversed().map { offset in
        let date = Calendar.current.date(byAdding: .month, value: -offset, to: .now)!
        let parts = Calendar.current.dateComponents([.year, .month], from: date)
        return MonthSnapshot(year: parts.year!, month: parts.month!, total: Decimal(3000 + offset * 60))
    })
    .padding()
    .background(Color(.systemGroupedBackground))
}
