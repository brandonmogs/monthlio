import Foundation
import SwiftData

/// The store's schema history. Every model lives inside a schema version
/// (the app refers to the current one through top-level typealiases), so a
/// change is a new version plus a migration stage, and an old store is
/// never opened against a model it doesn't match.
///
/// V1 is what shipped in 1.0 through 1.3: the additions in between were
/// optional or defaulted attributes, which SwiftData migrates in place.
enum MonthlioSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)

    static var models: [any PersistentModel.Type] {
        [Expense.self, AppSettings.self, CategoryBudget.self, MonthSnapshot.self, ExchangeRate.self]
    }
}

/// V2 (1.4) adds `Expense.colorHex`. The other models are unchanged and
/// shared with V1. CloudKit needs the new field deployed to the Production
/// schema before this version ships (see the README's shipping checklist).
enum MonthlioSchemaV2: VersionedSchema {
    static let versionIdentifier = Schema.Version(2, 0, 0)

    static var models: [any PersistentModel.Type] {
        [Expense.self, MonthlioSchemaV1.AppSettings.self, MonthlioSchemaV1.CategoryBudget.self, MonthlioSchemaV1.MonthSnapshot.self, MonthlioSchemaV1.ExchangeRate.self]
    }
}

/// V3 (1.5 build 10) adds `Expense.reminderDate`, the per-expense notification.
enum MonthlioSchemaV3: VersionedSchema {
    static let versionIdentifier = Schema.Version(3, 0, 0)

    static var models: [any PersistentModel.Type] {
        [Expense.self, MonthlioSchemaV1.AppSettings.self, MonthlioSchemaV1.CategoryBudget.self, MonthlioSchemaV1.MonthSnapshot.self, MonthlioSchemaV1.ExchangeRate.self]
    }
}

/// V4 adds `MonthSnapshot.currencyCode`, so a month total remembers the
/// base it was recorded in. CloudKit needs `CD_currencyCode` on
/// `CD_MonthSnapshot` deployed to the Production schema before this ships.
enum MonthlioSchemaV4: VersionedSchema {
    static let versionIdentifier = Schema.Version(4, 0, 0)

    static var models: [any PersistentModel.Type] {
        [MonthlioSchemaV3.Expense.self, MonthlioSchemaV1.AppSettings.self, MonthlioSchemaV1.CategoryBudget.self, MonthSnapshot.self, MonthlioSchemaV1.ExchangeRate.self]
    }
}

/// V5 adds `AppSettings.updatedAt`, when income or base was last edited,
/// so two settings rows merging after a device's first import keep the
/// most recent edit. CloudKit needs `CD_updatedAt` on `CD_AppSettings`
/// deployed to the Production schema before this ships.
enum MonthlioSchemaV5: VersionedSchema {
    static let versionIdentifier = Schema.Version(5, 0, 0)

    static var models: [any PersistentModel.Type] {
        [MonthlioSchemaV3.Expense.self, AppSettings.self, MonthlioSchemaV1.CategoryBudget.self, MonthlioSchemaV4.MonthSnapshot.self, MonthlioSchemaV1.ExchangeRate.self]
    }
}

/// V6 adds `Expense.trialEndsAt` (a free trial's last day) and
/// `Expense.customCategoryID`, and two models: `CustomCategory`, the user's
/// own categories, and `PriceChange`, the full price history of an expense.
/// CloudKit needs `CD_trialEndsAt` and `CD_customCategoryID` on `CD_Expense`
/// and the `CD_CustomCategory` and `CD_PriceChange` record types deployed to
/// the Production schema before this ships.
enum MonthlioSchemaV6: VersionedSchema {
    static let versionIdentifier = Schema.Version(6, 0, 0)

    static var models: [any PersistentModel.Type] {
        [Expense.self, MonthlioSchemaV5.AppSettings.self, MonthlioSchemaV1.CategoryBudget.self, MonthlioSchemaV4.MonthSnapshot.self, MonthlioSchemaV1.ExchangeRate.self, CustomCategory.self, PriceChange.self]
    }
}

enum MonthlioMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [MonthlioSchemaV1.self, MonthlioSchemaV2.self, MonthlioSchemaV3.self, MonthlioSchemaV4.self, MonthlioSchemaV5.self, MonthlioSchemaV6.self]
    }

    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: MonthlioSchemaV1.self, toVersion: MonthlioSchemaV2.self),
            .lightweight(fromVersion: MonthlioSchemaV2.self, toVersion: MonthlioSchemaV3.self),
            .lightweight(fromVersion: MonthlioSchemaV3.self, toVersion: MonthlioSchemaV4.self),
            .lightweight(fromVersion: MonthlioSchemaV4.self, toVersion: MonthlioSchemaV5.self),
            .lightweight(fromVersion: MonthlioSchemaV5.self, toVersion: MonthlioSchemaV6.self),
        ]
    }
}

/// What RootTabView tells the user after a store couldn't be opened.
struct StoreRecoveryNotice: Equatable {
    /// The renamed store file, kept in the app's container for recovery;
    /// nil when the file was left where it is, or the move failed.
    var keptFileName: String?
    /// The app is running in memory for this launch: the file was left
    /// alone because it is healthy or merely unreadable right now, or a
    /// fresh store couldn't be made either. Nothing entered now is kept,
    /// and the message says so instead of calling the store empty.
    var isTemporary = false
    /// The system's words for why, when it had any.
    var reason: String?

    static func temporary(reason: String?) -> StoreRecoveryNotice {
        StoreRecoveryNotice(keptFileName: nil, isTemporary: true, reason: reason)
    }

    var message: String {
        if isTemporary {
            let lead = if let reason, !reason.isEmpty {
                String(localized: "The data file on this device couldn't be opened right now (\(reason)), so Monthlio is running without it.")
            } else {
                String(localized: "The data file on this device couldn't be opened right now, so Monthlio is running without it.")
            }
            let data = keptFileName == nil
                ? String(localized: "Your data is untouched, but nothing you enter now will be kept.")
                : String(localized: "The old file was kept on this device, but nothing you enter now will be kept.")
            return [lead, data, String(localized: "Quit Monthlio from the app switcher and reopen it; if that doesn't help, restart your device.")].joined(separator: " ")
        }
        let lead = String(localized: "The data file on this device couldn't be opened, so Monthlio started with an empty one.")
        let kept = keptFileName.map { _ in String(localized: "The old file was kept on this device; if it can still be read, Recover Old Data in Settings adds back what it holds.") }
        let recover = String(localized: "If you have a backup, restore it from Settings; with iCloud sync on, your expenses come back on their own.")
        return [lead, kept, recover].compactMap { $0 }.joined(separator: " ")
    }
}
