import Foundation
import SwiftData

/// Single-row settings store. Use `current(in:)` to fetch or create it.
/// With CloudKit two devices can each create a row; `current` always picks
/// the oldest so they converge on one.
///
/// V1's class is frozen: its stored properties are what 1.0 through 1.6
/// wrote, and `MonthlioSchemaTests` pins them. Everything the app does
/// with settings lives on the V5 class below, which `AppSettings` names.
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
    }
}

/// V5 adds `updatedAt`, so two settings rows merging after a device's
/// first import keep the most recent edit instead of the oldest row's
/// values.
extension MonthlioSchemaV5 {
    @Model
    final class AppSettings {
        var monthlyIncome: Decimal = 0
        /// Legacy; see the V1 class.
        var notificationsEnabled: Bool = false
        var createdAt: Date = Date.now
        /// Empty means "use the device locale's currency".
        var baseCurrencyCode: String = ""
        /// Legacy; see the V1 class.
        var requireAuthentication: Bool = false
        /// When income or the base currency was last edited, on any device;
        /// nil on a row no 1.7-or-later build has edited. Added in schema
        /// version 5. Device A had an income; on new device B the user typed
        /// another before the first import landed, and a second row was
        /// born. The import brought A's older row, the dedupe kept the
        /// oldest row's values, and B's figure vanished with nothing to say
        /// why. The dedupe lets the most recent edit win now.
        var updatedAt: Date?

        init(
            monthlyIncome: Decimal = 0,
            notificationsEnabled: Bool = false,
            baseCurrencyCode: String = "",
            requireAuthentication: Bool = false,
            createdAt: Date = .now,
            updatedAt: Date? = nil
        ) {
            self.monthlyIncome = monthlyIncome
            self.notificationsEnabled = notificationsEnabled
            self.baseCurrencyCode = baseCurrencyCode
            self.requireAuthentication = requireAuthentication
            self.createdAt = createdAt
            self.updatedAt = updatedAt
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
        /// first sync) into the oldest, which survives on every device so they
        /// converge on one. For income and base, the most recent edit wins a
        /// field it set; rows no stamping build has edited count only when no
        /// stamped row set the field, and among those the oldest wins, as
        /// before. One stamp covers both fields, so a value at its default
        /// never beats a set one: a base picked on one device must not zero
        /// the income typed on another. Rows created within a millisecond of
        /// the oldest are ties and stay, as every other dedupe rule keeps
        /// ties: a local tie-break would delete the other device's row on
        /// each side. Returns the survivor.
        @discardableResult
        static func deduplicate(in context: ModelContext) -> AppSettings? {
            let descriptor = FetchDescriptor<AppSettings>(sortBy: [SortDescriptor(\.createdAt)])
            guard let rows = try? context.fetch(descriptor), let primary = rows.first else { return nil }
            guard rows.count > 1 else { return primary }
            let others = rows.dropFirst().filter { $0.createdAt.timeIntervalSince(primary.createdAt) > StoreMaintenance.timestampTolerance }
            guard !others.isEmpty else { return primary }

            let merged = [primary] + others
            let stamped = merged.filter { $0.updatedAt != nil }.sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
            let income = stamped.first { $0.monthlyIncome != 0 }?.monthlyIncome ?? merged.first { $0.monthlyIncome != 0 }?.monthlyIncome
            let base = stamped.first { !$0.baseCurrencyCode.isEmpty }?.baseCurrencyCode ?? merged.first { !$0.baseCurrencyCode.isEmpty }?.baseCurrencyCode
            if let income, primary.monthlyIncome != income { primary.monthlyIncome = income }
            if let base, primary.baseCurrencyCode != base { primary.baseCurrencyCode = base }
            if let latest = stamped.first?.updatedAt, primary.updatedAt != latest { primary.updatedAt = latest }
            for other in others {
                primary.notificationsEnabled = primary.notificationsEnabled || other.notificationsEnabled
                primary.requireAuthentication = primary.requireAuthentication || other.requireAuthentication
                context.delete(other)
            }
            context.saveReporting("the settings clean-up")
            return primary
        }
    }
}

typealias AppSettings = MonthlioSchemaV5.AppSettings
