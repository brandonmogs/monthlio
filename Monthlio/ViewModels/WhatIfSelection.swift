import Foundation
import Observation
import SwiftData

/// "What if I cancelled these?": the Recurring tab's select mode. Ticking
/// rows previews what they add up to a month and a year, and one tap
/// marks them cancelled, which is the same flip as each row's switch, so
/// the Cancelled section and its switches take any of it back.
@MainActor
@Observable
final class WhatIfSelection {
    var isSelecting = false
    private(set) var selected: Set<UUID> = []

    struct Savings: Equatable {
        let count: Int
        /// Per month in the base currency, as the Recurring summary counts.
        let monthly: Decimal
        var yearly: Decimal { TotalPeriod.year.amount(fromMonthly: monthly) }
        var isEmpty: Bool { count < 1 }
    }

    func toggleSelecting() {
        isSelecting.toggle()
        selected = []
    }

    func toggle(_ id: UUID) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
        Haptics.selection()
    }

    func contains(_ id: UUID) -> Bool { selected.contains(id) }

    /// What the ticked rows cost, counting only the active ones still in
    /// `expenses`: a row deleted or cancelled from another device while
    /// the mode is up saves nothing twice.
    func savings(in expenses: [Expense], converter: CurrencyConverter) -> Savings {
        let chosen = chosen(in: expenses)
        let monthly = chosen.reduce(Decimal.zero) { $0 + converter.monthlyCostInBase(of: $1) }
        return Savings(count: chosen.count, monthly: monthly)
    }

    /// The ticked rows the mode lists: active and recurring.
    private func chosen(in expenses: [Expense]) -> [Expense] {
        expenses.filter { $0.isActive && $0.cadence.isRecurring && selected.contains($0.id) }
    }

    /// Marks the ticked rows cancelled and leaves the mode. Returns how many
    /// were flipped, 0 when the store refused the save (the rows then keep
    /// their flag, as the switch does).
    @discardableResult
    func markCancelled(in expenses: [Expense], context: ModelContext) -> Int {
        let chosen = chosen(in: expenses)
        guard !chosen.isEmpty else { return 0 }
        for expense in chosen { expense.isActive = false }
        if context.saveReporting("the cancellations") != nil {
            Haptics.warning()
            return 0
        }
        Haptics.success()
        isSelecting = false
        selected = []
        return chosen.count
    }
}
