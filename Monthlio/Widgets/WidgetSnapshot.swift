import Foundation
import SwiftUI

/// Everything the widget shows, written by the app whenever expenses,
/// settings or rates change and read by the extension through the App
/// Group container. Money travels as strings, like the backup format, so
/// nothing is rounded on the way.
///
/// This file is compiled into both the app and the widget extension.
struct WidgetSnapshot: Codable, Equatable {
    static let appGroup = "group.com.monthlio.app"
    static let fileName = "widget-snapshot.json"
    static let currentVersion = 1
    /// How far ahead the app precomputes charges, so the widget keeps
    /// counting down for weeks without the app being opened.
    static let chargeWindowDays = 60

    struct Charge: Codable, Equatable, Identifiable {
        var id: String
        var name: String
        var amount: String
        var currencyCode: String
        /// Start of the day the charge hits.
        var date: Date
        var category: String
        /// A Pro user's custom color, "#RRGGBB"; nil means the category color.
        var colorHex: String?
        /// The symbol of a category of the user's own; nil means the
        /// built-in category's. Absent in files from before custom categories.
        var symbol: String?

        var color: Color? {
            colorHex.flatMap { Color(hex: $0) }
        }

        /// What the tile draws: the custom category's symbol, else the built-in's.
        var symbolName: String { symbol ?? categoryValue.symbol }

        var amountValue: Decimal {
            Decimal(string: amount, locale: Locale(identifier: "en_US_POSIX")) ?? 0
        }

        var categoryValue: ExpenseCategory {
            ExpenseCategory(rawValue: category) ?? .other
        }
    }

    var version: Int = WidgetSnapshot.currentVersion
    var generatedAt: Date
    var baseCurrencyCode: String
    /// "yyyy-MM" the totals were computed for.
    var monthKey: String
    var monthlyTotal: String
    /// Recurring expenses only; shown once `monthKey` is in the past so a
    /// one-time charge doesn't linger into next month.
    var recurringMonthlyTotal: String
    var activeCount: Int
    /// Active recurring expenses only, shown with `recurringMonthlyTotal`
    /// once the month has rolled over. Absent in older snapshots.
    var recurringActiveCount: Int?
    /// The month after `monthKey`, counted as the dashboard will count it:
    /// its recurring money plus the one-time charges dated in it. Shown
    /// once the month has rolled over, until the app writes a fresh
    /// snapshot, which can be days; a snapshot from the 28th with a flight
    /// on the 3rd showed the recurring total beside "Flight" as the next
    /// charge. Absent in older snapshots, which fall back to the recurring
    /// total.
    var nextMonthTotal: String?
    var nextMonthActiveCount: Int?
    /// True when the app lock is on: widgets hide names and amounts.
    var discreet: Bool
    /// Sorted by date, `chargeWindowDays` ahead of `generatedAt`.
    var charges: [Charge]

    /// "yyyy-MM" for the month `date` falls in. The one place the key is
    /// spelled: `MonthSnapshot.key` and every current-month check come
    /// here, so a calendar fix never has to be repeated.
    static func monthKey(for date: Date, calendar: Calendar = .gregorianLocal) -> String {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return monthKey(year: parts.year ?? 0, month: parts.month ?? 0)
    }

    static func monthKey(year: Int, month: Int) -> String {
        String(format: "%04d-%02d", year, month)
    }

    /// The key of the month after `key`, or nil for a key that isn't one.
    static func monthKey(after key: String) -> String? {
        let parts = key.split(separator: "-")
        guard parts.count == 2, let year = Int(parts[0]), let month = Int(parts[1]), (1...12).contains(month) else { return nil }
        return month == 12 ? monthKey(year: year + 1, month: 1) : monthKey(year: year, month: month + 1)
    }
}

/// Reads and writes the snapshot in the shared container.
enum WidgetSnapshotStore {
    static var fileURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: WidgetSnapshot.appGroup)?
            .appending(path: WidgetSnapshot.fileName)
    }

    static func load(from url: URL? = fileURL) -> WidgetSnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(WidgetSnapshot.self, from: data),
              snapshot.version <= WidgetSnapshot.currentVersion else { return nil }
        return snapshot
    }

    static func save(_ snapshot: WidgetSnapshot, to url: URL? = fileURL) throws {
        guard let url else { throw CocoaError(.fileNoSuchFile) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        // Readable only after the device's first unlock, which is when the
        // widget runs; the file is encrypted at rest like the store.
        try encoder.encode(snapshot).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

/// What one timeline entry renders.
struct WidgetEntryContent: Equatable {
    var date: Date
    var baseCurrencyCode: String
    var monthlyTotal: Decimal?
    var activeCount: Int
    var nextCharge: WidgetSnapshot.Charge?
    var daysUntilNext: Int?
    /// The next few charges from `date`, `nextCharge` first.
    var upcoming: [WidgetSnapshot.Charge]
    /// The large family's list: the charges within
    /// `WidgetTimelineBuilder.listWindowDays` of `date`, the first
    /// `listCount` of them, and how many there are in all.
    var thirtyDays: [WidgetSnapshot.Charge] = []
    var thirtyDayCount = 0
    var isDiscreet: Bool
    /// The app hasn't refreshed the snapshot in a long time.
    var isStale: Bool
    var hasData: Bool

    /// Sample content for the gallery and placeholders.
    static func placeholder(now: Date = .now, calendar: Calendar = .gregorianLocal) -> WidgetEntryContent {
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today) ?? today }
        let charges = [
            WidgetSnapshot.Charge(id: "rent", name: "Rent", amount: "1850", currencyCode: "USD", date: day(3), category: ExpenseCategory.housing.rawValue),
            WidgetSnapshot.Charge(id: "netflix", name: "Netflix", amount: "15.49", currencyCode: "USD", date: day(5), category: ExpenseCategory.subscriptions.rawValue),
            WidgetSnapshot.Charge(id: "electric", name: "Electric", amount: "95", currencyCode: "USD", date: day(9), category: ExpenseCategory.utilities.rawValue),
            WidgetSnapshot.Charge(id: "gym", name: "Gym", amount: "45", currencyCode: "USD", date: day(12), category: ExpenseCategory.health.rawValue),
            WidgetSnapshot.Charge(id: "phone", name: "Phone", amount: "60", currencyCode: "USD", date: day(15), category: ExpenseCategory.phone.rawValue),
            WidgetSnapshot.Charge(id: "internet", name: "Internet", amount: "70", currencyCode: "USD", date: day(22), category: ExpenseCategory.utilities.rawValue),
        ]
        return WidgetEntryContent(
            date: now,
            baseCurrencyCode: "USD",
            monthlyTotal: Decimal(string: "3459.29"),
            activeCount: 13,
            nextCharge: charges[0],
            daysUntilNext: 3,
            upcoming: Array(charges.prefix(WidgetTimelineBuilder.upcomingCount)),
            thirtyDays: charges,
            thirtyDayCount: charges.count,
            isDiscreet: false,
            isStale: false,
            hasData: true
        )
    }
}

/// Turns a snapshot into dated entries so "in 3 days" counts down at
/// midnight without the app running.
enum WidgetTimelineBuilder {
    static let staleAfterDays = 60
    static let upcomingCount = 3
    /// The large family lists the next 30 days, as the Upcoming tab does,
    /// up to what fits.
    static let listWindowDays = 30
    static let listCount = 6

    /// One entry for now, then one per midnight for `days` days.
    static func entries(from snapshot: WidgetSnapshot?, now: Date = .now, days: Int = 14, calendar: Calendar = .gregorianLocal) -> [WidgetEntryContent] {
        let startOfToday = calendar.startOfDay(for: now)
        var dates = [now]
        for offset in 1...max(days, 1) {
            if let date = calendar.date(byAdding: .day, value: offset, to: startOfToday) { dates.append(date) }
        }
        return dates.map { content(from: snapshot, at: $0, calendar: calendar) }
    }

    static func content(from snapshot: WidgetSnapshot?, at date: Date, calendar: Calendar = .gregorianLocal) -> WidgetEntryContent {
        guard let snapshot else {
            return WidgetEntryContent(
                date: date,
                baseCurrencyCode: Locale.current.currency?.identifier ?? "USD",
                monthlyTotal: nil,
                activeCount: 0,
                nextCharge: nil,
                daysUntilNext: nil,
                upcoming: [],
                isDiscreet: false,
                isStale: false,
                hasData: false
            )
        }
        let today = calendar.startOfDay(for: date)
        let upcoming = snapshot.charges.filter { calendar.startOfDay(for: $0.date) >= today }
        let next = upcoming.first
        let windowEnd = calendar.date(byAdding: .day, value: listWindowDays, to: today) ?? today
        let thirtyDays = upcoming.filter { calendar.startOfDay(for: $0.date) < windowEnd }
        let days = next.map { calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: $0.date)).day ?? 0 }
        let entryMonth = WidgetSnapshot.monthKey(for: date, calendar: calendar)
        let totalText: String
        let activeCount: Int
        if entryMonth == snapshot.monthKey {
            totalText = snapshot.monthlyTotal
            activeCount = snapshot.activeCount
        } else if entryMonth == WidgetSnapshot.monthKey(after: snapshot.monthKey), let nextTotal = snapshot.nextMonthTotal {
            // The month rolled over: what the app worked out for it.
            totalText = nextTotal
            activeCount = snapshot.nextMonthActiveCount ?? snapshot.recurringActiveCount ?? snapshot.activeCount
        } else {
            // Further on, or an older snapshot: only the recurring money is known.
            totalText = snapshot.recurringMonthlyTotal
            activeCount = snapshot.recurringActiveCount ?? snapshot.activeCount
        }
        let age = calendar.dateComponents([.day], from: snapshot.generatedAt, to: date).day ?? 0

        return WidgetEntryContent(
            date: date,
            baseCurrencyCode: snapshot.baseCurrencyCode,
            monthlyTotal: Decimal(string: totalText, locale: Locale(identifier: "en_US_POSIX")),
            activeCount: activeCount,
            nextCharge: next,
            daysUntilNext: days,
            upcoming: Array(upcoming.prefix(upcomingCount)),
            thirtyDays: Array(thirtyDays.prefix(listCount)),
            thirtyDayCount: thirtyDays.count,
            isDiscreet: snapshot.discreet,
            isStale: age > staleAfterDays,
            hasData: true
        )
    }
}
