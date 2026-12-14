import Foundation
import UniformTypeIdentifiers

extension UTType {
    /// A Monthlio backup: JSON under its own extension, declared in
    /// project.yml (Info.plist) as an exported type conforming to JSON, so
    /// Files shows it as a Monthlio Backup and a file from Mail, Messages or
    /// AirDrop opens in Monthlio instead of only through the picker, whose
    /// JSON filter showed every JSON file on the device.
    static let monthlioBackup = UTType(exportedAs: "com.monthlio.backup", conformingTo: .json)
    /// A backup sealed with a passphrase (`BackupCipher`): a JSON envelope
    /// under its own extension, declared beside the plain one.
    static let monthlioSealedBackup = UTType(exportedAs: "com.monthlio.backup.sealed", conformingTo: .json)
}

/// Versioned, self-describing JSON backup of everything the app stores.
/// Money is written as strings so no reader has to guess how a JSON number
/// was rounded; dates are ISO 8601. Enum values use their raw names.
struct BackupDocument: Codable, Equatable {
    static let format = "monthlio-backup"
    static let currentVersion = 1

    var format: String = BackupDocument.format
    var version: Int = BackupDocument.currentVersion
    var exportedAt: Date
    var appVersion: String?
    var settings: SettingsRecord?
    var expenses: [ExpenseRecord]
    var budgets: [BudgetRecord]
    var exchangeRates: [ExchangeRateRecord]
    var snapshots: [SnapshotRecord]
    /// The user's own categories; absent in backups from before schema
    /// version 6, and ignored by the versions before it.
    var customCategories: [CustomCategoryRecord]?
    /// Every recorded price change; absent in backups from before schema
    /// version 6.
    var priceChanges: [PriceChangeRecord]?

    /// The two fields read before the rest, so a file from a newer format
    /// that drops or renames a field the current struct needs is reported
    /// as newer, not as "not a backup".
    struct Header: Codable {
        var format: String
        var version: Int
    }

    struct SettingsRecord: Codable, Equatable {
        var monthlyIncome: String
        var baseCurrencyCode: String
        /// Legacy flags (device settings since 1.4), still written so a
        /// backup restores on 1.3 and carried over on a restore here.
        var notificationsEnabled: Bool
        var requireAuthentication: Bool
    }

    struct ExpenseRecord: Codable, Equatable {
        var id: UUID
        var name: String
        var amount: String
        var currencyCode: String
        var category: String
        var cadence: String
        var dueDay: Int?
        var chargeDate: Date?
        var isActive: Bool
        var notes: String?
        var createdAt: Date
        var previousAmount: String?
        var amountChangedAt: Date?
        /// "#RRGGBB"; absent in backups from before 1.4.
        var colorHex: String?
        /// The expense's own notification; absent in backups from before 1.5.
        var reminderDate: Date?
        /// The last day of a free trial; absent before schema version 6.
        var trialEndsAt: Date?
        /// A category of the user's own, by its id; absent before schema version 6.
        var customCategoryID: UUID?
    }

    struct CustomCategoryRecord: Codable, Equatable {
        var id: UUID
        var name: String
        var symbol: String
        var colorHex: String
        var sortOrder: Int
        var createdAt: Date
    }

    struct PriceChangeRecord: Codable, Equatable {
        var id: UUID
        var expenseID: UUID
        var previousAmount: String
        var newAmount: String
        var currencyCode: String
        var changedAt: Date
    }

    struct BudgetRecord: Codable, Equatable {
        var category: String
        var cap: String
    }

    struct ExchangeRateRecord: Codable, Equatable {
        var code: String
        var rateToBase: String
        var baseCode: String
        var updatedAt: Date
    }

    struct SnapshotRecord: Codable, Equatable {
        var year: Int
        var month: Int
        var total: String
        var updatedAt: Date
        /// The base currency the total is in; absent in backups from before
        /// 1.5, where it is the backup's base currency.
        var currencyCode: String?
    }

    /// ISO 8601 with fractional seconds, so rows created in the same second
    /// keep their order after a restore. Files from before this read fine:
    /// the decoder accepts whole seconds too.
    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
        }
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text) { return date }
            if let date = try? Date.ISO8601FormatStyle().parse(text) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not an ISO 8601 date: \(text)")
        }
        return decoder
    }

    /// The extension `UTType.monthlioBackup` is declared with. Backups made
    /// before 1.7 end in `.json`; the picker still accepts those.
    static let fileExtension = "monthliobackup"
    static let sealedFileExtension = "monthliosealed"

    /// Filename like "Monthlio Backup 2026-09-24.monthliobackup", or with
    /// the time, "Monthlio Backup 2026-09-24 19-45-03.monthliobackup", for
    /// the automatic backups, of which a day can hold several.
    static func fileName(for date: Date = .now, withTime: Bool = false, sealed: Bool = false) -> String {
        var stamp = date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day().dateSeparator(.dash))
        if withTime {
            let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
            stamp += String(format: " %02d-%02d-%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
        }
        return "Monthlio Backup \(stamp).\(sealed ? sealedFileExtension : fileExtension)"
    }
}

enum BackupError: LocalizedError, Equatable {
    case notABackup
    case unsupportedVersion(Int)
    case unreadable
    /// The right format and version, yet a field is missing or malformed:
    /// the file was edited or damaged.
    case damaged(String)

    var errorDescription: String? {
        switch self {
        case .notABackup:
            String(localized: "That file isn't a Monthlio backup.")
        case .unsupportedVersion(let version):
            String(localized: "This backup was made by a newer version of Monthlio (format \(version)). Update the app to restore it.")
        case .unreadable:
            String(localized: "The file couldn't be read.")
        case .damaged(let detail):
            String(localized: "This Monthlio backup is damaged: \(detail).")
        }
    }
}

extension Decimal {
    /// Locale-independent text, e.g. "1500" or "15.49".
    var backupString: String { "\(self)" }

    init?(backupString: String) {
        guard let value = Decimal(string: backupString.trimmingCharacters(in: .whitespaces), locale: Locale(identifier: "en_US_POSIX")),
              value.isFinite, !value.isNaN else { return nil }
        self = value
    }
}
