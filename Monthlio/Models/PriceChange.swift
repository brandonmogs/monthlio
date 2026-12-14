import Foundation
import SwiftData

/// One price change of one expense: what it cost, what it costs since, and
/// when. `Expense.previousAmount` keeps only the last change and its badge
/// fades after 90 days; the story people want is "Netflix went 9.99, 12.99,
/// 15.49 in three years", which needs every change. Rows point at the
/// expense by its `id` rather than a relationship: CloudKit carries plain
/// fields without surprises, and a change outlives nothing (the expense's
/// deletion takes its rows with it). Added in schema version 6.
extension MonthlioSchemaV6 {
    @Model
    final class PriceChange {
        var id: UUID = UUID()
        var expenseID: UUID = UUID()
        var previousAmount: Decimal = 0
        var newAmount: Decimal = 0
        /// The currency both amounts are in: a change of currency is not a
        /// price change (`ExpenseFormViewModel.save`).
        var currencyCode: String = ""
        var changedAt: Date = Date.now

        init(id: UUID = UUID(), expenseID: UUID, previousAmount: Decimal, newAmount: Decimal, currencyCode: String, changedAt: Date = .now) {
            self.id = id
            self.expenseID = expenseID
            self.previousAmount = previousAmount
            self.newAmount = newAmount
            self.currencyCode = currencyCode
            self.changedAt = changedAt
        }
    }
}

typealias PriceChange = MonthlioSchemaV6.PriceChange
