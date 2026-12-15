import SwiftData
import SwiftUI

/// The Recurring tab: every recurring expense, sorted by monthly cost, with
/// cancel toggles, price-increase flags and a "What if" mode that previews
/// what cancelling a few would save. The type keeps the name the tab had;
/// `Tab.subscriptions` and `monthlio://subscriptions` still work.
struct SubscriptionsView: View {
    @Query(sort: \Expense.createdAt) private var expenses: [Expense]
    @Query(sort: \PriceChange.changedAt) private var priceChanges: [PriceChange]
    @Environment(CurrencyStore.self) private var currencyStore
    @Environment(\.modelContext) private var modelContext
    @State private var editingExpense: Expense?
    @State private var whatIf = WhatIfSelection()

    var body: some View {
        let converter = currencyStore.converter
        let subscriptions = expenses
            .filter { $0.cadence.isRecurring }
            .sorted { converter.monthlyCostInBase(of: $0) > converter.monthlyCostInBase(of: $1) }
        let active = subscriptions.filter(\.isActive)
        let cancelled = subscriptions.filter { !$0.isActive }
        let increases = active.filter(\.hadPriceIncrease).count

        // The screen is built from typed pieces: as one expression, Xcode 26
        // reported it as an ambiguous toolbar(content:) and nothing else.
        NavigationStack {
            Group {
                if subscriptions.isEmpty {
                    emptyState
                } else {
                    list(active: active, cancelled: cancelled, increases: increases)
                        .listStyle(.insetGrouped)
                        .safeAreaInset(edge: .bottom) { whatIfBar(active: active) }
                }
            }
            .navigationTitle("Recurring")
            .toolbar { whatIfToolbar }
            .onChange(of: active.isEmpty) { _, empty in
                if empty, whatIf.isSelecting { whatIf.toggleSelecting() }
            }
            .sheet(item: $editingExpense) { ExpenseFormView(expense: $0) }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView(
            "No recurring expenses yet",
            systemImage: "arrow.triangle.2.circlepath",
            description: Text("Anything that repeats shows up here.")
        )
    }

    private func list(active: [Expense], cancelled: [Expense], increases: Int) -> some View {
        List {
            if whatIf.isSelecting {
                Section("Active") {
                    ForEach(active) { expense in
                        WhatIfRow(expense: expense, isSelected: whatIf.contains(expense.id)) { whatIf.toggle(expense.id) }
                    }
                }
            } else {
                summarySection(active: active, increases: increases)

                Section("Active") {
                    ForEach(active) { expense in
                        SubscriptionRow(expense: expense, history: PriceHistory.series(for: expense, changes: priceChanges)) { editingExpense = expense }
                    }
                }

                if !cancelled.isEmpty {
                    Section("Cancelled") {
                        ForEach(cancelled) { expense in
                            SubscriptionRow(expense: expense, history: PriceHistory.series(for: expense, changes: priceChanges)) { editingExpense = expense }
                        }
                    }
                }
            }
        }
    }

    /// The savings bar while ticking, with the cancel that pauses the
    /// ticked rows.
    @ViewBuilder private func whatIfBar(active: [Expense]) -> some View {
        if whatIf.isSelecting {
            WhatIfBar(savings: whatIf.savings(in: active, converter: currencyStore.converter)) { cancelTicked(in: active) }
        }
    }

    private func cancelTicked(in active: [Expense]) {
        withAnimation(Motion.animation()) { _ = whatIf.markCancelled(in: active, context: modelContext) }
    }

    /// Whether there is anything to tick: a recurring expense still running.
    private var hasActive: Bool { expenses.contains { $0.cadence.isRecurring && $0.isActive } }

    private var whatIfTitle: String {
        whatIf.isSelecting ? String(localized: "Done") : String(localized: "What if…")
    }

    /// The "What if…" button, typed here rather than inline: Xcode 26's
    /// compiler could not resolve `toolbar(content:)` with the button
    /// written in the closure, though Xcode 27 could.
    @ToolbarContentBuilder private var whatIfToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if hasActive {
                Button(whatIfTitle) { toggleWhatIf() }
                    .accessibilityIdentifier("recurring-what-if")
                    .accessibilityHint(Text("Tick expenses to see what cancelling them would save"))
            }
        }
    }

    private func toggleWhatIf() {
        withAnimation(Motion.animation()) { whatIf.toggleSelecting() }
    }

    private func summarySection(active: [Expense], increases: Int) -> some View {
        Section {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Recurring per month")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    let monthly = ExpenseCalculator.monthlyTotal(active, converter: currencyStore.converter)
                    Text(monthly.roundedForBase.currencyString)
                        .font(.title2.weight(.bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text("\(TotalPeriod.year.amount(fromMonthly: monthly).roundedForBase.currencyString) a year")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .accessibilityIdentifier("recurring-yearly")
                    MissingRatesNote(codes: currencyStore.converter.missingCodes(in: active.map(\.currencyCode)))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(active.count) active")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if increases > 0 {
                        Label("^[\(increases) price increase](inflect: true)", systemImage: "arrow.up.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }
}

#if DEBUG
#Preview {
    SubscriptionsView()
        .modelContainer(PreviewContainer.shared)
        .environment(CurrencyStore())
}
#endif
