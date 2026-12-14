import Foundation
import Observation
import SwiftData
import UIKit
import os

private let log = Logger(subsystem: "com.monthlio.app", category: "undo")

/// Holds what was deleted in the last few seconds so an accidental swipe
/// can be undone; a second delete joins the offer instead of replacing
/// it. Deletion is immediate and, with sync on, reaches every device, so
/// these copies are the only way back.
@MainActor
@Observable
final class DeletedExpenseBuffer {
    struct Snapshot: Equatable {
        var id: UUID
        var name: String
        var amount: Decimal
        var currencyCode: String
        var category: ExpenseCategory
        var cadence: Cadence
        var dueDay: Int?
        var chargeDate: Date?
        var isActive: Bool
        var notes: String?
        var createdAt: Date
        var previousAmount: Decimal?
        var amountChangedAt: Date?
        var colorHex: String?
        var reminderDate: Date?
        var trialEndsAt: Date?
        var customCategoryID: UUID?
        /// The expense's price history, which goes with it.
        var priceChanges: [PriceChangeSnapshot] = []

        init(_ expense: Expense, priceChanges: [PriceChange] = []) {
            self.priceChanges = priceChanges.map(PriceChangeSnapshot.init)
            id = expense.id
            name = expense.name
            amount = expense.amount
            currencyCode = expense.currencyCode
            category = expense.category
            cadence = expense.cadence
            dueDay = expense.dueDay
            chargeDate = expense.chargeDate
            isActive = expense.isActive
            notes = expense.notes
            createdAt = expense.createdAt
            previousAmount = expense.previousAmount
            amountChangedAt = expense.amountChangedAt
            colorHex = expense.colorHex
            reminderDate = expense.reminderDate
            trialEndsAt = expense.trialEndsAt
            customCategoryID = expense.customCategoryID
        }

        /// The history rows, with their identities.
        func restoredPriceChanges() -> [PriceChange] {
            priceChanges.map { PriceChange(id: $0.id, expenseID: id, previousAmount: $0.previousAmount, newAmount: $0.newAmount, currencyCode: $0.currencyCode, changedAt: $0.changedAt) }
        }

        /// A new row with the original identity and every field.
        func restored() -> Expense {
            let expense = Expense(
                id: id, name: name, amount: amount, currencyCode: currencyCode, category: category, cadence: cadence,
                dueDay: dueDay, chargeDate: chargeDate, isActive: isActive, notes: notes, createdAt: createdAt, colorHex: colorHex,
                reminderDate: reminderDate, trialEndsAt: trialEndsAt, customCategoryID: customCategoryID
            )
            expense.previousAmount = previousAmount
            expense.amountChangedAt = amountChangedAt
            return expense
        }
    }

    struct PriceChangeSnapshot: Equatable {
        var id: UUID
        var previousAmount: Decimal
        var newAmount: Decimal
        var currencyCode: String
        var changedAt: Date

        init(_ change: PriceChange) {
            id = change.id
            previousAmount = change.previousAmount
            newAmount = change.newAmount
            currencyCode = change.currencyCode
            changedAt = change.changedAt
        }
    }

    /// Everything deleted since the offer appeared, oldest first.
    private(set) var pending: [Snapshot] = []
    /// How long the undo offer stays up.
    var timeout: Duration = .seconds(6)
    /// Takes the offer down once `timeout` has passed on `clock`; tests
    /// await it after advancing their clock.
    private(set) var expiry: Task<Void, Never>?
    /// What the timeout is measured on: the continuous clock in the app, a
    /// clock the test moves by hand in tests.
    private let clock: any Clock<Duration>

    init(clock: any Clock<Duration> = ContinuousClock()) {
        self.clock = clock
    }

    /// Call before `context.delete(expense)`, with the history rows that
    /// go with it.
    func remember(_ expense: Expense, priceChanges: [PriceChange] = []) {
        pending.append(Snapshot(expense, priceChanges: priceChanges))
        // The name is the user's data; it stays out of the unified log.
        log.notice("Remembering an expense for undo; \(self.pending.count, privacy: .public) pending")
        expiry?.cancel()
        // The bar is an overlay a screen reader never lands on; say it, and
        // leave it up long enough to find.
        let voiceOver = UIAccessibility.isVoiceOverRunning
        if voiceOver {
            UIAccessibility.post(notification: .announcement, argument: String(localized: "Deleted \(expense.name). Undo is available at the bottom of the screen."))
        }
        let timeout = voiceOver ? timeout * 3 : timeout
        expiry = Task { [weak self, clock] in
            try? await clock.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            self?.pending = []
        }
    }

    func dismiss() {
        expiry?.cancel()
        pending = []
    }

    /// Puts every remembered expense back with its original identity and
    /// fields. When the store refuses, the offer stays up so the user can
    /// try again.
    @discardableResult
    func undo(in context: ModelContext) -> [Expense] {
        guard !pending.isEmpty else { return [] }
        let restored = pending.map { $0.restored() }
        for expense in restored { context.insert(expense) }
        for change in pending.flatMap({ $0.restoredPriceChanges() }) { context.insert(change) }
        if context.saveReporting("the undo") != nil { return [] }
        dismiss()
        return restored
    }
}
