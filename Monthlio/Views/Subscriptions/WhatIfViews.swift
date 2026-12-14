import SwiftUI

/// A row in the Recurring tab's select mode: a tick, the name and what
/// the expense costs a month, as the preview counts it.
struct WhatIfRow: View {
    @Environment(CurrencyStore.self) private var currencyStore
    @Environment(\.categoryCatalog) private var catalog
    @Environment(\.monthlioTint) private var tint
    let expense: Expense
    let isSelected: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? tint : Color.secondary)
                    .accessibilityHidden(true)
                CategoryTile(color: catalog.color(of: expense), symbol: catalog.display(for: expense).symbol)
                Text(expense.name)
                Spacer()
                Text("\(currencyStore.converter.monthlyCostInBase(of: expense).roundedForBase.currencyString)/mo")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("what-if-row-\(expense.id.uuidString)")
    }
}

/// The preview under the list: what the ticked rows add up to, and the
/// one tap that marks them cancelled.
struct WhatIfBar: View {
    let savings: WhatIfSelection.Savings
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            if savings.isEmpty {
                Text("Tick what you're thinking of cancelling.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 2) {
                    Text("Cancel these ^[\(savings.count) expense](inflect: true)")
                        .font(.headline)
                    Text("Save \(savings.monthly.roundedForBase.currencyString)/mo · \(savings.yearly.roundedForBase.currencyString)/yr")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("what-if-summary")
                Button("Mark cancelled", action: onCancel)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("what-if-cancel")
            }
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(.bar)
        .motionAnimation(.snappy, value: savings)
    }
}

#Preview {
    VStack {
        WhatIfBar(savings: WhatIfSelection.Savings(count: 0, monthly: 0)) {}
        WhatIfBar(savings: WhatIfSelection.Savings(count: 3, monthly: 42)) {}
    }
}
