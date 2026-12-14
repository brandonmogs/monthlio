import SwiftUI

/// Shared row: name, optional category/due info, raw amount + cadence, and
/// the monthly equivalent when the cadence isn't already monthly.
struct ExpenseRow: View {
    @Environment(CurrencyStore.self) private var currencyStore
    @Environment(\.categoryCatalog) private var catalog
    let expense: Expense
    var showsCategory = true

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if showsCategory {
                CategoryTile(color: catalog.color(of: expense), symbol: catalog.display(for: expense).symbol)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(expense.name)
                        .font(.body)
                        .strikethrough(!expense.isActive)
                    if !expense.isActive {
                        Text("Paused")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    } else if expense.isOnTrial() {
                        TrialBadge()
                    }
                }
                HStack(spacing: 4) {
                    if notificationsBlocked {
                        Image(systemName: "bell.slash")
                            .accessibilityHidden(true)
                    }
                    Text(ExpenseRowDetail.text(for: expense, showsCategory: showsCategory, canNotify: !notificationsBlocked, catalog: catalog))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(expense.amount.currencyString(in: expense.currencyCode) + expense.cadence.shortSuffix)
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if expense.cadence == .oneTime {
                    if !expense.counts(inMonthOf: .now) {
                        Text("Not this month")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if let start = expense.laterStart(than: .now) {
                    (expense.isOnTrial()
                        ? Text("Free until \(start.formatted(.dateTime.month(.abbreviated).day()))")
                        : Text("Starts \(start.formatted(.dateTime.month(.abbreviated).day()))"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if !currencyStore.converter.hasRate(for: expense.currencyCode) {
                    Text("Rate needed")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if expense.cadence != .monthly || expense.currencyCode != currencyStore.baseCode {
                    Text("≈ \(currencyStore.converter.monthlyCostInBase(of: expense).roundedForBase.currencyString)/mo")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
        .opacity(expense.isActive ? 1 : 0.55)
        .accessibilityElement(children: .combine)
    }

    /// The expense asks to notify and this device can't: the permission
    /// was refused, or never asked for because the reminder was set on
    /// another device. Unknown until the system has been asked this run.
    private var notificationsBlocked: Bool {
        let scheduler = NotificationScheduler.shared
        return expense.isActive && expense.reminderDate != nil && scheduler.isAuthorizationKnown && !scheduler.isAuthorized
    }
}

/// "Trial", on a row whose free trial is still running.
struct TrialBadge: View {
    var body: some View {
        Text("Trial")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.teal)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.teal.opacity(0.15), in: Capsule())
    }
}

#Preview {
    List {
        ForEach(SampleData.starterExpenses()) { expense in
            ExpenseRow(expense: expense)
        }
    }
    .environment(CurrencyStore())
}
