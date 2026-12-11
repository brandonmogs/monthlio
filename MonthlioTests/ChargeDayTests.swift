import SwiftData
import XCTest
@testable import Monthlio

/// Every other calendar test runs in one time zone. These save in one and
/// read in another, 16 hours away, which is where local noon broke.
final class ChargeDayTests: XCTestCase {
    private let tokyo: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return calendar
    }()

    private let losAngeles: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }()

    private func day(_ calendar: Calendar, _ year: Int, _ month: Int, _ day: Int, hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func components(_ date: Date, in calendar: Calendar) -> DateComponents {
        calendar.dateComponents([.year, .month, .day], from: date)
    }

    func testADaySavedInTokyoIsTheSameDayReadInLosAngeles() {
        let stored = ChargeDay.stored(day(tokyo, 2026, 11, 1), calendar: tokyo)
        XCTAssertTrue(ChargeDay.isCivil(stored))
        XCTAssertEqual(components(ChargeDay.local(stored, calendar: losAngeles), in: losAngeles), DateComponents(year: 2026, month: 11, day: 1))
        XCTAssertEqual(components(ChargeDay.local(stored, calendar: tokyo), in: tokyo), DateComponents(year: 2026, month: 11, day: 1))

        let westward = ChargeDay.stored(day(losAngeles, 2026, 11, 30, hour: 22), calendar: losAngeles)
        XCTAssertEqual(components(ChargeDay.local(westward, calendar: tokyo), in: tokyo), DateComponents(year: 2026, month: 11, day: 30))

        // Local noon, as 1.6 wrote it, is the previous day 16 hours west.
        let legacy = tokyo.date(bySettingHour: 12, minute: 0, second: 0, of: day(tokyo, 2026, 11, 1))!
        XCTAssertFalse(ChargeDay.isCivil(legacy))
        XCTAssertEqual(components(legacy, in: losAngeles), DateComponents(year: 2026, month: 10, day: 31))
        XCTAssertEqual(ChargeDay.local(legacy, calendar: losAngeles), legacy, "an instant is read as it always was")
    }

    func testAOneTimeChargeCountsInItsMonthInEveryZone() {
        let hotel = Expense(name: "Hotel", amount: 300, category: .other, cadence: .oneTime, chargeDate: ChargeDay.stored(day(tokyo, 2026, 11, 1), calendar: tokyo))
        XCTAssertTrue(hotel.counts(inMonthOf: day(losAngeles, 2026, 11, 15), calendar: losAngeles))
        XCTAssertFalse(hotel.counts(inMonthOf: day(losAngeles, 2026, 10, 31), calendar: losAngeles))
        XCTAssertTrue(hotel.counts(inMonthOf: day(tokyo, 2026, 11, 15), calendar: tokyo))
        XCTAssertEqual(components(hotel.oneTimeDate(calendar: losAngeles)!, in: losAngeles), DateComponents(year: 2026, month: 11, day: 1))
    }

    func testSchedulesStepFromTheCivilDayInTheReadingZone() {
        let groceries = Expense(name: "Groceries", amount: 120, category: .food, cadence: .weekly, chargeDate: ChargeDay.stored(day(tokyo, 2026, 9, 3), calendar: tokyo))
        let dates = UpcomingChargeCalculator.occurrences(for: groceries, from: day(losAngeles, 2026, 9, 7, hour: 0), calendar: losAngeles)
        XCTAssertEqual(dates, [day(losAngeles, 2026, 9, 10, hour: 0), day(losAngeles, 2026, 9, 17, hour: 0), day(losAngeles, 2026, 9, 24, hour: 0), day(losAngeles, 2026, 10, 1, hour: 0)])
        XCTAssertEqual(UpcomingChargeCalculator.nextCharge(for: groceries, after: day(losAngeles, 2026, 9, 1), calendar: losAngeles), day(losAngeles, 2026, 9, 3, hour: 0))
        XCTAssertEqual(UpcomingChargeCalculator.nextCharge(for: groceries, after: day(tokyo, 2026, 9, 1), calendar: tokyo), day(tokyo, 2026, 9, 3, hour: 0))
    }

    func testTheGregorianDayIsStoredWhateverCalendarTheDeviceShows() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = tokyo.timeZone
        let stored = ChargeDay.stored(day(tokyo, 2026, 11, 1), calendar: buddhist)
        XCTAssertEqual(stored, ChargeDay.stored(day(tokyo, 2026, 11, 1), calendar: tokyo), "never year 2569")
        XCTAssertEqual(components(ChargeDay.local(stored, calendar: buddhist), in: tokyo), DateComponents(year: 2026, month: 11, day: 1))
    }

    @MainActor
    func testRowsFromBeforeCivilDaysAreAdoptedOnce() throws {
        let container = try TestContainer.make()
        let context = container.mainContext
        let local = Calendar.gregorianLocal
        let october20 = local.date(from: DateComponents(year: 2026, month: 10, day: 20))!
        let december15 = local.date(from: DateComponents(year: 2026, month: 12, day: 15))!
        let legacy = Expense(name: "Ticket", amount: 80, category: .entertainment, cadence: .oneTime, chargeDate: local.noon(of: october20))
        let civil = Expense(name: "Insurance", amount: 420, category: .insurance, cadence: .quarterly, chargeDate: ChargeDay.stored(december15))
        let undated = Expense(name: "Rent", amount: 1500, category: .housing, dueDay: 1)
        for row in [legacy, civil, undated] { context.insert(row) }
        try context.save()

        Expense.adoptCivilChargeDays(in: context)
        let adopted = try XCTUnwrap(legacy.chargeDate)
        XCTAssertTrue(ChargeDay.isCivil(adopted))
        XCTAssertEqual(components(ChargeDay.local(adopted), in: local), DateComponents(year: 2026, month: 10, day: 20), "the day it showed here")
        XCTAssertEqual(civil.chargeDate, ChargeDay.stored(december15), "a civil day is left alone")
        XCTAssertNil(undated.chargeDate)

        Expense.adoptCivilChargeDays(in: context)
        XCTAssertEqual(legacy.chargeDate, adopted, "a second pass changes nothing")
    }
}
