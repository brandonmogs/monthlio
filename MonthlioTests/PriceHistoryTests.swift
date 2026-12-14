import SwiftData
import XCTest
@testable import Monthlio

@MainActor
final class PriceHistoryTests: XCTestCase {
    private var container: ModelContainer?
    private let converter = CurrencyConverter(baseCode: "USD")
    private let created = Date(timeIntervalSince1970: 1_700_000_000)

    private func makeContext() throws -> ModelContext {
        let container = try TestContainer.make()
        self.container = container
        return container.mainContext
    }

    override func tearDown() async throws {
        container = nil
        try await super.tearDown()
    }

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        Calendar.gregorianLocal.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    /// Every edit of the amount through the form is a row; a correction
    /// within the window is not; "Not a price increase" takes the last
    /// row back and leaves the ones before it.
    func testTheFormWritesTheHistoryAndACorrectionIsForgotten() throws {
        let context = try makeContext()
        let netflix = Expense(name: "Netflix", amount: Decimal(string: "9.99")!, currencyCode: "USD", category: .subscriptions, createdAt: created)
        context.insert(netflix)
        try context.save()

        let raised = ExpenseFormViewModel(expense: netflix)
        raised.amount = Decimal(string: "12.99")!
        XCTAssertTrue(try raised.save(in: context))
        let again = ExpenseFormViewModel(expense: netflix)
        again.amount = Decimal(string: "15.49")!
        XCTAssertTrue(try again.save(in: context))
        let unchanged = ExpenseFormViewModel(expense: netflix)
        unchanged.notes = "4K plan"
        XCTAssertTrue(try unchanged.save(in: context))

        let changes = PriceHistory.changes(for: netflix.id, in: context)
        XCTAssertEqual(changes.map(\.previousAmount), [Decimal(string: "9.99")!, Decimal(string: "12.99")!])
        XCTAssertEqual(changes.map(\.newAmount), [Decimal(string: "12.99")!, Decimal(string: "15.49")!])
        XCTAssertEqual(changes.map(\.currencyCode), ["USD", "USD"])
        XCTAssertEqual(PriceHistory.series(for: netflix, changes: changes), [Decimal(string: "9.99")!, Decimal(string: "12.99")!, Decimal(string: "15.49")!])

        PriceHistory.forgetLatestChange(of: netflix, in: context)
        try context.save()
        XCTAssertNil(netflix.previousAmount)
        XCTAssertEqual(PriceHistory.changes(for: netflix.id, in: context).map(\.newAmount), [Decimal(string: "12.99")!], "the earlier change stays")

        let fresh = Expense(name: "Gym", amount: 45, currencyCode: "USD", category: .health)
        context.insert(fresh)
        let typo = ExpenseFormViewModel(expense: fresh)
        typo.amount = 54
        XCTAssertTrue(try typo.save(in: context))
        XCTAssertTrue(PriceHistory.changes(for: fresh.id, in: context).isEmpty, "a typo fixed right after creation leaves no row")

        let yen = ExpenseFormViewModel(expense: netflix)
        yen.currencyCode = "JPY"
        yen.amount = 1500
        XCTAssertTrue(try yen.save(in: context))
        XCTAssertEqual(PriceHistory.changes(for: netflix.id, in: context).count, 1, "a change of currency is not a price change")
        XCTAssertTrue(PriceHistory.series(for: netflix, changes: PriceHistory.changes(for: netflix.id, in: context)).isEmpty, "dollar points are not on a yen line")
    }

    func testDeletingAnExpenseTakesItsHistoryAndUndoBringsItBack() throws {
        let context = try makeContext()
        let netflix = Expense(name: "Netflix", amount: 15, currencyCode: "USD", category: .subscriptions, createdAt: created)
        context.insert(netflix)
        PriceHistory.record(netflix, from: 12, to: 15, at: created.addingTimeInterval(86_400), in: context)
        let other = Expense(name: "Gym", amount: 45, currencyCode: "USD", category: .health, createdAt: created)
        context.insert(other)
        PriceHistory.record(other, from: 40, to: 45, at: created.addingTimeInterval(86_400), in: context)
        try context.save()

        let buffer = DeletedExpenseBuffer()
        XCTAssertNil(ExpenseDeletion.perform(netflix, in: context, buffer: buffer))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PriceChange>()), 1, "only the gym's row is left")

        let restored = try XCTUnwrap(buffer.undo(in: context).first)
        XCTAssertEqual(restored.name, "Netflix")
        XCTAssertEqual(PriceHistory.changes(for: restored.id, in: context).map(\.newAmount), [15])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PriceChange>()), 2)
    }

    /// Subscriptions already running a year ago, at what they cost then.
    func testAYearOnComparesTheSameSubscriptions() throws {
        let now = day(2027, 1, 10)
        let netflix = Expense(name: "Netflix", amount: Decimal(string: "15.49")!, currencyCode: "USD", category: .subscriptions, createdAt: day(2024, 5, 1))
        let spotify = Expense(name: "Spotify", amount: 11, currencyCode: "USD", category: .subscriptions, createdAt: day(2025, 3, 1))
        let newcomer = Expense(name: "Disney+", amount: 8, currencyCode: "USD", category: .subscriptions, createdAt: day(2026, 6, 1))
        let yearly = Expense(name: "Domain", amount: 24, currencyCode: "USD", category: .other, cadence: .yearly, createdAt: day(2024, 1, 1))
        let paused = Expense(name: "HBO", amount: 16, currencyCode: "USD", category: .subscriptions, isActive: false, createdAt: day(2024, 1, 1))
        let changes = [
            PriceChange(expenseID: netflix.id, previousAmount: Decimal(string: "9.99")!, newAmount: Decimal(string: "12.99")!, currencyCode: "USD", changedAt: day(2025, 2, 1)),
            PriceChange(expenseID: netflix.id, previousAmount: Decimal(string: "12.99")!, newAmount: Decimal(string: "15.49")!, currencyCode: "USD", changedAt: day(2026, 8, 1)),
            PriceChange(expenseID: yearly.id, previousAmount: 12, newAmount: 24, currencyCode: "USD", changedAt: day(2026, 11, 1)),
        ]
        XCTAssertEqual(PriceHistory.amount(of: netflix, asOf: day(2026, 1, 10), changes: changes), Decimal(string: "12.99")!)
        XCTAssertEqual(PriceHistory.amount(of: netflix, asOf: day(2024, 12, 1), changes: changes), Decimal(string: "9.99")!)
        XCTAssertEqual(PriceHistory.amount(of: spotify, asOf: day(2026, 1, 10), changes: changes), 11, "no change: what it costs now")
        XCTAssertNil(PriceHistory.amount(of: newcomer, asOf: day(2026, 1, 10), changes: changes), "not running a year ago")

        let comparison = try XCTUnwrap(PriceHistory.yearOverYear(expenses: [netflix, spotify, newcomer, yearly, paused], changes: changes, converter: converter, now: now))
        XCTAssertEqual(comparison.count, 3, "Netflix, Spotify and the domain; not the newcomer, not the paused one")
        XCTAssertEqual(comparison.changed, 2)
        XCTAssertEqual(comparison.then, Decimal(string: "12.99")! + 11 + 1)
        XCTAssertEqual(comparison.now, Decimal(string: "15.49")! + 11 + 2)
        XCTAssertEqual(comparison.fraction, 0.14, accuracy: 0.001)
        XCTAssertEqual(comparison.thenLabel, day(2026, 1, 10).formatted(.dateTime.month(.wide)))
        XCTAssertNil(PriceHistory.yearOverYear(expenses: [newcomer], changes: [], converter: converter, now: now), "nothing to compare")
        XCTAssertTrue(YearOverYearCard.isSeason(day(2027, 1, 3)))
        XCTAssertFalse(YearOverYearCard.isSeason(day(2027, 2, 3)))
    }

    /// A row from 1.7 carries its last change on itself; the first launch
    /// turns it into history, once.
    func testALegacyChangeBecomesARowOnce() throws {
        let context = try makeContext()
        let netflix = Expense(name: "Netflix", amount: 15, currencyCode: "USD", category: .subscriptions, createdAt: created)
        netflix.previousAmount = 12
        netflix.amountChangedAt = created.addingTimeInterval(86_400 * 30)
        context.insert(netflix)
        context.insert(Expense(name: "Gym", amount: 45, currencyCode: "USD", category: .health, createdAt: created))
        try context.save()

        XCTAssertEqual(PriceHistory.adoptLegacyChanges(in: context), 1)
        XCTAssertEqual(PriceHistory.adoptLegacyChanges(in: context), 0, "once")
        let changes = PriceHistory.changes(for: netflix.id, in: context)
        XCTAssertEqual(changes.map(\.previousAmount), [12])
        XCTAssertEqual(changes.first?.changedAt, created.addingTimeInterval(86_400 * 30))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PriceChange>()), 1)
    }
}
