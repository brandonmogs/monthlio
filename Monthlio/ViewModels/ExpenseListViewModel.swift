import Foundation
import Observation

enum ExpenseSort: String, CaseIterable, Identifiable {
    case category
    case monthlyCost
    case name
    case newest

    var id: String { rawValue }

    var title: String {
        switch self {
        case .category: String(localized: "Category")
        case .monthlyCost: String(localized: "Monthly cost")
        case .name: String(localized: "Name")
        case .newest: String(localized: "Recently added")
        }
    }
}

/// One group in the expense list. `category` is nil for flat sorts.
struct ExpenseListSection: Identifiable {
    let id: String
    let category: CategoryDisplay?
    let expenses: [Expense]
    let monthlyTotal: Decimal
}

/// Search and sort state for the expense list.
@MainActor
@Observable
final class ExpenseListViewModel {
    var searchText = ""
    var sort: ExpenseSort = .category

    var isSearching: Bool { !trimmedQuery.isEmpty }

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A one-time purchase whose month has passed: history, not this
    /// month's money. Every one stayed as a row tagged "Not this month",
    /// and after a year the list was mostly history; the category totals
    /// already left them out. The list folds them under one heading.
    nonisolated static func isEarlierOneTime(_ expense: Expense, now: Date = .now, calendar: Calendar = .gregorianLocal) -> Bool {
        guard let date = expense.oneTimeDate(calendar: calendar),
              let month = calendar.dateInterval(of: .month, for: now) else { return false }
        return date < month.start
    }

    /// The past one-time purchases, latest first. Empty while searching:
    /// a search finds them among the sections instead.
    func earlierOneTime(from expenses: [Expense], now: Date = .now) -> [Expense] {
        guard !isSearching else { return [] }
        return expenses
            .filter { Self.isEarlierOneTime($0, now: now) }
            .sorted { ($0.oneTimeDate ?? $0.createdAt) > ($1.oneTimeDate ?? $1.createdAt) }
    }

    func sections(from expenses: [Expense], converter: CurrencyConverter, catalog: CategoryCatalog = .builtIn, now: Date = .now) -> [ExpenseListSection] {
        let found = filtered(expenses, catalog: catalog)
        // Past one-time purchases are listed apart, unless a search names them.
        let matching = isSearching ? found : found.filter { !Self.isEarlierOneTime($0, now: now) }
        switch sort {
        case .category:
            return groupedByCategory(matching, converter: converter, catalog: catalog)
        case .monthlyCost, .name, .newest:
            guard !matching.isEmpty else { return [] }
            return [ExpenseListSection(
                id: "flat",
                category: nil,
                expenses: sorted(matching, converter: converter),
                monthlyTotal: ExpenseCalculator.monthlyTotal(matching, converter: converter)
            )]
        }
    }

    private func filtered(_ expenses: [Expense], catalog: CategoryCatalog) -> [Expense] {
        let query = trimmedQuery
        guard !query.isEmpty else { return expenses }
        // Case and diacritics folded, as Finder and Mail search: "cafe"
        // finds Café. The case-only fold missed it.
        return expenses.filter {
            $0.name.localizedStandardContains(query)
                || catalog.display(for: $0).title.localizedStandardContains(query)
                || ($0.notes?.localizedStandardContains(query) ?? false)
        }
    }

    private func sorted(_ expenses: [Expense], converter: CurrencyConverter) -> [Expense] {
        switch sort {
        case .category, .monthlyCost:
            expenses.sorted { converter.monthlyCostInBase(of: $0) > converter.monthlyCostInBase(of: $1) }
        case .name:
            expenses.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .newest:
            expenses.sorted { $0.createdAt > $1.createdAt }
        }
    }

    /// Sections sort by their active monthly total descending; rows by monthly cost.
    private func groupedByCategory(_ expenses: [Expense], converter: CurrencyConverter, catalog: CategoryCatalog) -> [ExpenseListSection] {
        Dictionary(grouping: expenses) { catalog.key(for: $0) }
            .map { key, items in
                ExpenseListSection(
                    id: key.rawValue,
                    category: catalog.display(for: key),
                    expenses: sorted(items, converter: converter),
                    monthlyTotal: ExpenseCalculator.monthlyTotal(items, converter: converter)
                )
            }
            .sorted { lhs, rhs in
                if lhs.monthlyTotal != rhs.monthlyTotal { return lhs.monthlyTotal > rhs.monthlyTotal }
                return (lhs.category?.title ?? "") < (rhs.category?.title ?? "")
            }
    }
}
