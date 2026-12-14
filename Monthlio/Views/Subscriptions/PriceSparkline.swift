import Charts
import SwiftUI

/// A thumbnail line of what an expense has cost, on the Recurring row.
/// Drawn only once there are two points: a flat line would say nothing.
struct PriceSparkline: View {
    let points: [Decimal]
    let currencyCode: String

    var body: some View {
        if points.count >= 2 {
            Chart(Array(points.enumerated()), id: \.offset) { index, amount in
                LineMark(x: .value("Change", index), y: .value("Price", amount.doubleValue))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round))
                PointMark(x: .value("Change", index), y: .value("Price", amount.doubleValue))
                    .symbolSize(index == points.count - 1 ? 14 : 0)
            }
            .foregroundStyle(trend)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartYScale(domain: domain)
            .chartLegend(.hidden)
            .frame(width: 52, height: 18)
            .accessibilityLabel(Text("Price history"))
            .accessibilityValue(Text(points.map { $0.currencyString(in: currencyCode) }.joined(separator: ", ")))
        }
    }

    private var trend: Color {
        guard let first = points.first, let last = points.last else { return .secondary }
        return last > first ? .orange : (last < first ? .green : .secondary)
    }

    /// A little headroom, so the line never touches the frame's edge.
    private var domain: ClosedRange<Double> {
        let values = points.map(\.doubleValue)
        let low = values.min() ?? 0
        let high = values.max() ?? 1
        let pad = max((high - low) * 0.15, high * 0.02, 0.01)
        return (low - pad)...(high + pad)
    }
}

#Preview {
    VStack(spacing: 12) {
        PriceSparkline(points: [9.99, 12.99, 15.49], currencyCode: "USD")
        PriceSparkline(points: [50, 40], currencyCode: "USD")
        PriceSparkline(points: [15], currencyCode: "USD")
    }
    .padding()
}
