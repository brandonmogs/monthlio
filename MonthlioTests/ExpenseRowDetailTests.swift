import XCTest
@testable import Monthlio

@MainActor
final class ExpenseRowDetailTests: XCTestCase {
    private let calendar = Calendar.gregorianLocal

    override func setUp() async throws {
        try await super.setUp()
        ExpenseRowDetail.reset()
    }

    func testAMonthlyExpenseNamesItsCategoryAndDueDay() {
        let rent = Expense(name: "Rent", amount: 1500, currencyCode: "USD", category: .housing, dueDay: 5)
        let dueLine = "Due on the \(OrdinalFormat.string(5))"
        XCTAssertEqual(ExpenseRowDetail.text(for: rent, showsCategory: true), "\(ExpenseCategory.housing.title) · \(dueLine)")
        XCTAssertEqual(ExpenseRowDetail.text(for: rent, showsCategory: false), dueLine)
    }

    func testTheTextFollowsTheFieldsAndTheDay() {
        let noon = calendar.date(from: DateComponents(year: 2026, month: 3, day: 2, hour: 12))!
        let groceries = Expense(name: "Groceries", amount: 120, category: .food, cadence: .weekly, chargeDate: noon)

        let first = ExpenseRowDetail.text(for: groceries, showsCategory: false, now: noon)
        XCTAssertTrue(first.hasPrefix(Cadence.weekly.title), first)
        XCTAssertEqual(ExpenseRowDetail.text(for: groceries, showsCategory: false, now: noon), first, "the same inputs read the kept text")

        let tomorrow = calendar.date(byAdding: .day, value: 1, to: noon)!
        let later = ExpenseRowDetail.text(for: groceries, showsCategory: false, now: tomorrow)
        XCTAssertNotEqual(later, first, "a new day moves the next charge")

        groceries.reminderDate = calendar.date(byAdding: .day, value: 6, to: noon)
        let reminded = ExpenseRowDetail.text(for: groceries, showsCategory: false, now: tomorrow)
        XCTAssertNotEqual(reminded, later, "a changed field rebuilds the text")
        XCTAssertTrue(reminded.contains("Notifies"), reminded)
    }

    /// A reminder synced from another device is a date this device can't
    /// keep while the permission is missing; the row says so instead.
    func testWithoutThePermissionTheLineSaysNotificationsOff() {
        let noon = calendar.date(from: DateComponents(year: 2026, month: 3, day: 2, hour: 12))!
        let gym = Expense(name: "Gym", amount: 40, category: .health, cadence: .monthly, dueDay: 20, reminderDate: calendar.date(byAdding: .day, value: 6, to: noon))
        let allowed = ExpenseRowDetail.text(for: gym, showsCategory: false, now: noon)
        XCTAssertTrue(allowed.contains("Notifies"), allowed)

        let blocked = ExpenseRowDetail.text(for: gym, showsCategory: false, canNotify: false, now: noon)
        XCTAssertFalse(blocked.contains("Notifies"), blocked)
        XCTAssertTrue(blocked.hasSuffix("Notifications off"), blocked)
        XCTAssertEqual(ExpenseRowDetail.text(for: gym, showsCategory: false, now: noon), allowed, "the permission is part of what the kept text depends on")
    }
}
