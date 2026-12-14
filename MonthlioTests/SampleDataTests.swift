import SwiftData
import XCTest
@testable import Monthlio

/// The DEBUG seed is the first screen the UI tests see, so its figures are
/// asserted here: a changed sample row fails this test with the arithmetic
/// and `MonthlioUITests.testDashboardShowsTheSeededTotal` with the label it
/// looks for ("$3,459.29", "13 active expenses"). Update both together.
final class SampleDataTests: XCTestCase {
    #if DEBUG
    func testTheDebugSeedAddsUpToTheFiguresTheUITestsExpect() {
        let seed = SampleData.debugSeed()
        // The seed stores a EUR rate of 1.08 for any other base; the UI
        // tests run under en_US, so the base is USD.
        let converter = CurrencyConverter(baseCode: "USD", rates: ["EUR": Decimal(string: "1.08")!])

        XCTAssertEqual(seed.count, 14)
        XCTAssertEqual(seed.filter(\.isActive).count, 13, "the dashboard says 13 active expenses")
        XCTAssertEqual(ExpenseCalculator.monthlyTotal(seed, converter: converter).rounded(scale: 2), Decimal(string: "3459.29"), "the dashboard shows $3,459.29")
    }

    /// A Debug run on a phone signed in to iCloud with an empty local
    /// store is the CloudKit schema step; seeded, it would export the
    /// sample set to the Development environment and every development
    /// device on the account, where the dedupe can't take expenses out.
    func testTheSeedStaysOutOfSyncedStoresAndRealDevices() {
        let options = LaunchOptions()
        XCTAssertTrue(SampleData.shouldSeed(options, syncing: false, simulator: true))
        XCTAssertFalse(SampleData.shouldSeed(options, syncing: true, simulator: true), "an empty synced store is a new device's first import, not a demo")
        XCTAssertFalse(SampleData.shouldSeed(options, syncing: false, simulator: false), "a Debug run on a phone keeps its store as it is")
        XCTAssertFalse(SampleData.shouldSeed(LaunchOptions(arguments: [LaunchArgument.skipSeed]), syncing: false, simulator: true))
    }

    @MainActor
    func testTheSupportingDataNeverAddsASettingsRow() throws {
        let container = try TestContainer.make()
        let context = container.mainContext
        SampleData.seedSupportingData(in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AppSettings>()), 0, "a row created here would be the second one on a synced device")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<CategoryBudget>()), 3, "the rest of the supporting data is still seeded")

        let settings = AppSettings()
        context.insert(settings)
        SampleData.seedSupportingData(in: context)
        XCTAssertEqual(settings.monthlyIncome, 5200, "the row the store has is filled")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AppSettings>()), 1)
    }
    #endif
}
