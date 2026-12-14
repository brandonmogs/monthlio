import XCTest
@testable import Monthlio

final class TotalPeriodTests: XCTestCase {
    func testATapCyclesMonthYearDay() {
        XCTAssertEqual(TotalPeriod.month.next, .year)
        XCTAssertEqual(TotalPeriod.year.next, .day)
        XCTAssertEqual(TotalPeriod.day.next, .month)
        for period in TotalPeriod.allCases {
            XCTAssertEqual(TotalPeriod(rawValue: period.rawValue), period, "the stored value reads back")
        }
    }

    func testTheFiguresComeFromTheMonthlyTotal() {
        let monthly = Decimal(string: "3459.50")!
        XCTAssertEqual(TotalPeriod.month.amount(fromMonthly: monthly), monthly)
        XCTAssertEqual(TotalPeriod.year.amount(fromMonthly: monthly), 41514)
        XCTAssertEqual(TotalPeriod.day.amount(fromMonthly: monthly).rounded(scale: 2), Decimal(string: "113.66")!, "a year's worth over 365.25 days")
        XCTAssertEqual(TotalPeriod.year.amount(fromMonthly: Decimal(string: "12.99")! / 12), Decimal(string: "12.99")!, "a yearly charge reads back whole")
        XCTAssertEqual(TotalPeriod.day.amount(fromMonthly: 0), 0)
    }
}
