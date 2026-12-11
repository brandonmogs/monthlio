import SwiftData
import SwiftUI

/// All expenses, searchable and sortable. Swipe to delete, tap to edit.
struct ExpenseListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Expense.createdAt) private var expenses: [Expense]
    @Environment(CurrencyStore.self) private var currencyStore
    @Environment(DeletedExpenseBuffer.self) private var deleted

    @State private var viewModel = ExpenseListViewModel()
    @State private var showingAddSheet = false
    @State private var editingExpense: Expense?
    @State private var storeNotice: DataNotice?

    var body: some View {
        NavigationStack {
            Group {
                if expenses.isEmpty {
                    EmptyStateView()
                } else {
                    expenseList
                }
            }
            .dataNoticeAlert($storeNotice)
            .navigationTitle("Expenses")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { sortMenu }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingAddSheet = true
                    } label: {
                        Label("Add Expense", systemImage: "plus")
                    }
                    .keyboardShortcut("n", modifiers: .command)
                }
            }
            .sheet(isPresented: $showingAddSheet) { ExpenseFormView() }
            .sheet(item: $editingExpense) { ExpenseFormView(expense: $0) }
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort by", selection: $viewModel.sort) {
                ForEach(ExpenseSort.allCases) { sort in
                    Text(sort.title).tag(sort)
                }
            }
        } label: {
            Label("Sort", systemImage: "arrow.up.arrow.down")
        }
    }

    private var expenseList: some View {
        let sections = viewModel.sections(from: expenses, converter: currencyStore.converter)

        return List {
            if sections.isEmpty {
                ContentUnavailableView.search(text: viewModel.searchText)
                    .listRowBackground(Color.clear)
            }

            ForEach(sections) { section in
                Section {
                    ForEach(section.expenses) { expense in
                        Button {
                            editingExpense = expense
                        } label: {
                            ExpenseRow(expense: expense, showsCategory: section.category == nil)
                                // The whole row, gaps included: a plain button
                                // only hit-tests its opaque children.
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                delete(expense)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                } header: {
                    if let category = section.category {
                        CategorySectionHeader(category: category, monthlyTotal: section.monthlyTotal)
                    }
                }
            }

            if !viewModel.isSearching {
                Section {
                    LabeledContent {
                        Text(ExpenseCalculator.monthlyTotal(expenses, converter: currencyStore.converter).roundedForBase.currencyString)
                            .font(.body.weight(.semibold))
                            .monospacedDigit()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Monthly total")
                            // A total summed 1:1 for want of a rate says so
                            // here too, not only on the other tabs.
                            MissingRatesNote(codes: ExpenseCalculator.missingRateCodes(expenses, converter: currencyStore.converter))
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $viewModel.searchText, prompt: "Search by name, category or notes")
        .motionAnimation(.default, value: viewModel.sort)
    }

    private func delete(_ expense: Expense) {
        withAnimation(Motion.animation()) {
            storeNotice = ExpenseDeletion.perform(expense, in: modelContext, buffer: deleted)
        }
    }
}

private struct CategorySectionHeader: View {
    let category: ExpenseCategory
    let monthlyTotal: Decimal

    var body: some View {
        HStack {
            Image(systemName: category.symbol)
                .foregroundStyle(category.color)
            Text(category.title)
            Spacer()
            Text("\(monthlyTotal.roundedForBase.currencyString)/mo")
                .monospacedDigit()
        }
    }
}

#if DEBUG
#Preview {
    ExpenseListView()
        .modelContainer(PreviewContainer.shared)
        .environment(CurrencyStore())
        .environment(DeletedExpenseBuffer())
}
#endif
