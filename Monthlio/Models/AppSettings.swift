import Foundation
import SwiftData

/// Single-row settings store. Use `current(in:)` to fetch or create it.
/// With CloudKit two devices can each create a row; `current` always picks
/// the oldest so they converge on one.
extension MonthlioSchemaV1 {
    @Model
    final class AppSettings {
        var monthlyIncome: Decimal = 0
        /// Legacy, written by 1.3 and earlier: reminders are a device setting
        /// since 1.4 (`DeviceSettings`). The field stays because CloudKit never
        /// drops one and the V1 schema is frozen; `DeviceSettings.migrateIfNeeded`
        /// reads it once per install, backups still carry it so an older
        /// version can restore them, and no setting writes it anymore (the
        /// row merge and a restore only carry it over). README's shipping
        /// checklist says when the migration can go.
        var notificationsEnabled: Bool = false
        var createdAt: Date = Date.now
        /// Empty means "use the device locale's currency".
        var baseCurrencyCode: String = ""
        /// Legacy, written by 1.3 and earlier: the lock is a device setting
        /// since 1.4 (`DeviceSettings`), because a lock synced from another
        /// device could lock out one without a passcode. Kept for the same
        /// reasons as `notificationsEnabled`; the migration adopts it only
        /// where this device can authenticate.
        var requireAuthentication: Bool = false

        init(
            monthlyIncome: Decimal = 0,
            notificationsEnabled: Bool = false,
            baseCurrencyCode: String = "",
            requireAuthentication: Bool = false,
            createdAt: Date = .now
        ) {
            self.monthlyIncome = monthlyIncome
            self.notificationsEnabled = notificationsEnabled
            self.baseCurrencyCode = baseCurrencyCode
            self.requireAuthentication = requireAuthentication
            self.createdAt = createdAt
        }

        var hasIncome: Bool { monthlyIncome > 0 }

        var resolvedBaseCurrencyCode: String {
            baseCurrencyCode.isEmpty ? CurrencyFormat.localeCode : baseCurrencyCode
        }

        /// The oldest settings row, or nil if none exists yet. Never inserts.
        static func existing(in context: ModelContext) -> AppSettings? {
            var descriptor = FetchDescriptor<AppSettings>(sortBy: [SortDescriptor(\.createdAt)])
            descriptor.fetchLimit = 1
            return try? context.fetch(descriptor).first
        }

        /// The oldest settings row, creating one if the store has none.
        /// Only call from a write path so a fresh device doesn't race sync.
        static func current(in context: ModelContext) -> AppSettings {
            if let existing = existing(in: context) {
                return existing
            }
            let settings = AppSettings()
            context.insert(settings)
            return settings
        }

        /// Collapses duplicate rows (two devices each created one before their
        /// first sync) into the oldest. Non-default values from newer rows win
        /// where the oldest is still at its default. Rows created within a
        /// millisecond of the oldest are ties and stay, as every other dedupe
        /// rule keeps ties: a local tie-break would delete the other device's
        /// row on each side. Returns the survivor.
        @discardableResult
        static func deduplicate(in context: ModelContext) -> AppSettings? {
            let descriptor = FetchDescriptor<AppSettings>(sortBy: [SortDescriptor(\.createdAt)])
            guard let rows = try? context.fetch(descriptor), let primary = rows.first else { return nil }
            guard rows.count > 1 else { return primary }

            for other in rows.dropFirst() where other.createdAt.timeIntervalSince(primary.createdAt) > StoreMaintenance.timestampTolerance {
                if primary.monthlyIncome == 0 { primary.monthlyIncome = other.monthlyIncome }
                if primary.baseCurrencyCode.isEmpty { primary.baseCurrencyCode = other.baseCurrencyCode }
                primary.notificationsEnabled = primary.notificationsEnabled || other.notificationsEnabled
                primary.requireAuthentication = primary.requireAuthentication || other.requireAuthentication
                context.delete(other)
            }
            context.saveReporting("the settings clean-up")
            return primary
        }
    }
}

typealias AppSettings = MonthlioSchemaV1.AppSettings
