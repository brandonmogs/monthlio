import Foundation
import SwiftData

/// Erase All Data: every expense, budget, exchange rate, month of history,
/// custom category and price change goes, and income and base currency go
/// back to their defaults.
/// Starting over, or removing the iCloud copy before handing a device on,
/// used to mean restoring an empty backup with Replace. The settings row
/// stays, reset and stamped, so a synced device's older row cannot bring
/// the old values back through the dedupe; reminders and the app lock are
/// device settings and are left as they are.
@MainActor
enum DataErasure {
    /// What the user types to confirm; case and spaces don't count.
    static var confirmationWord: String {
        String(localized: "ERASE", comment: "The word typed to confirm Erase All Data")
    }

    static func confirms(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).compare(confirmationWord, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    struct Summary: Equatable {
        var expenses = 0
        var budgets = 0
        var rates = 0
        var snapshots = 0
        var categories = 0
        var priceChanges = 0
    }

    /// Deletes every row and resets the settings in one save; on failure
    /// the context is rolled back and nothing is gone.
    @discardableResult
    static func erase(in context: ModelContext, now: Date = .now) throws -> Summary {
        var summary = Summary()
        do {
            let expenses = try context.fetch(FetchDescriptor<Expense>())
            for row in expenses { context.delete(row) }
            summary.expenses = expenses.count
            let budgets = try context.fetch(FetchDescriptor<CategoryBudget>())
            for row in budgets { context.delete(row) }
            summary.budgets = budgets.count
            let rates = try context.fetch(FetchDescriptor<ExchangeRate>())
            for row in rates { context.delete(row) }
            summary.rates = rates.count
            let snapshots = try context.fetch(FetchDescriptor<MonthSnapshot>())
            for row in snapshots { context.delete(row) }
            summary.snapshots = snapshots.count
            let categories = try context.fetch(FetchDescriptor<CustomCategory>())
            for row in categories { context.delete(row) }
            summary.categories = categories.count
            let priceChanges = try context.fetch(FetchDescriptor<PriceChange>())
            for row in priceChanges { context.delete(row) }
            summary.priceChanges = priceChanges.count
            for settings in try context.fetch(FetchDescriptor<AppSettings>()) {
                settings.monthlyIncome = 0
                settings.baseCurrencyCode = ""
                settings.updatedAt = now
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        return summary
    }
}
