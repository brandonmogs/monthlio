import SwiftData
import UserNotifications
import XCTest
@testable import Monthlio

@MainActor
final class NotificationRouterTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }

    func testTheExpenseTravelsInTheUserInfoAndTheCategoryHasBothActions() {
        let id = UUID()
        XCTAssertEqual(NotificationRouter.expenseID(in: NotificationRouter.userInfo(for: id)), id)
        XCTAssertNil(NotificationRouter.expenseID(in: [:]))
        XCTAssertNil(NotificationRouter.expenseID(in: [NotificationRouter.expenseIDKey: "junk"]))

        let category = NotificationRouter.category
        XCTAssertEqual(category.identifier, NotificationRouter.categoryIdentifier)
        XCTAssertEqual(category.actions.map(\.identifier), [NotificationRouter.Action.snooze.rawValue, NotificationRouter.Action.cancel.rawValue])
        XCTAssertTrue(category.actions[1].options.contains(.destructive))
    }

    /// A tap lands on the expense, not on whichever tab was last shown.
    func testATapAsksTheRootToOpenTheExpense() {
        let router = NotificationRouter()
        let id = UUID()
        XCTAssertNil(router.pendingLink)
        router.open(expenseID: id)
        XCTAssertEqual(router.pendingLink, DeepLink.url(for: id))
    }

    func testASnoozeIsTheSameReminderTomorrowAtTheSameTime() throws {
        let content = UNMutableNotificationContent()
        content.title = "Gym"
        content.body = "$40.00 is due today."
        let now = calendar.date(from: DateComponents(year: 2027, month: 10, day: 20, hour: 9, minute: 30))!
        let id = UUID()

        let request = NotificationRouter.snoozeRequest(from: content, expenseID: id, now: now, calendar: calendar)

        XCTAssertEqual(request.identifier, NotificationRouter.snoozePrefix + id.uuidString)
        XCTAssertEqual(request.content.title, "Gym")
        XCTAssertEqual(request.content.body, "$40.00 is due today.")
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertEqual(trigger.nextTriggerDate(), calendar.date(from: DateComponents(year: 2027, month: 10, day: 21, hour: 9, minute: 30)))
        XCTAssertFalse(trigger.repeats)
    }

    func testMarkCancelledPausesTheExpense() throws {
        let container = try TestContainer.make()
        let context = container.mainContext
        let gym = Expense(name: "Gym", amount: 40, category: .health, reminderDate: .now)
        context.insert(gym)
        try context.save()

        XCTAssertTrue(try NotificationRouter.cancel(expenseID: gym.id, in: context))
        XCTAssertFalse(gym.isActive, "paused, as the Cancelled list shows it")
        XCTAssertFalse(try NotificationRouter.cancel(expenseID: UUID(), in: context), "deleted meanwhile: nothing to cancel")

        let router = NotificationRouter()
        var performed: [NotificationRouter.Action] = []
        router.performAction = { action, _ in performed.append(action) }
        router.perform(.cancel, on: gym.id)
        XCTAssertEqual(performed, [.cancel])
    }
}
