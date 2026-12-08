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
    #endif
}
