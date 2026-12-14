import SwiftData
import XCTest
@testable import Monthlio

@MainActor
final class DataErasureTests: XCTestCase {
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

    /// Starting over used to mean restoring an empty backup with Replace.
    func testEraseRemovesEveryRowAndResetsIncomeAndBase() throws {
        let context = try makeContext()
        let settings = AppSettings.current(in: context)
        settings.monthlyIncome = 5200
        settings.baseCurrencyCode = "USD"
        context.insert(Expense(name: "Rent", amount: 1850, category: .housing))
        context.insert(Expense(name: "VPN", amount: 60, category: .subscriptions))
        context.insert(CategoryBudget(category: .food, cap: 550))
        context.insert(ExchangeRate(code: "EUR", rateToBase: Decimal(string: "1.08")!, baseCode: "USD"))
        context.insert(MonthSnapshot(year: 2026, month: 8, total: 3410))
        context.insert(CustomCategory(name: "Church"))
        context.insert(PriceChange(expenseID: UUID(), previousAmount: 50, newAmount: 60, currencyCode: "USD"))
        try context.save()
        let moment = Date(timeIntervalSince1970: 1_800_000_000)

        let summary = try DataErasure.erase(in: context, now: moment)

        XCTAssertEqual(summary, DataErasure.Summary(expenses: 2, budgets: 1, rates: 1, snapshots: 1, categories: 1, priceChanges: 1))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Expense>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<CategoryBudget>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ExchangeRate>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<MonthSnapshot>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<CustomCategory>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PriceChange>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AppSettings>()), 1, "the row stays so a synced device's older row can't win it back")
        XCTAssertEqual(settings.monthlyIncome, 0)
        XCTAssertEqual(settings.baseCurrencyCode, "")
        XCTAssertEqual(settings.updatedAt, moment, "stamped, so the reset is the most recent edit")
        XCTAssertTrue(BackupService.isEmpty(context))
    }

    func testAnEmptyStoreErasesToNothingWithoutMakingARow() throws {
        let context = try makeContext()
        XCTAssertEqual(try DataErasure.erase(in: context), DataErasure.Summary())
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AppSettings>()), 0)
    }

    func testTheConfirmationWordIsCheckedWithoutRegardToCaseOrSpaces() {
        XCTAssertEqual(DataErasure.confirmationWord, "ERASE")
        XCTAssertTrue(DataErasure.confirms("ERASE"))
        XCTAssertTrue(DataErasure.confirms(" erase\n"))
        XCTAssertFalse(DataErasure.confirms("ERAS"))
        XCTAssertFalse(DataErasure.confirms("ERASE ALL"))
        XCTAssertFalse(DataErasure.confirms(""))
    }
}
