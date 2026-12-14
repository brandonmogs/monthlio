import SwiftData
import SwiftUI

/// One row per category, the user's own first, with an optional monthly cap.
struct BudgetEditorView: View {
    @Query private var budgets: [CategoryBudget]
    @Query private var expenses: [Expense]
    @Environment(CurrencyStore.self) private var currencyStore
    @Environment(\.categoryCatalog) private var catalog

    var body: some View {
        let spending = Dictionary(
            uniqueKeysWithValues: ExpenseCalculator.categoryBreakdown(expenses, converter: currencyStore.converter, catalog: catalog)
                .map { ($0.category, $0.amount) }
        )

        List {
            if !catalog.isEmpty {
                Section("Your categories") {
                    ForEach(catalog.customDisplays) { category in
                        BudgetRow(
                            category: category,
                            rows: budgets.filter { $0.key == category.key },
                            spent: spending[category.key] ?? 0
                        )
                    }
                }
            }
            Section {
                ForEach(ExpenseCategory.allCases) { builtIn in
                    let category = CategoryDisplay(builtIn)
                    BudgetRow(
                        category: category,
                        rows: budgets.filter { $0.key == category.key },
                        spent: spending[category.key] ?? 0
                    )
                }
            } header: {
                if !catalog.isEmpty { Text("Built in") }
            } footer: {
                Text("Leave a category blank for no budget. Budgets compare against monthly-equivalent spending.")
            }
        }
        .keyboardDoneButton()
        .navigationTitle("Category budgets")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Starts from the stored cap and writes when the field is left, not on
/// every keystroke (see `RowCommit`). With duplicate rows from a sync merge
/// it edits the one the dashboard uses, the largest cap, and removes the
/// others on save. Only a cap the user typed is written (`FieldDraft`): a
/// cap another device changed while this screen was open shows up here
/// instead of being overwritten by the stale seed when the row leaves the
/// screen.
private struct BudgetRow: View {
    @Environment(\.modelContext) private var modelContext
    let category: CategoryDisplay
    let rows: [CategoryBudget]
    let spent: Decimal

    @State private var draft: FieldDraft<Decimal?>
    @FocusState private var isFocused: Bool

    init(category: CategoryDisplay, rows: [CategoryBudget], spent: Decimal) {
        self.category = category
        self.rows = rows
        self.spent = spent
        _draft = State(initialValue: FieldDraft(stored: rows.primary?.cap))
    }

    private var budget: CategoryBudget? { rows.primary }

    private var cap: Binding<Decimal?> {
        Binding(get: { draft.value }, set: { draft.typed($0) })
    }

    var body: some View {
        HStack(spacing: 12) {
            CategoryTile(color: category.color, symbol: category.symbol)

            VStack(alignment: .leading, spacing: 2) {
                Text(category.title)
                Text(spendingLine)
                    .font(.caption)
                    .foregroundStyle(statusColor)
            }

            Spacer()

            CurrencyAmountField("None", amount: cap, currencyCode: CurrencyFormat.baseCode, focus: $isFocused, equals: true)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 120)
                .onSubmit(commit)
        }
        .onChange(of: isFocused) { _, focused in
            if !focused { commit() }
        }
        // The stored cap changed underneath (an import landed); shown
        // unless this field is being typed in.
        .onChange(of: budget?.cap) { _, stored in
            draft.storeChanged(to: stored, editing: isFocused)
        }
        .onDisappear(perform: commit)
    }

    /// Words as well as color: "over budget" and "near the cap" read the
    /// same to everyone.
    private var spendingLine: String {
        let spending = String(localized: "Spending \(spent.roundedForBase.currencyString)/mo")
        guard let progress = BudgetEvaluator.progress(spent: spent, cap: budget?.cap) else { return spending }
        switch progress.status {
        case .over: return spending + " · " + String(localized: "over budget")
        case .near: return spending + " · " + String(localized: "near the cap")
        case .under: return spending
        }
    }

    private var statusColor: Color {
        guard let progress = BudgetEvaluator.progress(spent: spent, cap: budget?.cap) else { return .secondary }
        return progress.status == .under ? .secondary : progress.status.color
    }

    private func commit() {
        guard draft.isEdited else { return }
        do {
            if try RowCommit.budget(cap: draft.value, key: category.key, rows: rows, in: modelContext) == .invalid {
                draft.reset(to: budget?.cap)
                Haptics.warning()
            } else {
                draft.committed()
            }
        } catch {
            draft.reset(to: budget?.cap)
            Haptics.warning()
        }
    }
}

#if DEBUG
#Preview {
    NavigationStack {
        BudgetEditorView()
    }
    .modelContainer(PreviewContainer.shared)
        .environment(CurrencyStore())
}
#endif
