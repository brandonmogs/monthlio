import XCTest
@testable import Monthlio

/// Plain struct so the math is tested without a SwiftData container.
private struct TestExpense: ExpenseCosting {
    var amount: Decimal
    var cadence: Cadence
    var category: ExpenseCategory
    var isActive: Bool = true
    var currencyCode: String = "USD"
    var createdAt: Date = .now
    var chargeDate: Date?
    var trialEndsAt: Date?
}

private let usd = CurrencyConverter(baseCode: "USD")
private let calendar = Calendar(identifier: .gregorian)
private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
    calendar.date(from: DateComponents(year: y, month: m, day: d))!
}

final class ExpenseCalculatorTests: XCTestCase {
    func testEmptyListTotalsZero() {
        XCTAssertEqual(ExpenseCalculator.monthlyTotal([TestExpense](), converter: usd), 0)
        XCTAssertTrue(ExpenseCalculator.categoryBreakdown([TestExpense](), converter: usd).isEmpty)
    }

    func testForeignCurrencyIsConvertedToBase() {
        let converter = CurrencyConverter(baseCode: "USD", rates: ["EUR": 2])
        let expenses = [
            TestExpense(amount: 100, cadence: .monthly, category: .housing),
            TestExpense(amount: 50, cadence: .monthly, category: .food, currencyCode: "EUR"),
        ]
        XCTAssertEqual(ExpenseCalculator.monthlyTotal(expenses, converter: converter), 200)
        let breakdown = ExpenseCalculator.categoryBreakdown(expenses, converter: converter)
        XCTAssertEqual(breakdown.map(\.amount), [100, 100])
    }

    func testMissingRateCodesCoverOnlyThisMonthsExpenses() {
        let converter = CurrencyConverter(baseCode: "USD", rates: ["EUR": 1.1])
        let expenses = [
            TestExpense(amount: 10, cadence: .monthly, category: .food, currencyCode: "EUR"),
            TestExpense(amount: 10, cadence: .monthly, category: .food, currencyCode: "JPY"),
            TestExpense(amount: 10, cadence: .monthly, category: .food, isActive: false, currencyCode: "GBP"),
            TestExpense(amount: 10, cadence: .oneTime, category: .food, currencyCode: "CHF", chargeDate: day(2026, 1, 5)),
            TestExpense(amount: 10, cadence: .monthly, category: .food, currencyCode: "USD"),
        ]
        let missing = ExpenseCalculator.missingRateCodes(expenses, converter: converter, now: day(2026, 9, 15), calendar: calendar)
        XCTAssertEqual(missing, ["JPY"], "paused and other-month expenses don't need a rate yet")
    }

    func testOneTimeCountsOnlyInItsMonth() {
        let expenses = [
            TestExpense(amount: 100, cadence: .monthly, category: .housing),
            TestExpense(amount: 180, cadence: .oneTime, category: .entertainment, chargeDate: day(2026, 9, 14)),
        ]
        XCTAssertEqual(ExpenseCalculator.monthlyTotal(expenses, converter: usd, now: day(2026, 9, 1), calendar: calendar), 280)
        XCTAssertEqual(ExpenseCalculator.monthlyTotal(expenses, converter: usd, now: day(2026, 9, 30), calendar: calendar), 280)
        XCTAssertEqual(ExpenseCalculator.monthlyTotal(expenses, converter: usd, now: day(2026, 10, 1), calendar: calendar), 100)
        XCTAssertEqual(ExpenseCalculator.monthlyTotal(expenses, converter: usd, now: day(2026, 8, 31), calendar: calendar), 100)

        let october = ExpenseCalculator.categoryBreakdown(expenses, converter: usd, now: day(2026, 10, 5), calendar: calendar)
        XCTAssertEqual(october.map(\.category), [.builtIn(.housing)])
    }

    /// A subscription on a free trial costs nothing until the trial's
    /// last day, when the first charge lands; a month must not count it
    /// before then, and the row says when it starts.
    func testAFreeTrialCountsFromTheMonthItEnds() {
        let ends = ChargeDay.stored(day(2027, 1, 10), calendar: calendar)
        let netflix = TestExpense(amount: 15, cadence: .monthly, category: .subscriptions, chargeDate: ends, trialEndsAt: ends)
        XCTAssertFalse(netflix.counts(inMonthOf: day(2026, 12, 14), calendar: calendar), "December is free")
        XCTAssertTrue(netflix.counts(inMonthOf: day(2027, 1, 2), calendar: calendar), "the first charge is in January")
        XCTAssertTrue(netflix.counts(inMonthOf: day(2027, 2, 2), calendar: calendar))
        XCTAssertEqual(netflix.laterStart(than: day(2026, 12, 14), calendar: calendar), day(2027, 1, 10).addingTimeInterval(12 * 3600))
        XCTAssertNil(netflix.laterStart(than: day(2027, 1, 2), calendar: calendar))
        XCTAssertTrue(netflix.isOnTrial(asOf: day(2027, 1, 9), calendar: calendar))
        XCTAssertFalse(netflix.isOnTrial(asOf: day(2027, 1, 10), calendar: calendar), "the last day is the first charge")
        XCTAssertEqual(ExpenseCalculator.monthlyTotal([netflix], converter: usd, now: day(2026, 12, 20), calendar: calendar), 0)
        XCTAssertEqual(ExpenseCalculator.monthlyTotal([netflix], converter: usd, now: day(2027, 1, 20), calendar: calendar), 15)

        let oneTime = TestExpense(amount: 15, cadence: .oneTime, category: .other, chargeDate: ends, trialEndsAt: ends)
        XCTAssertFalse(oneTime.isOnTrial(asOf: day(2026, 12, 14), calendar: calendar), "a one-time charge has no trial")
    }

    func testOneTimeWithoutChargeDateUsesCreatedAt() {
        let expense = TestExpense(amount: 50, cadence: .oneTime, category: .other, createdAt: day(2026, 3, 2))
        XCTAssertTrue(expense.counts(inMonthOf: day(2026, 3, 31), calendar: calendar))
        XCTAssertFalse(expense.counts(inMonthOf: day(2026, 4, 1), calendar: calendar))
        XCTAssertEqual(expense.oneTimeDate, day(2026, 3, 2))
    }

    func testRecurringHasNoOneTimeDate() {
        let expense = TestExpense(amount: 50, cadence: .monthly, category: .other, chargeDate: day(2026, 3, 2))
        XCTAssertNil(expense.oneTimeDate)
        XCTAssertTrue(expense.counts(inMonthOf: day(2030, 1, 1), calendar: calendar))
    }

    /// A monthly gym at 40 with a first payment next March (the "next
    /// payment" import case) added 40 to every month before it, and the
    /// frozen months kept money that was never charged. A charge date
    /// within one billing period is the next charge of an expense already
    /// running (Netflix imported in December with "next payment 12
    /// January"; a yearly policy renewing in February) and stays in.
    func testAFirstPaymentMoreThanAPeriodAwayCountsFromAPeriodBeforeIt() {
        let gym = TestExpense(amount: 40, cadence: .monthly, category: .health, chargeDate: day(2027, 3, 15))
        let rent = TestExpense(amount: 1500, cadence: .monthly, category: .housing)
        let netflix = TestExpense(amount: 15, cadence: .monthly, category: .subscriptions, chargeDate: day(2027, 1, 12))
        let insurance = TestExpense(amount: 1200, cadence: .yearly, category: .insurance, chargeDate: day(2027, 2, 1))
        let newPolicy = TestExpense(amount: 2400, cadence: .yearly, category: .insurance, chargeDate: day(2028, 2, 1))
        let expenses = [gym, rent, netflix, insurance, newPolicy]
        let december = day(2026, 12, 10)

        XCTAssertEqual(ExpenseCalculator.counted(expenses, now: december, calendar: calendar).map(\.amount), [1500, 15, 1200], "the gym and the new policy have not started; Netflix and the running policy renew")
        XCTAssertEqual(ExpenseCalculator.monthlyTotal(expenses, converter: usd, now: december, calendar: calendar), 1615)
        XCTAssertEqual(ExpenseCalculator.categoryBreakdown(expenses, converter: usd, now: december, calendar: calendar).map(\.category), [.builtIn(.housing), .builtIn(.insurance), .builtIn(.subscriptions)])
        XCTAssertEqual(ExpenseCalculator.monthlyTotal(expenses, converter: usd, now: day(2027, 1, 20), calendar: calendar), 1615, "January is still more than a month before the gym's first payment")
        XCTAssertEqual(ExpenseCalculator.monthlyTotal(expenses, converter: usd, now: day(2027, 2, 20), calendar: calendar), 1855, "a period before their first payments the gym and the new policy join")
        XCTAssertEqual(ExpenseCalculator.monthlyTotal(expenses, converter: usd, now: day(2028, 6, 1), calendar: calendar), 1855, "a start in the past changes nothing")

        XCTAssertEqual(gym.laterStart(than: december, calendar: calendar), day(2027, 3, 15))
        XCTAssertNil(gym.laterStart(than: day(2027, 2, 20), calendar: calendar))
        XCTAssertNil(netflix.laterStart(than: december, calendar: calendar), "within a period it is a renewal")
        XCTAssertEqual(newPolicy.laterStart(than: december, calendar: calendar), day(2028, 2, 1))
        XCTAssertNil(rent.laterStart(than: december, calendar: calendar))
        XCTAssertNil(TestExpense(amount: 1, cadence: .oneTime, category: .other, chargeDate: day(2027, 3, 15)).laterStart(than: day(2026, 12, 10), calendar: calendar), "a one-time charge has no schedule to start")
        XCTAssertEqual(ExpenseCalculator.missingRateCodes([TestExpense(amount: 1, cadence: .monthly, category: .other, currencyCode: "CHF", chargeDate: day(2027, 3, 15))], converter: usd, now: day(2026, 12, 10), calendar: calendar), [], "no rate is needed before it counts")
    }

    func testTotalNormalizesMixedCadences() {
        let expenses = [
            TestExpense(amount: 1500, cadence: .monthly, category: .housing),   // 1500
            TestExpense(amount: 120, cadence: .weekly, category: .food),        // 520
            TestExpense(amount: 1200, cadence: .yearly, category: .insurance),  // 100
            TestExpense(amount: 300, cadence: .quarterly, category: .debt),     // 100
            TestExpense(amount: 50, cadence: .biweekly, category: .transport),  // 108.33…
        ]
        let total = ExpenseCalculator.monthlyTotal(expenses, converter: usd)
        XCTAssertEqual(total.rounded(scale: 2), Decimal(string: "2328.33")!)
    }

    func testInactiveExpensesAreExcluded() {
        let expenses = [
            TestExpense(amount: 100, cadence: .monthly, category: .subscriptions),
            TestExpense(amount: 999, cadence: .monthly, category: .subscriptions, isActive: false),
        ]
        XCTAssertEqual(ExpenseCalculator.monthlyTotal(expenses, converter: usd), 100)

        let breakdown = ExpenseCalculator.categoryBreakdown(expenses, converter: usd)
        XCTAssertEqual(breakdown.count, 1)
        XCTAssertEqual(breakdown.first?.amount, 100)
        XCTAssertEqual(breakdown.first?.count, 1)
    }

    func testBreakdownGroupsAndSortsByAmountDescending() {
        let expenses = [
            TestExpense(amount: 10, cadence: .monthly, category: .subscriptions),
            TestExpense(amount: 15, cadence: .monthly, category: .subscriptions),
            TestExpense(amount: 1000, cadence: .monthly, category: .housing),
            TestExpense(amount: 600, cadence: .yearly, category: .insurance), // 50
        ]
        let breakdown = ExpenseCalculator.categoryBreakdown(expenses, converter: usd)

        XCTAssertEqual(breakdown.map(\.category), [.builtIn(.housing), .builtIn(.insurance), .builtIn(.subscriptions)])
        XCTAssertEqual(breakdown.map(\.amount), [1000, 50, 25])
        XCTAssertEqual(breakdown.map(\.count), [1, 1, 2])
    }

    func testBreakdownPercentagesSumToOne() {
        let expenses = [
            TestExpense(amount: 700, cadence: .monthly, category: .housing),
            TestExpense(amount: 200, cadence: .monthly, category: .food),
            TestExpense(amount: 100, cadence: .monthly, category: .other),
        ]
        let breakdown = ExpenseCalculator.categoryBreakdown(expenses, converter: usd)

        XCTAssertEqual(breakdown[0].percentage, 0.7, accuracy: 0.0001)
        XCTAssertEqual(breakdown[1].percentage, 0.2, accuracy: 0.0001)
        XCTAssertEqual(breakdown[2].percentage, 0.1, accuracy: 0.0001)
        XCTAssertEqual(breakdown.reduce(0) { $0 + $1.percentage }, 1, accuracy: 0.0001)
    }

    func testCategoriesWithZeroSpendAreOmitted() {
        let expenses = [
            TestExpense(amount: 0, cadence: .monthly, category: .shopping),
            TestExpense(amount: 40, cadence: .monthly, category: .health),
        ]
        let breakdown = ExpenseCalculator.categoryBreakdown(expenses, converter: usd)
        XCTAssertEqual(breakdown.map(\.category), [.builtIn(.health)])
    }
}
