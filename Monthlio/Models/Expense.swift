import Foundation
import SwiftData
import SwiftUI

/// A single recurring or one-time expense.
///
/// Enums are persisted as their raw `String` values (`categoryRaw`,
/// `cadenceRaw`) because SwiftData predicates and migrations are far more
/// reliable on primitive columns than on Codable enum payloads.
///
/// Every property has a default and nothing is `.unique` because the store
/// is CloudKit-backed; CloudKit can't enforce uniqueness across devices.
extension MonthlioSchemaV6 {
    @Model
    final class Expense {
        var id: UUID = UUID()
        var name: String = ""
        var amount: Decimal = 0
        /// ISO 4217 code the amount is billed in. Empty only for rows created
        /// before multi-currency; `Expense.backfillCurrencyCodes` fills those.
        var currencyCode: String = ""
        var categoryRaw: String = ExpenseCategory.other.rawValue
        var cadenceRaw: String = Cadence.monthly.rawValue
        /// Day of month (1–31) the charge hits, if known. Unused for one-time.
        var dueDay: Int?
        /// The day this charge hits, stored as a civil day (`ChargeDay`: noon
        /// UTC of the day, read back by its UTC calendar day in any zone).
        /// For a one-time expense it is the only charge (nil, on rows from
        /// before the field, means `createdAt`). For recurring cadences it is
        /// a known charge date the timeline steps from, which weekly,
        /// biweekly, quarterly and yearly need; monthly uses `dueDay` instead.
        var chargeDate: Date?
        /// Paused or cancelled expenses stay in history but drop out of totals.
        var isActive: Bool = true
        var notes: String?
        var createdAt: Date = Date.now
        /// Amount before the most recent edit, for price-increase tracking.
        /// The full history is in `PriceChange` rows since schema version 6.
        var previousAmount: Decimal?
        var amountChangedAt: Date?
        /// "#RRGGBB" chosen by a Monthlio Pro user; nil shows the category's
        /// color. Added in schema version 2.
        var colorHex: String?
        /// When set, a local notification for this expense is delivered at
        /// this moment; a recurring expense repeats it with its schedule.
        /// Added in schema version 3.
        var reminderDate: Date?
        /// The day a free trial ends, stored as a civil day like `chargeDate`;
        /// the first paid charge falls on it, and nothing is charged before.
        /// Nil for an expense that never had a trial. Added in schema version 6.
        var trialEndsAt: Date?
        /// A category of the user's own (`CustomCategory.id`), when one was
        /// chosen. `categoryRaw` keeps a built-in category underneath, which
        /// is what shows when the custom one can't be found: deleted on
        /// another device, or a backup restored where it never existed.
        /// Added in schema version 6.
        var customCategoryID: UUID?

        init(
            id: UUID = UUID(),
            name: String,
            amount: Decimal,
            currencyCode: String = CurrencyFormat.baseCode,
            category: ExpenseCategory,
            cadence: Cadence = .monthly,
            dueDay: Int? = nil,
            chargeDate: Date? = nil,
            isActive: Bool = true,
            notes: String? = nil,
            createdAt: Date = .now,
            colorHex: String? = nil,
            reminderDate: Date? = nil,
            trialEndsAt: Date? = nil,
            customCategoryID: UUID? = nil
        ) {
            self.id = id
            self.name = name
            self.amount = amount
            self.currencyCode = currencyCode
            self.categoryRaw = category.rawValue
            self.cadenceRaw = cadence.rawValue
            self.dueDay = dueDay
            self.chargeDate = chargeDate
            self.isActive = isActive
            self.notes = notes
            self.createdAt = createdAt
            self.colorHex = colorHex
            self.reminderDate = reminderDate
            self.trialEndsAt = trialEndsAt
            self.customCategoryID = customCategoryID
        }

        /// The built-in category: the one chosen, or the one underneath a
        /// custom category. `CategoryCatalog` resolves the custom one.
        var category: ExpenseCategory {
            get { ExpenseCategory(rawValue: categoryRaw) ?? .other }
            set { categoryRaw = newValue.rawValue }
        }

        var cadence: Cadence {
            get { Cadence(rawValue: cadenceRaw) ?? .monthly }
            set { cadenceRaw = newValue.rawValue }
        }

        /// The custom color if one is set and valid, else the built-in
        /// category's. A custom category's color comes through
        /// `CategoryCatalog`, which knows the category rows.
        var displayColor: Color {
            colorHex.flatMap { Color(hex: $0) } ?? category.color
        }

        /// Edits this soon after creation are typo fixes, not price changes.
        static let correctionWindow: TimeInterval = 15 * 60
        /// A "price up" badge fades after this long.
        static let priceIncreaseWindowDays = 90

        /// True when the last amount edit raised the price and is recent
        /// enough to still matter.
        var hadPriceIncrease: Bool { hasPriceIncrease() }

        func hasPriceIncrease(asOf now: Date = .now, calendar: Calendar = .gregorianLocal) -> Bool {
            guard let previousAmount, previousAmount < amount else { return false }
            guard let amountChangedAt,
                  let expiry = calendar.date(byAdding: .day, value: Self.priceIncreaseWindowDays, to: amountChangedAt) else { return true }
            return now < expiry
        }

        /// Records an amount change so subscriptions can flag price increases.
        /// Within `correctionWindow` of creation the change leaves no trace.
        /// Returns whether a change was recorded, so the caller can add it to
        /// the price history (`PriceChange`).
        @discardableResult
        func updateAmount(_ newAmount: Decimal, at date: Date = .now) -> Bool {
            guard newAmount != amount else { return false }
            if date.timeIntervalSince(createdAt) < Self.correctionWindow {
                amount = newAmount
                return false
            }
            previousAmount = amount
            amountChangedAt = date
            amount = newAmount
            return true
        }

        /// Forgets the last price change: the user says it wasn't one, or the
        /// currency or cadence changed so the old amount no longer compares.
        func clearPriceChange() {
            previousAmount = nil
            amountChangedAt = nil
        }
    }
}

typealias Expense = MonthlioSchemaV6.Expense

extension Expense: ExpenseCosting {}

extension Expense {
    /// The base followed by every currency an expense uses, each once, for
    /// the top of the currency picker.
    static func currencyCodesInUse(in context: ModelContext, base: String) -> [String] {
        let codes = (try? context.fetch(FetchDescriptor<Expense>()))?.map(\.currencyCode) ?? []
        var seen = Set<String>()
        return ([base] + codes.sorted()).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// One-time migration: rows saved before multi-currency get the base code.
    static func backfillCurrencyCodes(in context: ModelContext, base: String) {
        let descriptor = FetchDescriptor<Expense>(predicate: #Predicate { $0.currencyCode == "" })
        guard let rows = try? context.fetch(descriptor), !rows.isEmpty else { return }
        for row in rows { row.currencyCode = base }
        context.saveReporting("the currency backfill")
    }

    /// One-time migration: charge dates written as local noon (1.4 to 1.6)
    /// become civil days, read in this device's zone, which is how they
    /// were read until now. Runs at every launch and finds nothing to do
    /// after the first, apart from rows a device still on 1.6 synced since.
    static func adoptCivilChargeDays(in context: ModelContext) {
        let descriptor = FetchDescriptor<Expense>(predicate: #Predicate { $0.chargeDate != nil })
        guard let rows = try? context.fetch(descriptor) else { return }
        var changed = false
        for row in rows {
            guard let date = row.chargeDate, !ChargeDay.isCivil(date) else { continue }
            row.chargeDate = ChargeDay.stored(date)
            changed = true
        }
        if changed { context.saveReporting("the charge dates") }
    }
}

extension MonthlioSchemaV3 {
    /// The expense as shipped in 1.5 through 1.7, kept only so those stores
    /// can migrate. Never used by the app itself.
    @Model
    final class Expense {
        var id: UUID = UUID()
        var name: String = ""
        var amount: Decimal = 0
        var currencyCode: String = ""
        var categoryRaw: String = ExpenseCategory.other.rawValue
        var cadenceRaw: String = Cadence.monthly.rawValue
        var dueDay: Int?
        var chargeDate: Date?
        var isActive: Bool = true
        var notes: String?
        var createdAt: Date = Date.now
        var previousAmount: Decimal?
        var amountChangedAt: Date?
        var colorHex: String?
        var reminderDate: Date?

        init(name: String, amount: Decimal, category: ExpenseCategory, reminderDate: Date? = nil) {
            self.name = name
            self.amount = amount
            self.categoryRaw = category.rawValue
            self.reminderDate = reminderDate
        }
    }
}

extension MonthlioSchemaV2 {
    /// The expense as shipped in 1.4, kept only so a 1.4 store can migrate.
    @Model
    final class Expense {
        var id: UUID = UUID()
        var name: String = ""
        var amount: Decimal = 0
        var currencyCode: String = ""
        var categoryRaw: String = ExpenseCategory.other.rawValue
        var cadenceRaw: String = Cadence.monthly.rawValue
        var dueDay: Int?
        var chargeDate: Date?
        var isActive: Bool = true
        var notes: String?
        var createdAt: Date = Date.now
        var previousAmount: Decimal?
        var amountChangedAt: Date?
        var colorHex: String?

        init(name: String, amount: Decimal, category: ExpenseCategory, colorHex: String? = nil) {
            self.name = name
            self.amount = amount
            self.categoryRaw = category.rawValue
            self.colorHex = colorHex
        }
    }
}

extension MonthlioSchemaV1 {
    /// The expense as shipped in 1.0 through 1.3, kept only so an old store
    /// can migrate. Never used by the app itself.
    @Model
    final class Expense {
        var id: UUID = UUID()
        var name: String = ""
        var amount: Decimal = 0
        var currencyCode: String = ""
        var categoryRaw: String = ExpenseCategory.other.rawValue
        var cadenceRaw: String = Cadence.monthly.rawValue
        var dueDay: Int?
        var chargeDate: Date?
        var isActive: Bool = true
        var notes: String?
        var createdAt: Date = Date.now
        var previousAmount: Decimal?
        var amountChangedAt: Date?

        init(name: String, amount: Decimal, category: ExpenseCategory) {
            self.name = name
            self.amount = amount
            self.categoryRaw = category.rawValue
        }
    }
}
