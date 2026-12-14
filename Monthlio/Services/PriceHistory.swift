import Foundation
import SwiftData

/// The price history of an expense: every amount change as a `PriceChange`
/// row, the series a sparkline draws from it, and what the same
/// subscriptions cost a year ago. `Expense.previousAmount` keeps only the
/// last change, for the badge; the rows keep the story.
@MainActor
enum PriceHistory {
    /// Writes the change the form just made. Called after
    /// `Expense.updateAmount` said a change was recorded, never for a
    /// correction within its window.
    static func record(_ expense: Expense, from previous: Decimal, to amount: Decimal, at date: Date = .now, in context: ModelContext) {
        context.insert(PriceChange(expenseID: expense.id, previousAmount: previous, newAmount: amount, currencyCode: expense.currencyCode, changedAt: date))
    }

    /// Every change of the expense, oldest first.
    static func changes(for expenseID: UUID, in context: ModelContext) -> [PriceChange] {
        let descriptor = FetchDescriptor<PriceChange>(predicate: #Predicate { $0.expenseID == expenseID }, sortBy: [SortDescriptor(\.changedAt)])
        return (try? context.fetch(descriptor)) ?? []
    }

    /// "Not a price increase": the last change was a correction, so its
    /// row goes with the badge. Only the row that matches what the badge
    /// shows is removed; the history before it stays.
    static func forgetLatestChange(of expense: Expense, in context: ModelContext) {
        if let previous = expense.previousAmount,
           let latest = changes(for: expense.id, in: context).last(where: { $0.previousAmount == previous && $0.newAmount == expense.amount }) {
            context.delete(latest)
        }
        expense.clearPriceChange()
    }

    /// The amounts an expense has cost, oldest first, ending at the
    /// current amount: what a sparkline draws. Empty without a change, and
    /// without a change in the expense's current currency: an amount in
    /// another currency is not a point on the same line.
    static func series(for expense: Expense, changes: [PriceChange]) -> [Decimal] {
        let own = changes.filter { $0.expenseID == expense.id && $0.currencyCode == expense.currencyCode }.sorted { $0.changedAt < $1.changedAt }
        guard let first = own.first else { return [] }
        return [first.previousAmount] + own.map(\.newAmount)
    }

    /// The expense's amount as of `date`: before its first change after
    /// `date` that change's old amount, else what it costs now. Nil when
    /// the expense didn't exist yet, or a change since then was in
    /// another currency, which can't be compared.
    static func amount(of expense: Expense, asOf date: Date, changes: [PriceChange]) -> Decimal? {
        guard expense.createdAt <= date else { return nil }
        let later = changes.filter { $0.expenseID == expense.id && $0.changedAt > date }.sorted { $0.changedAt < $1.changedAt }
        guard let first = later.first else { return expense.amount }
        guard later.allSatisfy({ $0.currencyCode == expense.currencyCode }) else { return nil }
        return first.previousAmount
    }

    /// What the recurring expenses that were already running a year ago
    /// cost then and cost now, per month in the base currency.
    struct YearOverYear: Equatable {
        let then: Decimal
        let now: Decimal
        /// Expenses compared.
        let count: Int
        /// Of those, the ones whose price moved.
        let changed: Int
        /// The month a year ago, "December".
        let thenLabel: String

        var change: Decimal { now - then }
        /// The relative change, 0.08 for eight percent more.
        var fraction: Double { then > 0 ? (change / then).doubleValue : 0 }
    }

    /// The same subscriptions a year on: active recurring expenses created
    /// before `now` minus a year, at what they cost then (from the history)
    /// and what they cost now. Nil without a comparable expense.
    static func yearOverYear(expenses: [Expense], changes: [PriceChange], converter: CurrencyConverter, now: Date = .now, calendar: Calendar = .gregorianLocal) -> YearOverYear? {
        guard let aYearAgo = calendar.date(byAdding: .year, value: -1, to: now) else { return nil }
        var then = Decimal.zero
        var current = Decimal.zero
        var count = 0
        var changed = 0
        for expense in expenses where expense.isActive && expense.cadence.isRecurring {
            guard let before = amount(of: expense, asOf: aYearAgo, changes: changes) else { continue }
            count += 1
            if before != expense.amount { changed += 1 }
            then += converter.toBase(expense.cadence.monthlyEquivalent(of: before), from: expense.currencyCode)
            current += converter.monthlyCostInBase(of: expense)
        }
        guard count > 0, then > 0 else { return nil }
        return YearOverYear(then: then, now: current, count: count, changed: changed, thenLabel: aYearAgo.formatted(.dateTime.month(.wide)))
    }

    /// Rows from before the history existed: an expense whose last change
    /// is on the row itself and has no `PriceChange` yet gets one, once.
    /// Two devices adopting the same change write two rows that
    /// `StoreMaintenance` collapses by content. Returns how many were added.
    @discardableResult
    static func adoptLegacyChanges(in context: ModelContext) -> Int {
        guard let expenses = try? context.fetch(FetchDescriptor<Expense>(predicate: #Predicate { $0.previousAmount != nil && $0.amountChangedAt != nil })), !expenses.isEmpty,
              let existing = try? context.fetch(FetchDescriptor<PriceChange>()) else { return 0 }
        let covered = Set(existing.map(\.expenseID))
        var added = 0
        for expense in expenses where !covered.contains(expense.id) {
            guard let previous = expense.previousAmount, let changedAt = expense.amountChangedAt else { continue }
            context.insert(PriceChange(expenseID: expense.id, previousAmount: previous, newAmount: expense.amount, currencyCode: expense.currencyCode, changedAt: changedAt))
            added += 1
        }
        if added > 0 { context.saveReporting("the price history") }
        return added
    }
}
