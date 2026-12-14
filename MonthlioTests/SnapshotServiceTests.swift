import SwiftData
import XCTest
@testable import Monthlio

final class SnapshotServiceTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)

    private func date(_ year: Int, _ month: Int, _ day: Int = 15) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func snapshots() -> [MonthSnapshot] {
        [
            MonthSnapshot(year: 2026, month: 3, total: 3000),
            MonthSnapshot(year: 2026, month: 7, total: 3200),
            MonthSnapshot(year: 2026, month: 8, total: 3300),
            MonthSnapshot(year: 2026, month: 9, total: 3453),
        ]
    }

    func testHistoryReturnsWindowOldestFirst() {
        let history = SnapshotService.history(from: snapshots().shuffled(), months: 3, now: date(2026, 9), calendar: calendar)
        XCTAssertEqual(history.map(\.key), ["2026-07", "2026-08", "2026-09"])
    }

    func testHistoryOmitsMissingMonthsAndOlderOnes() {
        let history = SnapshotService.history(from: snapshots(), months: 6, now: date(2026, 9), calendar: calendar)
        XCTAssertEqual(history.map(\.key), ["2026-07", "2026-08", "2026-09"])
    }

    func testMonthsInAnotherCurrencyStayOutOfTheChartAndTheDelta() {
        let mixed = snapshots() + [MonthSnapshot(year: 2026, month: 6, total: 2800, currencyCode: "EUR")]
        let usd = SnapshotService.history(from: mixed, months: 6, now: date(2026, 9), calendar: calendar, base: "USD")
        XCTAssertEqual(usd.map(\.key), ["2026-07", "2026-08", "2026-09"], "a EUR month is not charted under USD")
        let eur = SnapshotService.history(from: mixed, months: 6, now: date(2026, 9), calendar: calendar, base: "EUR")
        XCTAssertEqual(eur.map(\.key), ["2026-06", "2026-07", "2026-08", "2026-09"], "months without a currency of their own read as the base")

        let foreignPrevious = [MonthSnapshot(year: 2026, month: 8, total: 3300, currencyCode: "EUR")]
        XCTAssertNil(SnapshotService.delta(currentTotal: 3453, snapshots: foreignPrevious, now: date(2026, 9), calendar: calendar, base: "USD"))
        XCTAssertNotNil(SnapshotService.delta(currentTotal: 3453, snapshots: foreignPrevious, now: date(2026, 9), calendar: calendar, base: "EUR"))
    }

    @MainActor
    func testRecordKeepsOneRowPerMonthAndTouchesItOnlyOnChange() throws {
        let container = try TestContainer.make()
        let context = container.mainContext
        let now = date(2026, 9, 20)

        SnapshotService.record(total: 3000, currencyCode: "USD", in: context, now: now, calendar: calendar)
        var rows = try context.fetch(FetchDescriptor<MonthSnapshot>())
        XCTAssertEqual(rows.map(\.key), ["2026-09"])
        XCTAssertEqual(rows.first?.total, 3000)
        XCTAssertEqual(rows.first?.currencyCode, "USD")
        XCTAssertEqual(rows.first?.updatedAt, now)

        SnapshotService.record(total: 3000, currencyCode: "USD", in: context, now: now.addingTimeInterval(3600), calendar: calendar)
        rows = try context.fetch(FetchDescriptor<MonthSnapshot>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.updatedAt, now, "an unchanged total is a no-op")

        let later = now.addingTimeInterval(7200)
        SnapshotService.record(total: 3100, currencyCode: "USD", in: context, now: later, calendar: calendar)
        rows = try context.fetch(FetchDescriptor<MonthSnapshot>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.total, 3100)
        XCTAssertEqual(rows.first?.updatedAt, later)

        SnapshotService.record(total: 3300, currencyCode: "USD", in: context, now: date(2026, 10, 5), calendar: calendar)
        XCTAssertEqual(Set(try context.fetch(FetchDescriptor<MonthSnapshot>()).map(\.key)), ["2026-09", "2026-10"], "a new month gets its own row")

        // A duplicate key left by a sync merge doesn't break the upsert,
        // and no row for the month is left with the old figure.
        context.insert(MonthSnapshot(year: 2026, month: 10, total: 1, updatedAt: date(2026, 10, 1)))
        try context.save()
        SnapshotService.record(total: 3400, currencyCode: "USD", in: context, now: date(2026, 10, 6), calendar: calendar)
        let october = try context.fetch(FetchDescriptor<MonthSnapshot>()).filter { $0.key == "2026-10" }
        XCTAssertEqual(october.count, 2)
        XCTAssertTrue(october.allSatisfy { $0.total == 3400 })
    }

    /// Two devices that wrote October before their first sync leave 3,400
    /// (stale) and 400. Deleting an expense makes the total 3,000; had
    /// `record` updated only the 400 row, the larger-total rule would then
    /// have deleted it and frozen the month at 3,400.
    @MainActor
    func testRecordWritesTheTotalToEveryRowForTheMonthSoTheDuplicateRuleKeepsItRight() throws {
        let container = try TestContainer.make()
        let context = container.mainContext
        context.insert(MonthSnapshot(year: 2026, month: 10, total: 3400, updatedAt: date(2026, 10, 2), currencyCode: "USD"))
        context.insert(MonthSnapshot(year: 2026, month: 10, total: 400, updatedAt: date(2026, 10, 3), currencyCode: "USD"))
        try context.save()

        SnapshotService.record(total: 3000, currencyCode: "USD", in: context, now: date(2026, 10, 6), calendar: calendar)
        XCTAssertEqual(try context.fetch(FetchDescriptor<MonthSnapshot>()).map(\.total), [3000, 3000])

        StoreMaintenance.deduplicate(in: context)
        XCTAssertEqual(Set(try context.fetch(FetchDescriptor<MonthSnapshot>()).map(\.total)), [3000], "whatever survives carries the new total")

        // A row that already agrees is left alone, so the rule can collapse
        // the pair onto the newest write.
        context.insert(MonthSnapshot(year: 2026, month: 11, total: 3000, updatedAt: date(2026, 11, 2), currencyCode: "USD"))
        context.insert(MonthSnapshot(year: 2026, month: 11, total: 400, updatedAt: date(2026, 11, 3), currencyCode: "USD"))
        try context.save()
        SnapshotService.record(total: 3000, currencyCode: "USD", in: context, now: date(2026, 11, 6), calendar: calendar)
        let november = try context.fetch(FetchDescriptor<MonthSnapshot>()).filter { $0.key == "2026-11" }
        XCTAssertEqual(november.map(\.total), [3000, 3000])
        XCTAssertEqual(november.map(\.updatedAt).sorted(), [date(2026, 11, 2), date(2026, 11, 6)])
        StoreMaintenance.deduplicate(in: context)
        let kept = try context.fetch(FetchDescriptor<MonthSnapshot>()).filter { $0.key == "2026-11" }
        XCTAssertEqual(kept.map(\.updatedAt), [date(2026, 11, 6)], "one row, the newest write")
    }

    /// A weekly 140 is 606.666… a month at Decimal's full precision; the
    /// SQLite store gives back 15 digits of it. Before rounding, every
    /// launch read a different total and rewrote the row.
    @MainActor
    func testATotalReadBackFromDiskIsNotRecordedAgain() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "snapshots-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "default.store")
        let total = Cadence.weekly.monthlyEquivalent(of: 140)
        let now = date(2026, 9, 20)

        let first = try ModelContainer(for: MonthlioApp.schema, migrationPlan: MonthlioMigrationPlan.self, configurations: [ModelConfiguration(url: url, cloudKitDatabase: .none)])
        SnapshotService.record(total: total, currencyCode: "USD", in: first.mainContext, now: now, calendar: calendar)

        let reopened = try ModelContainer(for: MonthlioApp.schema, migrationPlan: MonthlioMigrationPlan.self, configurations: [ModelConfiguration(url: url, cloudKitDatabase: .none)])
        let context = reopened.mainContext
        let stored = try XCTUnwrap(try context.fetch(FetchDescriptor<MonthSnapshot>()).first)
        XCTAssertEqual(stored.total, Decimal(string: "606.67"), "kept in the currency's minor units, which survive the store's double")

        SnapshotService.record(total: total, currencyCode: "USD", in: context, now: now.addingTimeInterval(3600), calendar: calendar)
        XCTAssertEqual(stored.updatedAt, now, "the same total after a relaunch is a no-op")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<MonthSnapshot>()), 1)

        SnapshotService.record(total: Cadence.weekly.monthlyEquivalent(of: 141), currencyCode: "USD", in: context, now: now.addingTimeInterval(7200), calendar: calendar)
        XCTAssertEqual(stored.total, Decimal(string: "611"), "a real change is still recorded")
        XCTAssertEqual(stored.updatedAt, now.addingTimeInterval(7200))
    }

    @MainActor
    func testBackfillFillsTheMonthsTheAppWasNotOpenedIn() throws {
        let container = try TestContainer.make()
        let context = container.mainContext
        context.insert(MonthSnapshot(year: 2026, month: 8, total: 1500, updatedAt: date(2026, 8, 20), currencyCode: "USD"))
        context.insert(MonthSnapshot(year: 2026, month: 11, total: 1700, updatedAt: date(2026, 11, 20), currencyCode: "USD"))
        try context.save()
        let expenses = [
            Expense(name: "Rent", amount: 1500, currencyCode: "USD", category: .housing, cadence: .monthly, dueDay: 1),
            Expense(name: "Repair", amount: 240, currencyCode: "USD", category: .other, cadence: .oneTime, chargeDate: ChargeDay.stored(date(2026, 10, 10), calendar: calendar)),
            Expense(name: "Gym", amount: 40, currencyCode: "USD", category: .health, cadence: .monthly, dueDay: 15, chargeDate: ChargeDay.stored(date(2026, 12, 15), calendar: calendar)),
            Expense(name: "Old gym", amount: 99, currencyCode: "USD", category: .health, cadence: .monthly, dueDay: 15, isActive: false),
        ]
        let usd = CurrencyConverter(baseCode: "USD")

        let added = SnapshotService.backfill(expenses: expenses, snapshots: try context.fetch(FetchDescriptor<MonthSnapshot>()), converter: usd, in: context, now: date(2026, 12, 10), calendar: calendar)
        XCTAssertEqual(added, ["2026-09", "2026-10"])
        let rows = try context.fetch(FetchDescriptor<MonthSnapshot>(sortBy: [SortDescriptor(\.key)]))
        XCTAssertEqual(rows.map(\.key), ["2026-08", "2026-09", "2026-10", "2026-11"], "the current month is record's")
        XCTAssertEqual(rows.map(\.total), [1500, 1500, 1740, 1700], "October has the repair; the gym's first payment is in December; the paused one never counts")
        XCTAssertEqual(rows[1].updatedAt, calendar.date(from: DateComponents(year: 2026, month: 9, day: 30, hour: 23, minute: 59, second: 59)), "as of the month's end")
        XCTAssertEqual(rows.map(\.currencyCode), ["USD", "USD", "USD", "USD"])

        XCTAssertTrue(SnapshotService.backfill(expenses: expenses, snapshots: rows, converter: usd, in: context, now: date(2026, 12, 10), calendar: calendar).isEmpty, "a second pass adds nothing")
        XCTAssertEqual(rows[0].total, 1500, "an existing row is never overwritten")
        XCTAssertEqual(SnapshotService.history(from: rows, months: 6, now: date(2026, 12, 10), calendar: calendar, base: "USD").map(\.key), ["2026-08", "2026-09", "2026-10", "2026-11"])
    }

    @MainActor
    func testBackfillLeavesAMonthWhoseRateIsMissingAndNeedsAMonthToStartFrom() throws {
        let container = try TestContainer.make()
        let context = container.mainContext
        let expenses = [
            Expense(name: "Rent", amount: 1500, currencyCode: "USD", category: .housing, cadence: .monthly, dueDay: 1),
            Expense(name: "Hotel", amount: 400, currencyCode: "CHF", category: .other, cadence: .oneTime, chargeDate: ChargeDay.stored(date(2026, 10, 10), calendar: calendar)),
        ]
        let usd = CurrencyConverter(baseCode: "USD")
        XCTAssertTrue(SnapshotService.backfill(expenses: expenses, snapshots: [], converter: usd, in: context, now: date(2026, 12, 10), calendar: calendar).isEmpty, "nothing to start from")

        context.insert(MonthSnapshot(year: 2026, month: 8, total: 1500, updatedAt: date(2026, 8, 20), currencyCode: "USD"))
        try context.save()
        let added = SnapshotService.backfill(expenses: expenses, snapshots: try context.fetch(FetchDescriptor<MonthSnapshot>()), converter: usd, in: context, now: date(2026, 12, 10), calendar: calendar)
        XCTAssertEqual(added, ["2026-09", "2026-11"], "October waits for a CHF rate; a 1:1 guess would freeze")

        let withRate = CurrencyConverter(baseCode: "USD", rates: ["CHF": Decimal(string: "1.25")!])
        XCTAssertEqual(SnapshotService.backfill(expenses: expenses, snapshots: try context.fetch(FetchDescriptor<MonthSnapshot>()), converter: withRate, in: context, now: date(2026, 12, 10), calendar: calendar), ["2026-10"])
        XCTAssertEqual(try context.fetch(FetchDescriptor<MonthSnapshot>()).first { $0.key == "2026-10" }?.total, 2000)
    }

    func testTheHistoryWindowIsTheSameUnderABuddhistCalendar() {
        // Month keys are Gregorian; a device that displays the Buddhist or
        // Japanese calendar must get the same window and span.
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = calendar.timeZone
        XCTAssertEqual(SnapshotService.history(from: snapshots(), months: 3, now: date(2026, 9), calendar: buddhist).map(\.key), ["2026-07", "2026-08", "2026-09"])
        XCTAssertEqual(SnapshotService.monthSpan(of: snapshots(), calendar: buddhist), 7)
        XCTAssertEqual(SnapshotService.delta(currentTotal: 3453, snapshots: snapshots(), now: date(2026, 9), calendar: buddhist)?.amount, 153)
    }

    @MainActor
    func testRecordKeysTheMonthByItsGregorianYearUnderABuddhistCalendar() throws {
        let container = try TestContainer.make()
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = calendar.timeZone
        SnapshotService.record(total: 3000, currencyCode: "USD", in: container.mainContext, now: date(2026, 9, 20), calendar: buddhist)
        XCTAssertEqual(try container.mainContext.fetch(FetchDescriptor<MonthSnapshot>()).map(\.key), ["2026-09"], "never 2569-09")
    }

    func testMonthSpanCountsTheWindowNotTheRows() {
        XCTAssertEqual(SnapshotService.monthSpan(of: snapshots(), calendar: calendar), 7, "March to September, with gaps")
        XCTAssertEqual(SnapshotService.monthSpan(of: [MonthSnapshot(year: 2026, month: 9, total: 1)], calendar: calendar), 1)
        XCTAssertEqual(SnapshotService.monthSpan(of: [], calendar: calendar), 0)
    }

    func testDeltaAgainstPreviousMonth() {
        let delta = SnapshotService.delta(currentTotal: 3453, snapshots: snapshots(), now: date(2026, 9), calendar: calendar)
        XCTAssertEqual(delta?.amount, 153)
        XCTAssertEqual(delta?.isIncrease, true)
    }

    func testDeltaIsNilWithoutPreviousMonth() {
        let delta = SnapshotService.delta(currentTotal: 3000, snapshots: snapshots(), now: date(2026, 3), calendar: calendar)
        XCTAssertNil(delta)
    }

    func testDeltaHandlesYearBoundary() {
        let history = [MonthSnapshot(year: 2025, month: 12, total: 100)]
        let delta = SnapshotService.delta(currentTotal: 90, snapshots: history, now: date(2026, 1), calendar: calendar)
        XCTAssertEqual(delta?.amount, -10)
        XCTAssertEqual(delta?.isIncrease, false)
    }

    /// Every other history test stays inside one year; the window, the
    /// span, the delta and the backfill all step months and must cross a
    /// December.
    @MainActor
    func testTheWindowTheSpanAndTheBackfillCrossAYearBoundary() throws {
        let rows = [
            MonthSnapshot(year: 2025, month: 11, total: 3000, updatedAt: date(2025, 11, 20), currencyCode: "USD"),
            MonthSnapshot(year: 2025, month: 12, total: 3100, updatedAt: date(2025, 12, 20), currencyCode: "USD"),
            MonthSnapshot(year: 2026, month: 2, total: 3300, updatedAt: date(2026, 2, 20), currencyCode: "USD"),
        ]
        XCTAssertEqual(SnapshotService.history(from: rows, months: 4, now: date(2026, 2), calendar: calendar).map(\.key), ["2025-11", "2025-12", "2026-02"])
        XCTAssertEqual(SnapshotService.history(from: rows, months: 2, now: date(2026, 1), calendar: calendar).map(\.key), ["2025-12"], "January has no row; December is one month back")
        XCTAssertEqual(SnapshotService.monthSpan(of: rows, calendar: calendar), 4, "November to February")
        XCTAssertEqual(SnapshotService.delta(currentTotal: 3300, snapshots: rows, now: date(2026, 1), calendar: calendar)?.amount, 200, "January's previous month is December")

        let container = try TestContainer.make()
        let context = container.mainContext
        for row in rows { context.insert(row) }
        try context.save()
        let rent = Expense(name: "Rent", amount: 1500, currencyCode: "USD", category: .housing, cadence: .monthly, dueDay: 1)
        let added = SnapshotService.backfill(expenses: [rent], snapshots: rows, converter: CurrencyConverter(baseCode: "USD"), in: context, now: date(2026, 3, 10), calendar: calendar)
        XCTAssertEqual(added, ["2026-01"], "the month missing between December and February")
        let january = try XCTUnwrap(try context.fetch(FetchDescriptor<MonthSnapshot>()).first { $0.key == "2026-01" })
        XCTAssertEqual(january.total, 1500)
        XCTAssertEqual(january.updatedAt, calendar.date(from: DateComponents(year: 2026, month: 1, day: 31, hour: 23, minute: 59, second: 59)))
    }
}
