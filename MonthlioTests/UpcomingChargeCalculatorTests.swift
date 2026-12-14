import XCTest
@testable import Monthlio

final class UpcomingChargeCalculatorTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    func testAMonthlyChargeWithAFutureStartDateWaitsForIt() {
        let start = date(2027, 3, 15)
        XCTAssertTrue(UpcomingChargeCalculator.occurrences(cadence: .monthly, dueDay: 15, anchor: start, from: date(2026, 11, 1), calendar: calendar).isEmpty, "nothing before the first payment")
        XCTAssertEqual(UpcomingChargeCalculator.nextCharge(cadence: .monthly, dueDay: 15, anchor: start, after: date(2026, 11, 1), calendar: calendar), start)
        XCTAssertEqual(UpcomingChargeCalculator.occurrences(cadence: .monthly, dueDay: 15, anchor: start, from: date(2027, 4, 1), calendar: calendar), [date(2027, 4, 15)], "after the start it is an ordinary monthly charge")
        XCTAssertEqual(UpcomingChargeCalculator.occurrences(cadence: .monthly, dueDay: 15, anchor: date(2026, 1, 15), from: date(2026, 11, 1), calendar: calendar), [date(2026, 11, 15)], "a start date in the past changes nothing")
    }

    /// "Due day 5, charge date 20 December": nextCharge said the 20th while
    /// the timeline stepped on the 5th and never listed the first payment,
    /// so it got no reminder either.
    /// The first paid charge of a trial is listed as the trial's end, the
    /// day to cancel by, and the charges after it as ordinary ones.
    func testATrialsFirstChargeIsMarked() {
        let ends = ChargeDay.stored(date(2026, 12, 20), calendar: calendar)
        let netflix = Expense(name: "Netflix", amount: 15, currencyCode: "USD", category: .subscriptions, cadence: .monthly, dueDay: 20, chargeDate: ends, trialEndsAt: ends)
        let charges = UpcomingChargeCalculator.charges(for: [netflix], from: date(2026, 12, 1), days: 60, calendar: calendar)
        XCTAssertEqual(charges.map(\.date), [date(2026, 12, 20), date(2027, 1, 20)])
        XCTAssertEqual(charges.map(\.isTrialEnd), [true, false])
        XCTAssertTrue(UpcomingChargeCalculator.charges(for: [netflix], from: date(2026, 12, 1), calendar: calendar).allSatisfy { $0.expense.isOnTrial(asOf: date(2026, 12, 1), calendar: calendar) })
    }

    func testAMonthlyFirstPaymentOnAnotherDayIsListedAndNothingBefore() {
        let first = date(2026, 12, 20)
        XCTAssertEqual(UpcomingChargeCalculator.occurrences(cadence: .monthly, dueDay: 5, anchor: first, from: date(2026, 12, 1), calendar: calendar), [first], "not the 5th before the first payment")
        XCTAssertEqual(UpcomingChargeCalculator.occurrences(cadence: .monthly, dueDay: 5, anchor: first, from: date(2026, 12, 1), days: 60, calendar: calendar), [first, date(2027, 1, 5)])
        XCTAssertEqual(UpcomingChargeCalculator.nextCharge(cadence: .monthly, dueDay: 5, anchor: first, after: date(2026, 12, 1), calendar: calendar), first)
        XCTAssertEqual(UpcomingChargeCalculator.occurrences(cadence: .monthly, dueDay: 5, anchor: first, from: date(2027, 2, 1), calendar: calendar), [date(2027, 2, 5)], "once it has passed, the due day rules")
        // A first payment months out: its month lists nothing before it.
        let march = date(2027, 3, 20)
        XCTAssertEqual(UpcomingChargeCalculator.occurrences(cadence: .monthly, dueDay: 15, anchor: march, from: date(2027, 3, 1), calendar: calendar), [march])
        XCTAssertEqual(UpcomingChargeCalculator.occurrences(cadence: .monthly, dueDay: 15, anchor: march, from: date(2027, 4, 1), calendar: calendar), [date(2027, 4, 15)])
    }

    func testMonthlyChargeLaterThisMonthAppearsOnce() {
        let dates = UpcomingChargeCalculator.occurrences(cadence: .monthly, dueDay: 20, anchor: nil, from: date(2026, 9, 7), calendar: calendar)
        XCTAssertEqual(dates, [date(2026, 9, 20)])
    }

    func testMonthlyChargeAlreadyPassedRollsToNextMonth() {
        let dates = UpcomingChargeCalculator.occurrences(cadence: .monthly, dueDay: 3, anchor: nil, from: date(2026, 9, 7), calendar: calendar)
        XCTAssertEqual(dates, [date(2026, 10, 3)])
    }

    func testTodayCountsAsUpcoming() {
        let dates = UpcomingChargeCalculator.occurrences(cadence: .monthly, dueDay: 7, anchor: nil, from: date(2026, 9, 7), calendar: calendar)
        XCTAssertEqual(dates, [date(2026, 9, 7)])
    }

    func testDayThirtyOneClampsToShortMonth() {
        // Window from Sep 15 covers Sep 30 (clamped from 31) and not Oct 31.
        let dates = UpcomingChargeCalculator.occurrences(cadence: .monthly, dueDay: 31, anchor: nil, from: date(2026, 9, 15), calendar: calendar)
        XCTAssertEqual(dates, [date(2026, 9, 30)])
    }

    func testWindowEndIsExclusive() {
        // 30 days from Sep 1 is Oct 1; a charge on Oct 1 is outside the window.
        let dates = UpcomingChargeCalculator.occurrences(cadence: .monthly, dueDay: 1, anchor: nil, from: date(2026, 9, 1), calendar: calendar)
        XCTAssertEqual(dates, [date(2026, 9, 1)])
    }

    func testOneTimeAppearsOnceOnItsChargeDate() {
        let inWindow = UpcomingChargeCalculator.oneTimeOccurrence(chargeDate: date(2026, 9, 10), from: date(2026, 9, 1), days: 90, calendar: calendar)
        XCTAssertEqual(inWindow, [date(2026, 9, 10)])
        let past = UpcomingChargeCalculator.oneTimeOccurrence(chargeDate: date(2026, 8, 10), from: date(2026, 9, 1), calendar: calendar)
        XCTAssertTrue(past.isEmpty)
        let farFuture = UpcomingChargeCalculator.oneTimeOccurrence(chargeDate: date(2026, 12, 10), from: date(2026, 9, 1), calendar: calendar)
        XCTAssertTrue(farFuture.isEmpty)
    }

    func testOneTimeDoesNotRecurMonthly() {
        let ticket = Expense(name: "Concert", amount: 180, category: .entertainment, cadence: .oneTime, chargeDate: date(2026, 9, 10))
        let september = UpcomingChargeCalculator.charges(for: [ticket], from: date(2026, 9, 1), calendar: calendar)
        XCTAssertEqual(september.map(\.date), [date(2026, 9, 10)])
        let october = UpcomingChargeCalculator.charges(for: [ticket], from: date(2026, 10, 1), calendar: calendar)
        XCTAssertTrue(october.isEmpty)
    }

    func testCadencesWithoutAChargeDateProduceNothing() {
        for cadence in [Cadence.weekly, .biweekly, .quarterly, .yearly, .oneTime] {
            let dates = UpcomingChargeCalculator.occurrences(cadence: cadence, dueDay: 10, anchor: nil, from: date(2026, 9, 1), calendar: calendar)
            XCTAssertTrue(dates.isEmpty, "\(cadence) needs a charge date to step from")
        }
    }

    func testWeeklyStepsFromItsChargeDate() {
        let dates = UpcomingChargeCalculator.occurrences(cadence: .weekly, dueDay: nil, anchor: date(2026, 9, 3), from: date(2026, 9, 7), calendar: calendar)
        XCTAssertEqual(dates, [date(2026, 9, 10), date(2026, 9, 17), date(2026, 9, 24), date(2026, 10, 1)])
    }

    func testBiweeklyChargeDateInTheFutureStartsThere() {
        let dates = UpcomingChargeCalculator.occurrences(cadence: .biweekly, dueDay: nil, anchor: date(2026, 9, 20), from: date(2026, 9, 7), calendar: calendar)
        XCTAssertEqual(dates, [date(2026, 9, 20), date(2026, 10, 4)])
    }

    func testWeeklyStepsAcrossADaylightSavingChange() {
        var pacific = Calendar(identifier: .gregorian)
        pacific.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        func day(_ m: Int, _ d: Int) -> Date { pacific.date(from: DateComponents(year: 2026, month: m, day: d))! }
        // Clocks go back on Nov 1, 2026; every step must stay on a Sunday at midnight.
        let dates = UpcomingChargeCalculator.occurrences(cadence: .weekly, dueDay: nil, anchor: day(10, 25), from: day(10, 26), calendar: pacific)
        XCTAssertEqual(dates, [day(11, 1), day(11, 8), day(11, 15), day(11, 22)])
    }

    func testQuarterlyClampsToShortMonths() {
        let april = UpcomingChargeCalculator.occurrences(cadence: .quarterly, dueDay: nil, anchor: date(2026, 1, 31), from: date(2026, 4, 1), calendar: calendar)
        XCTAssertEqual(april, [date(2026, 4, 30)])
        let october = UpcomingChargeCalculator.occurrences(cadence: .quarterly, dueDay: nil, anchor: date(2026, 1, 31), from: date(2026, 10, 15), calendar: calendar)
        XCTAssertEqual(october, [date(2026, 10, 31)])
    }

    func testYearlyFromALeapDayLandsOnTheTwentyEighth() {
        let dates = UpcomingChargeCalculator.occurrences(cadence: .yearly, dueDay: nil, anchor: date(2024, 2, 29), from: date(2026, 2, 1), calendar: calendar)
        XCTAssertEqual(dates, [date(2026, 2, 28)])
    }

    func testMonthlyWithoutADueDayUsesTheChargeDatesDay() {
        let dates = UpcomingChargeCalculator.occurrences(cadence: .monthly, dueDay: nil, anchor: date(2026, 8, 12), from: date(2026, 9, 7), calendar: calendar)
        XCTAssertEqual(dates, [date(2026, 9, 12)])
    }

    func testADayWithoutMidnightDoesNotLeakAnExtraCharge() throws {
        // Chile springs forward at midnight on 2026-09-06; that day starts at 01:00.
        var santiago = Calendar(identifier: .gregorian)
        santiago.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Santiago"))
        let opened = try XCTUnwrap(santiago.date(from: DateComponents(year: 2026, month: 9, day: 6, hour: 9, minute: 15)))
        try XCTSkipUnless(santiago.component(.hour, from: santiago.startOfDay(for: opened)) == 1, "needs the Chilean DST rule")

        let monthly = UpcomingChargeCalculator.occurrences(cadence: .monthly, dueDay: 6, anchor: nil, from: opened, calendar: santiago)
        XCTAssertEqual(monthly.map { santiago.component(.day, from: $0) }, [6], "October 6 is the 31st day and stays out")
        XCTAssertEqual(monthly.map { santiago.component(.month, from: $0) }, [9])

        // A weekly anchor picked that day lands at the start of every later day.
        let november = try XCTUnwrap(santiago.date(from: DateComponents(year: 2026, month: 11, day: 1)))
        let weekly = UpcomingChargeCalculator.occurrences(cadence: .weekly, dueDay: nil, anchor: opened, from: november, calendar: santiago)
        XCTAssertEqual(weekly.first, november)
        XCTAssertTrue(weekly.allSatisfy { santiago.startOfDay(for: $0) == $0 })
    }

    func testAChargeDateBeyondTheLookaheadIsStillTheNextCharge() {
        let next = UpcomingChargeCalculator.nextCharge(cadence: .yearly, dueDay: nil, anchor: date(2028, 1, 15), after: date(2026, 10, 7), calendar: calendar)
        XCTAssertEqual(next, date(2028, 1, 15), "a prepaid renewal two years out has a next charge")
        let weekly = UpcomingChargeCalculator.nextCharge(cadence: .weekly, dueDay: nil, anchor: date(2026, 10, 9), after: date(2026, 10, 7), calendar: calendar)
        XCTAssertEqual(weekly, date(2026, 10, 9))
        let passed = UpcomingChargeCalculator.nextCharge(cadence: .weekly, dueDay: nil, anchor: date(2026, 10, 1), after: date(2026, 10, 7), calendar: calendar)
        XCTAssertEqual(passed, date(2026, 10, 8), "an anchor in the past steps forward as before")
    }

    func testNextChargeLooksBeyondTheThirtyDayWindow() {
        let next = UpcomingChargeCalculator.nextCharge(cadence: .yearly, dueDay: nil, anchor: date(2026, 3, 5), after: date(2026, 9, 7), calendar: calendar)
        XCTAssertEqual(next, date(2027, 3, 5))
        XCTAssertNil(UpcomingChargeCalculator.nextCharge(cadence: .weekly, dueDay: nil, anchor: nil, after: date(2026, 9, 7), calendar: calendar))
    }

    func testChargesIncludeEveryCadenceWithAChargeDate() {
        let expenses = [
            Expense(name: "Groceries", amount: 120, category: .food, cadence: .weekly, chargeDate: date(2026, 9, 5)),
            Expense(name: "Insurance", amount: 420, category: .insurance, cadence: .quarterly, chargeDate: date(2026, 6, 15)),
            Expense(name: "Domain", amount: 12, category: .subscriptions, cadence: .yearly, chargeDate: date(2025, 9, 20)),
        ]
        let charges = UpcomingChargeCalculator.charges(for: expenses, from: date(2026, 9, 7), calendar: calendar)
        XCTAssertEqual(charges.map(\.expense.name), ["Groceries", "Insurance", "Groceries", "Domain", "Groceries", "Groceries"])
        XCTAssertEqual(charges.map(\.date), [date(2026, 9, 12), date(2026, 9, 15), date(2026, 9, 19), date(2026, 9, 20), date(2026, 9, 26), date(2026, 10, 3)])
    }

    func testUnplaceableListsRecurringExpensesWithoutASchedule() {
        let expenses = [
            Expense(name: "No day", amount: 1, category: .other),
            Expense(name: "Weekly, day only", amount: 1, category: .other, cadence: .weekly, dueDay: 3),
            Expense(name: "Weekly, dated", amount: 1, category: .other, cadence: .weekly, chargeDate: date(2026, 9, 3)),
            Expense(name: "Paused", amount: 1, category: .other, cadence: .yearly, isActive: false),
            Expense(name: "Ticket", amount: 1, category: .other, cadence: .oneTime),
        ]
        XCTAssertEqual(UpcomingChargeCalculator.unplaceable(in: expenses).map(\.name), ["No day", "Weekly, day only"])
    }

    func testInvalidDueDayProducesNothing() {
        XCTAssertTrue(UpcomingChargeCalculator.occurrences(cadence: .monthly, dueDay: 0, anchor: nil, from: date(2026, 9, 1), calendar: calendar).isEmpty)
        XCTAssertTrue(UpcomingChargeCalculator.occurrences(cadence: .monthly, dueDay: 32, anchor: nil, from: date(2026, 9, 1), calendar: calendar).isEmpty)
    }

    func testChargesSkipInactiveAndUndatedAndSortByDate() {
        let expenses = [
            Expense(name: "Rent", amount: 1500, category: .housing, dueDay: 1),
            Expense(name: "Netflix", amount: 15, category: .subscriptions, dueDay: 12),
            Expense(name: "Gym", amount: 45, category: .health, dueDay: 12),
            Expense(name: "Paused", amount: 99, category: .other, dueDay: 15, isActive: false),
            Expense(name: "No day", amount: 99, category: .other),
        ]
        let charges = UpcomingChargeCalculator.charges(for: expenses, from: date(2026, 9, 7), calendar: calendar)

        XCTAssertEqual(charges.map(\.expense.name), ["Gym", "Netflix", "Rent"])
        XCTAssertEqual(charges.map(\.date), [date(2026, 9, 12), date(2026, 9, 12), date(2026, 10, 1)])
        XCTAssertEqual(UpcomingChargeCalculator.total(of: charges, converter: CurrencyConverter(baseCode: "USD")), 1560)
    }
}
