import SwiftData
import SwiftUI

/// Dashboard container: owns queries, sheets and toolbar. Layout lives in
/// `DashboardContentView`.
struct DashboardView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Expense.createdAt) private var expenses: [Expense]
    @Query(sort: \AppSettings.createdAt) private var settingsRows: [AppSettings]
    @Query private var budgets: [CategoryBudget]
    @Query private var snapshots: [MonthSnapshot]
    @Environment(DeletedExpenseBuffer.self) private var deleted

    @State private var viewModel = DashboardViewModel()
    @State private var showingAddSheet = false
    @State private var showingSettings = DashboardView.opensSettingsAtLaunch
    @State private var settingsDestination: SettingsDestination?
    @State private var editingExpense: Expense?
    @State private var storeNotice: DataNotice?

    /// DEBUG builds honour `-MonthlioSettings` so screenshots can open Settings.
    private static var opensSettingsAtLaunch: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-MonthlioSettings")
        #else
        false
        #endif
    }

    var body: some View {
        NavigationStack {
            Group {
                if expenses.isEmpty {
                    EmptyStateView()
                } else {
                    DashboardContentView(
                        expenses: expenses,
                        income: settingsRows.first?.monthlyIncome ?? 0,
                        budgets: budgets.byCategory,
                        snapshots: snapshots,
                        viewModel: viewModel,
                        onEdit: { editingExpense = $0 },
                        onDelete: delete,
                        onOpenSettings: { showingSettings = true },
                        onOpenCurrency: {
                            settingsDestination = .currency
                            showingSettings = true
                        }
                    )
                }
            }
            .navigationTitle("Monthlio")
            .dataNoticeAlert($storeNotice)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingSettings = true
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                    .keyboardShortcut(",", modifiers: .command)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingAddSheet = true
                    } label: {
                        Label("Add Expense", systemImage: "plus")
                    }
                    .keyboardShortcut("n", modifiers: .command)
                }
            }
            .sheet(isPresented: $showingAddSheet) {
                ExpenseFormView()
            }
            .sheet(isPresented: $showingSettings, onDismiss: { settingsDestination = nil }) {
                SettingsView(opening: settingsDestination)
            }
            .sheet(item: $editingExpense) { expense in
                ExpenseFormView(expense: expense)
            }
        }
    }

    private func delete(_ expense: Expense) {
        deleted.remember(expense)
        withAnimation(Motion.animation()) {
            modelContext.delete(expense)
        }
        if let error = modelContext.saveReporting("the expense deletion") {
            deleted.dismiss()
            Haptics.warning()
            storeNotice = DataNotice(title: String(localized: "Couldn't delete"), message: Text(error.localizedDescription))
            return
        }
        Haptics.impact()
    }
}

#if DEBUG
#Preview("With data") {
    DashboardView()
        .modelContainer(PreviewContainer.shared)
        .environment(CurrencyStore())
        .environment(DeletedExpenseBuffer())
}
#endif

#if DEBUG
#Preview("Empty") {
    DashboardView()
        .modelContainer(PreviewContainer.empty)
        .environment(CurrencyStore())
        .environment(DeletedExpenseBuffer())
}
#endif
