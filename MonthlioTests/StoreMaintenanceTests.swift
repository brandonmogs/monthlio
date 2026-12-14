import SwiftData
import XCTest
@testable import Monthlio

@MainActor
final class StoreMaintenanceTests: XCTestCase {
    private var container: ModelContainer?

    private func makeContext() throws -> ModelContext {
        let container = try TestContainer.make()
        self.container = container
        return container.mainContext
    }

    override func tearDown() async throws {
        container = nil
        try await super.tearDown()
    }

    func testDuplicateExpensesCollapseToTheOriginal() throws {
        let context = try makeContext()
        let id = UUID()
        context.insert(Expense(id: id, name: "Rent", amount: 1850, category: .housing, createdAt: Date(timeIntervalSince1970: 2_000)))
        context.insert(Expense(id: id, name: "Rent", amount: 1850, category: .housing, createdAt: Date(timeIntervalSince1970: 1_000)))
        context.insert(Expense(name: "Gym", amount: 45, category: .health))
        try context.save()

        let report = StoreMaintenance.deduplicate(in: context)

        XCTAssertEqual(report.expensesRemoved, 1)
        let survivors = try context.fetch(FetchDescriptor<Expense>(sortBy: [SortDescriptor(\.name)]))
        XCTAssertEqual(survivors.map(\.name), ["Gym", "Rent"])
        XCTAssertEqual(survivors[1].createdAt, Date(timeIntervalSince1970: 1_000), "the oldest copy is the original")
    }

    /// Two devices that restored one backup hold the same category twice;
    /// two that each turned a legacy `previousAmount` into history hold
    /// the same change under two ids.
    func testCustomCategoriesAndPriceChangesCollapse() throws {
        let context = try makeContext()
        let id = UUID()
        context.insert(CustomCategory(id: id, name: "Church", createdAt: Date(timeIntervalSince1970: 1_000)))
        context.insert(CustomCategory(id: id, name: "Church", createdAt: Date(timeIntervalSince1970: 2_000)))
        context.insert(CustomCategory(name: "Alimony"))
        let expense = UUID()
        let changed = Date(timeIntervalSince1970: 1_700_000_000)
        let low = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let high = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        context.insert(PriceChange(id: high, expenseID: expense, previousAmount: 15, newAmount: 18, currencyCode: "USD", changedAt: changed))
        context.insert(PriceChange(id: low, expenseID: expense, previousAmount: 15, newAmount: 18, currencyCode: "USD", changedAt: changed))
        context.insert(PriceChange(expenseID: expense, previousAmount: 18, newAmount: 20, currencyCode: "USD", changedAt: changed.addingTimeInterval(86_400)))
        try context.save()

        let report = StoreMaintenance.deduplicate(in: context)

        XCTAssertEqual(report.categoriesRemoved, 1)
        XCTAssertEqual(report.priceChangesRemoved, 1)
        let categories = try context.fetch(FetchDescriptor<CustomCategory>())
        XCTAssertEqual(categories.map(\.name).sorted(), ["Alimony", "Church"])
        XCTAssertEqual(categories.first { $0.id == id }?.createdAt, Date(timeIntervalSince1970: 1_000), "the oldest copy is the original")
        let changes = try context.fetch(FetchDescriptor<PriceChange>(sortBy: [SortDescriptor(\.changedAt)]))
        XCTAssertEqual(changes.map(\.newAmount), [18, 20])
        XCTAssertEqual(changes.first?.id, low, "the smaller id stays, the same choice on every device")
    }

    func testBudgetsSnapshotsAndSettingsCollapseToTheRowInUse() throws {
        let context = try makeContext()
        context.insert(CategoryBudget(category: .food, cap: 500))
        context.insert(CategoryBudget(category: .food, cap: 600))
        context.insert(CategoryBudget(category: .transport, cap: 200))
        context.insert(MonthSnapshot(year: 2026, month: 9, total: 3000, updatedAt: Date(timeIntervalSince1970: 1_000)))
        context.insert(MonthSnapshot(year: 2026, month: 9, total: 3200, updatedAt: Date(timeIntervalSince1970: 2_000)))
        context.insert(AppSettings(monthlyIncome: 5200, createdAt: Date(timeIntervalSince1970: 1_000)))
        context.insert(AppSettings(monthlyIncome: 0, createdAt: Date(timeIntervalSince1970: 2_000)))
        try context.save()

        let report = StoreMaintenance.deduplicate(in: context)

        XCTAssertEqual(report, StoreMaintenance.Report(expensesRemoved: 0, budgetsRemoved: 1, snapshotsRemoved: 1, settingsRemoved: 1))
        let budgets = try context.fetch(FetchDescriptor<CategoryBudget>())
        XCTAssertEqual(budgets.byCategory, [.food: 600, .transport: 200])
        XCTAssertEqual(budgets.count, 2)
        let snapshots = try context.fetch(FetchDescriptor<MonthSnapshot>())
        XCTAssertEqual(snapshots.map(\.total), [3200])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AppSettings>()), 1)
        XCTAssertEqual(AppSettings.existing(in: context)?.monthlyIncome, 5200)
    }

    func testExactTiesAreNeverDeleted() throws {
        // Two devices restoring the same backup hold identical copies. A
        // local tie-break would delete the other device's copy on each
        // side, and the synced deletes would remove the row everywhere.
        let context = try makeContext()
        let id = UUID()
        let created = Date(timeIntervalSince1970: 1_000)
        context.insert(Expense(id: id, name: "Rent", amount: 1850, category: .housing, createdAt: created))
        context.insert(Expense(id: id, name: "Rent", amount: 1850, category: .housing, createdAt: created))
        context.insert(CategoryBudget(category: .food, cap: 500))
        context.insert(CategoryBudget(category: .food, cap: 500))
        context.insert(MonthSnapshot(year: 2026, month: 9, total: 3000, updatedAt: created))
        context.insert(MonthSnapshot(year: 2026, month: 9, total: 3000, updatedAt: created))
        context.insert(ExchangeRate(code: "EUR", rateToBase: Decimal(string: "1.08")!, baseCode: "USD", updatedAt: created))
        context.insert(ExchangeRate(code: "EUR", rateToBase: Decimal(string: "1.08")!, baseCode: "USD", updatedAt: created))
        try context.save()

        XCTAssertTrue(StoreMaintenance.deduplicate(in: context).isEmpty)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Expense>()), 2)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<CategoryBudget>()), 2)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<MonthSnapshot>()), 2)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ExchangeRate>()), 2)
    }

    func testDuplicateRatesCollapseToTheNewestEdit() throws {
        // CurrencyStore converts with the most recently edited row, so that
        // is the one that stays; a rate for another base is its own identity.
        let context = try makeContext()
        context.insert(ExchangeRate(code: "EUR", rateToBase: 1, baseCode: "USD", updatedAt: Date(timeIntervalSince1970: 1_000)))
        context.insert(ExchangeRate(code: "EUR", rateToBase: Decimal(string: "1.08")!, baseCode: "USD", updatedAt: Date(timeIntervalSince1970: 2_000)))
        context.insert(ExchangeRate(code: "EUR", rateToBase: Decimal(string: "0.85")!, baseCode: "GBP", updatedAt: Date(timeIntervalSince1970: 500)))
        try context.save()

        let report = StoreMaintenance.deduplicate(in: context)

        XCTAssertEqual(report.ratesRemoved, 1)
        XCTAssertFalse(report.isEmpty)
        let rates = try context.fetch(FetchDescriptor<ExchangeRate>())
        XCTAssertEqual(rates.count, 2)
        XCTAssertEqual(rates.first { $0.applies(to: "USD") }?.rateToBase, Decimal(string: "1.08"), "the edit the converter uses survives")
        XCTAssertEqual(rates.first { $0.applies(to: "GBP") }?.rateToBase, Decimal(string: "0.85"), "another base is left alone")
    }

    func testARestoredCopyNeverOustsTheLiveRow() throws {
        // A backup writes dates to the millisecond; Date.now has more. The
        // restored copy of a row therefore reads as older than the original
        // that is still live on another device, and "oldest wins" would
        // delete the live row everywhere once sync carried both.
        let context = try makeContext()
        let live = Date(timeIntervalSinceReferenceDate: 800_000_000.1239996)
        let data = try BackupDocument.makeEncoder().encode(["createdAt": live])
        let restored = try XCTUnwrap(try BackupDocument.makeDecoder().decode([String: Date].self, from: data)["createdAt"])
        XCTAssertLessThan(restored, live, "the round trip loses sub-millisecond precision")
        XCTAssertLessThan(live.timeIntervalSince(restored), StoreMaintenance.timestampTolerance)

        let id = UUID()
        context.insert(Expense(id: id, name: "Rent", amount: 1850, category: .housing, createdAt: live))
        context.insert(Expense(id: id, name: "Rent", amount: 1850, category: .housing, createdAt: restored))
        context.insert(MonthSnapshot(year: 2026, month: 9, total: 3000, updatedAt: live))
        context.insert(MonthSnapshot(year: 2026, month: 9, total: 3000, updatedAt: restored))
        try context.save()

        XCTAssertTrue(StoreMaintenance.deduplicate(in: context).isEmpty, "a serialization artifact must never pick the survivor")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Expense>()), 2)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<MonthSnapshot>()), 2)

        // A copy that is clearly newer is still a duplicate.
        context.insert(Expense(id: id, name: "Rent", amount: 1850, category: .housing, createdAt: live.addingTimeInterval(0.01)))
        try context.save()
        XCTAssertEqual(StoreMaintenance.deduplicate(in: context).expensesRemoved, 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Expense>()), 2)
    }

    func testTwoDevicesMonthsKeepTheFullerTotal() throws {
        // An iPad with three expenses opened on the 30th must not overwrite
        // the iPhone's complete month just by being the later writer.
        let context = try makeContext()
        context.insert(MonthSnapshot(year: 2026, month: 9, total: 3400, updatedAt: Date(timeIntervalSince1970: 1_000)))
        context.insert(MonthSnapshot(year: 2026, month: 9, total: 400, updatedAt: Date(timeIntervalSince1970: 2_000)))
        try context.save()

        XCTAssertEqual(StoreMaintenance.deduplicate(in: context).snapshotsRemoved, 1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<MonthSnapshot>()).map(\.total), [3400])
        XCTAssertEqual(SnapshotService.deduplicated([MonthSnapshot(year: 2026, month: 9, total: 400, updatedAt: Date(timeIntervalSince1970: 2_000)), MonthSnapshot(year: 2026, month: 9, total: 3400, updatedAt: Date(timeIntervalSince1970: 1_000))]).map(\.total), [3400], "reads agree with what maintenance keeps")
    }

    @MainActor
    func testATotalAndItsCopyReadBackFromTheStoreAreATie() throws {
        // 606.67 as written and 606.666666666667 as SQLite gives it back
        // are one figure; neither may be "larger" and delete the other.
        let container = try TestContainer.make()
        let context = container.mainContext
        let written = Date(timeIntervalSince1970: 1_000)
        context.insert(MonthSnapshot(year: 2026, month: 9, total: Decimal(string: "606.67")!, updatedAt: written, currencyCode: "USD"))
        context.insert(MonthSnapshot(year: 2026, month: 9, total: Decimal(string: "606.666666666667")!, updatedAt: written, currencyCode: "USD"))
        try context.save()

        XCTAssertEqual(StoreMaintenance.deduplicate(in: context).snapshotsRemoved, 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<MonthSnapshot>()), 2)
    }

    func testACleanStoreIsLeftAlone() throws {
        let context = try makeContext()
        context.insert(Expense(name: "Gym", amount: 45, category: .health))
        try context.save()
        XCTAssertTrue(StoreMaintenance.deduplicate(in: context).isEmpty)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Expense>()), 1)
    }
}
