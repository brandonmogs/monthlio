import Foundation
import SwiftData

/// Month-over-month comparison for the dashboard header.
struct MonthDelta: Equatable {
    let amount: Decimal
    let previousMonthLabel: String

    var isIncrease: Bool { amount > 0 }
    var isFlat: Bool { amount == 0 }
}

/// Keeps one `MonthSnapshot` per month and answers history questions.
/// The array-based helpers are pure so they can be unit tested.
enum SnapshotService {
    /// Snapshots are Gregorian months whatever calendar the device shows,
    /// so a Buddhist or Japanese calendar never keys a month by its own
    /// year: a caller's calendar supplies only the time zone (and locale)
    /// that decide which month an instant falls in.
    static func gregorian(_ calendar: Calendar) -> Calendar {
        guard calendar.identifier != .gregorian else { return calendar }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        gregorian.locale = calendar.locale
        return gregorian
    }

    /// Upserts the current month's total, in the base currency it was
    /// computed in and rounded to that currency's minor units. Called
    /// whenever expenses change.
    ///
    /// The rounding is what makes "unchanged" detectable. A weekly 140 is
    /// 606.666… a month at Decimal's full precision, but the SQLite store
    /// keeps a Decimal with a double's 15 digits and gives back
    /// 606.666666666667, so an unrounded comparison saw a change on every
    /// launch and rewrote the row: a new `updatedAt` and, with sync on, a
    /// CloudKit export the other device would have answered in kind.
    /// 606.67 survives the round trip exactly. Everything that compares a
    /// stored total goes through `MonthSnapshot.roundedTotal` for the
    /// same reason.
    static func record(total: Decimal, currencyCode: String = CurrencyFormat.baseCode, in context: ModelContext, now: Date = .now, calendar: Calendar = .gregorianLocal) {
        let calendar = gregorian(calendar)
        let components = calendar.dateComponents([.year, .month], from: now)
        guard let year = components.year, let month = components.month else { return }
        let key = MonthSnapshot.key(year: year, month: month)
        let total = total.rounded(for: currencyCode)

        let descriptor = FetchDescriptor<MonthSnapshot>(predicate: #Predicate { $0.key == key })
        let rows = (try? context.fetch(descriptor)) ?? []
        if rows.isEmpty {
            context.insert(MonthSnapshot(year: year, month: month, total: total, updatedAt: now, currencyCode: currencyCode))
        } else {
            // Every row for the month, not the first one fetched. Sync can
            // leave two (both devices wrote the month before they met), and
            // a stale one passed over here would win the duplicate rule the
            // moment the total fell below it: the larger figure stays, so a
            // month could freeze with money that had been deleted. Rows that
            // already agree keep their updatedAt; the rule then collapses
            // the pair onto the newest write, the same choice on every
            // device.
            let stale = rows.filter { $0.roundedTotal != total || $0.currencyCode != currencyCode }
            guard !stale.isEmpty else { return }
            for row in stale {
                row.total = total
                row.currencyCode = currencyCode
                row.updatedAt = now
            }
        }
        context.saveReporting("the month snapshot")
    }

    /// Writes a row for every month between the oldest snapshot and the
    /// current month that has none, with the total the calculator would
    /// have reckoned at that month's end: the recurring charges that had
    /// started and were active, plus the one-time charges dated in it.
    /// A month gets a row from `record` only if the app was opened in it;
    /// without this a skipped month was a hole in the History chart and
    /// a missing "vs last month" for good, although the data to reckon it
    /// is still in the store. Rows are never overwritten, the current
    /// month is `record`'s, and a month whose charges lack a rate is left
    /// for later, as `record` leaves the current one. Returns the keys
    /// added, oldest first.
    @discardableResult
    static func backfill<E: ExpenseCosting>(expenses: [E], snapshots: [MonthSnapshot], converter: CurrencyConverter, in context: ModelContext, now: Date = .now, calendar: Calendar = .gregorianLocal) -> [String] {
        let calendar = gregorian(calendar)
        guard !expenses.isEmpty,
              let oldest = snapshots.min(by: { ($0.year, $0.month) < ($1.year, $1.month) }),
              var month = calendar.date(from: DateComponents(year: oldest.year, month: oldest.month, day: 1)),
              let currentMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) else { return [] }
        let present = Set(snapshots.map(\.key))
        var added: [String] = []

        while month < currentMonth, let next = calendar.date(byAdding: .month, value: 1, to: month) {
            defer { month = next }
            let components = calendar.dateComponents([.year, .month], from: month)
            guard let year = components.year, let monthNumber = components.month else { continue }
            let key = MonthSnapshot.key(year: year, month: monthNumber)
            guard !present.contains(key) else { continue }
            let monthEnd = calendar.date(byAdding: .second, value: -1, to: next) ?? month
            guard ExpenseCalculator.missingRateCodes(expenses, converter: converter, now: monthEnd, calendar: calendar).isEmpty else { continue }
            let total = ExpenseCalculator.monthlyTotal(expenses, converter: converter, now: monthEnd, calendar: calendar).rounded(for: converter.baseCode)
            context.insert(MonthSnapshot(year: year, month: monthNumber, total: total, updatedAt: monthEnd, currencyCode: converter.baseCode))
            added.append(key)
        }
        if !added.isEmpty { context.saveReporting("the month history") }
        return added
    }

    /// The most recent `months` snapshots ending at `now`, oldest first.
    /// Months with no snapshot are omitted rather than zero-filled, and so
    /// are months recorded in a currency other than `base` (a backup from
    /// a device with another base): a chart never mixes currencies.
    static func history(from snapshots: [MonthSnapshot], months: Int, now: Date = .now, calendar: Calendar = .gregorianLocal, base: String? = nil) -> [MonthSnapshot] {
        guard months > 0 else { return [] }
        let calendar = gregorian(calendar)
        let currentStart = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
        guard let windowStart = calendar.date(byAdding: .month, value: -(months - 1), to: currentStart) else { return [] }

        return deduplicated(snapshots)
            .filter { base.map($0.isIn(base:)) ?? true }
            .filter { $0.monthStart >= windowStart && $0.monthStart <= currentStart }
            .sorted { $0.monthStart < $1.monthStart }
    }

    /// Months from the oldest to the newest snapshot, inclusive: a window
    /// with gaps is described by its span, not by how many rows it has.
    static func monthSpan(of snapshots: [MonthSnapshot], calendar: Calendar = .gregorianLocal) -> Int {
        let calendar = gregorian(calendar)
        guard let first = snapshots.map(\.monthStart).min(), let last = snapshots.map(\.monthStart).max() else { return 0 }
        return (calendar.dateComponents([.month], from: first, to: last).month ?? 0) + 1
    }

    /// One row per month key, keeping the fuller month (the larger total,
    /// then the most recent update), the rule `StoreMaintenance` applies
    /// when it collapses the rows. Sync can briefly produce duplicates
    /// when two devices write the same month.
    static func deduplicated(_ snapshots: [MonthSnapshot]) -> [MonthSnapshot] {
        Dictionary(grouping: snapshots, by: \.key)
            .compactMap { $0.value.max { ($0.roundedTotal, $0.updatedAt) < ($1.roundedTotal, $1.updatedAt) } }
    }

    /// Change between `currentTotal` and the previous month's snapshot, if
    /// any; a previous month recorded in another currency is no comparison.
    static func delta(currentTotal: Decimal, snapshots: [MonthSnapshot], now: Date = .now, calendar: Calendar = .gregorianLocal, base: String? = nil) -> MonthDelta? {
        let calendar = gregorian(calendar)
        guard let previousDate = calendar.date(byAdding: .month, value: -1, to: now) else { return nil }
        let components = calendar.dateComponents([.year, .month], from: previousDate)
        guard let year = components.year, let month = components.month else { return nil }
        let key = MonthSnapshot.key(year: year, month: month)

        guard let previous = deduplicated(snapshots).first(where: { $0.key == key }), base.map(previous.isIn(base:)) ?? true else { return nil }
        return MonthDelta(
            amount: currentTotal - previous.total,
            previousMonthLabel: previous.shortLabel
        )
    }
}
