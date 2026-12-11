import SwiftData
import XCTest
@testable import Monthlio

@MainActor
final class AppSettingsTests: XCTestCase {
    /// Kept alive for the test; a context outlives its container only by crashing.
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

    func testExistingDoesNotInsert() throws {
        let context = try makeContext()
        XCTAssertNil(AppSettings.existing(in: context))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AppSettings>()), 0)
    }

    func testCurrentInsertsOnceAndReturnsOldest() throws {
        let context = try makeContext()
        let first = AppSettings.current(in: context)
        first.monthlyIncome = 100
        let again = AppSettings.current(in: context)
        XCTAssertEqual(again.monthlyIncome, 100)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AppSettings>()), 1)
    }

    func testDeduplicateMergesNewerValuesIntoOldest() throws {
        let context = try makeContext()
        let older = AppSettings(monthlyIncome: 0, notificationsEnabled: false, baseCurrencyCode: "", requireAuthentication: false, createdAt: Date(timeIntervalSince1970: 1_000))
        let newer = AppSettings(monthlyIncome: 5200, notificationsEnabled: true, baseCurrencyCode: "EUR", requireAuthentication: true, createdAt: Date(timeIntervalSince1970: 2_000))
        context.insert(newer)
        context.insert(older)

        let survivor = AppSettings.deduplicate(in: context)

        XCTAssertEqual(survivor?.createdAt, older.createdAt)
        XCTAssertEqual(survivor?.monthlyIncome, 5200)
        XCTAssertEqual(survivor?.baseCurrencyCode, "EUR")
        XCTAssertEqual(survivor?.notificationsEnabled, true)
        XCTAssertEqual(survivor?.requireAuthentication, true)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AppSettings>()), 1)
    }

    /// Device A has income 3,000. On new device B, with sync on, the user
    /// typed 5,200 before the first import landed and a second row was born.
    /// The import brought A's older row, the dedupe kept the oldest row's
    /// values, both devices showed 3,000, and nothing said why. Edits are
    /// stamped now and the most recent one wins.
    func testDeduplicateKeepsTheMostRecentEditOnceRowsAreStamped() throws {
        let context = try makeContext()
        let deviceA = AppSettings(monthlyIncome: 3000, baseCurrencyCode: "USD", createdAt: Date(timeIntervalSince1970: 1_000), updatedAt: Date(timeIntervalSince1970: 5_000))
        let deviceB = AppSettings(monthlyIncome: 5200, createdAt: Date(timeIntervalSince1970: 2_000), updatedAt: Date(timeIntervalSince1970: 6_000))
        context.insert(deviceA)
        context.insert(deviceB)

        let survivor = try XCTUnwrap(AppSettings.deduplicate(in: context))

        XCTAssertEqual(survivor.createdAt, Date(timeIntervalSince1970: 1_000), "the oldest row still survives, so every device keeps the same one")
        XCTAssertEqual(survivor.monthlyIncome, 5200, "the income typed last")
        XCTAssertEqual(survivor.baseCurrencyCode, "USD", "B never picked a base, so A's stands")
        XCTAssertEqual(survivor.updatedAt, Date(timeIntervalSince1970: 6_000))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AppSettings>()), 1)
    }

    func testAStampedRowBeatsOneNoBuildHasEdited() throws {
        let context = try makeContext()
        context.insert(AppSettings(monthlyIncome: 3000, baseCurrencyCode: "USD", createdAt: Date(timeIntervalSince1970: 1_000)))
        context.insert(AppSettings(monthlyIncome: 4100, baseCurrencyCode: "EUR", createdAt: Date(timeIntervalSince1970: 2_000), updatedAt: Date(timeIntervalSince1970: 3_000)))

        let survivor = try XCTUnwrap(AppSettings.deduplicate(in: context))

        XCTAssertEqual(survivor.monthlyIncome, 4100)
        XCTAssertEqual(survivor.baseCurrencyCode, "EUR")
        XCTAssertEqual(survivor.updatedAt, Date(timeIntervalSince1970: 3_000))
    }

    func testIncomeAndBaseEditsStampTheRow() throws {
        let context = try makeContext()
        XCTAssertEqual(try RowCommit.income(5200, in: context), .written)
        let stamped = try XCTUnwrap(AppSettings.existing(in: context)?.updatedAt)
        XCTAssertLessThan(abs(stamped.timeIntervalSinceNow), 5)

        let converter = CurrencyConverter(baseCode: "USD", rates: ["EUR": Decimal(string: "1.08")!])
        _ = BaseCurrencyChange.apply(newBase: "EUR", converter: converter, rates: [], expenses: [], in: context)

        XCTAssertEqual(AppSettings.existing(in: context)?.baseCurrencyCode, "EUR")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(AppSettings.existing(in: context)?.updatedAt), stamped)
    }

    /// Rows no stamping build has edited keep the old rule between them.
    func testDeduplicateKeepsOldestNonDefaultValues() throws {
        let context = try makeContext()
        let older = AppSettings(monthlyIncome: 3000, baseCurrencyCode: "USD", createdAt: Date(timeIntervalSince1970: 1_000))
        let newer = AppSettings(monthlyIncome: 9999, baseCurrencyCode: "JPY", createdAt: Date(timeIntervalSince1970: 2_000))
        context.insert(older)
        context.insert(newer)

        let survivor = AppSettings.deduplicate(in: context)

        XCTAssertEqual(survivor?.monthlyIncome, 3000)
        XCTAssertEqual(survivor?.baseCurrencyCode, "USD")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AppSettings>()), 1)
    }

    func testDeduplicateKeepsExactTies() throws {
        let context = try makeContext()
        let created = Date(timeIntervalSince1970: 1_000)
        context.insert(AppSettings(monthlyIncome: 3000, createdAt: created))
        context.insert(AppSettings(monthlyIncome: 4000, createdAt: created))
        XCTAssertNotNil(AppSettings.deduplicate(in: context))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AppSettings>()), 2, "a tie is never broken locally")
        XCTAssertEqual(StoreMaintenance.deduplicate(in: context).settingsRemoved, 0)
    }

    func testDeduplicateWithSingleRowIsNoOp() throws {
        let context = try makeContext()
        context.insert(AppSettings(monthlyIncome: 42))
        XCTAssertEqual(AppSettings.deduplicate(in: context)?.monthlyIncome, 42)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AppSettings>()), 1)
    }
}
