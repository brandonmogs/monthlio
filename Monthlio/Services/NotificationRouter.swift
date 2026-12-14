import Foundation
import Observation
import SwiftData
import UserNotifications

/// What happens to the notifications Monthlio schedules once they fire.
/// Without a delegate, iOS dropped a reminder that fired while the app was
/// open, so the row's "Notifies 15 Dec" promise was not kept, and a tap
/// opened whatever tab was last shown and left the user hunting for the
/// expense. Now a reminder is shown in the foreground too, a tap opens
/// the expense's editor through a `monthlio://expense/<id>` link, and the
/// reminder carries two actions that run without opening the app: Remind
/// Me Tomorrow and Mark Cancelled.
@MainActor
@Observable
final class NotificationRouter {
    static let shared = NotificationRouter()
    /// The notification center holds its delegate weakly.
    private static let delegate = NotificationDelegate()

    /// The link a tapped notification asks for; `RootTabView` opens and
    /// clears it.
    var pendingLink: URL?
    /// Runs Mark Cancelled on the store. Set at launch with the container,
    /// since an action can arrive with no scene up.
    var performAction: ((Action, UUID) -> Void)?

    enum Action: String, CaseIterable {
        case snooze = "monthlio.action.snooze"
        case cancel = "monthlio.action.cancel"
    }

    nonisolated static let categoryIdentifier = "monthlio.expense"
    nonisolated static let expenseIDKey = "expenseID"
    /// A notification about no one expense (the weekly digest) carries the
    /// `monthlio://` link a tap opens instead.
    nonisolated static let linkKey = "link"
    /// A snoozed reminder's identifier: the prefix and the expense id, so
    /// a second snooze replaces the first. Outside the scheduler's own
    /// prefixes, so a reschedule when the app next opens leaves it alone.
    nonisolated static let snoozePrefix = "monthlio.snooze."

    init() {}

    /// Registers the delegate and the actions. Called before the app
    /// finishes launching, so a tap that starts the app is delivered too.
    func install(center: UNUserNotificationCenter = .current()) {
        center.delegate = Self.delegate
        center.setNotificationCategories([Self.category])
    }

    /// A tapped reminder: open its expense.
    func open(expenseID: UUID) {
        pendingLink = DeepLink.url(for: expenseID)
    }

    /// A tapped digest: open the tab it links to.
    func open(link: URL) {
        pendingLink = link
    }

    func perform(_ action: Action, on expenseID: UUID) {
        performAction?(action, expenseID)
    }

    /// What `performAction` does with the store: Mark Cancelled pauses the
    /// expense, which the rows show as Paused and the Recurring tab lists
    /// under Cancelled; its reminders go with the next reschedule.
    static func perform(_ action: Action, on expenseID: UUID, in context: ModelContext) {
        switch action {
        case .cancel:
            _ = try? cancel(expenseID: expenseID, in: context)
        case .snooze:
            break // Scheduled by the delegate; the store isn't involved.
        }
    }

    /// Pauses the expense. False when it no longer exists.
    static func cancel(expenseID: UUID, in context: ModelContext) throws -> Bool {
        let descriptor = FetchDescriptor<Expense>(predicate: #Predicate { $0.id == expenseID })
        guard let expense = try context.fetch(descriptor).first else { return false }
        expense.isActive = false
        try context.save()
        return true
    }

    nonisolated static var category: UNNotificationCategory {
        UNNotificationCategory(
            identifier: categoryIdentifier,
            actions: [
                UNNotificationAction(identifier: Action.snooze.rawValue, title: String(localized: "Remind Me Tomorrow", comment: "Notification action: the same reminder again tomorrow")),
                UNNotificationAction(identifier: Action.cancel.rawValue, title: String(localized: "Mark Cancelled", comment: "Notification action: pause the expense"), options: [.destructive]),
            ],
            intentIdentifiers: []
        )
    }

    nonisolated static func userInfo(for expenseID: UUID) -> [AnyHashable: Any] {
        [expenseIDKey: expenseID.uuidString]
    }

    nonisolated static func expenseID(in userInfo: [AnyHashable: Any]) -> UUID? {
        (userInfo[expenseIDKey] as? String).flatMap(UUID.init(uuidString:))
    }

    nonisolated static func userInfo(opening link: URL) -> [AnyHashable: Any] {
        [linkKey: link.absoluteString]
    }

    nonisolated static func link(in userInfo: [AnyHashable: Any]) -> URL? {
        (userInfo[linkKey] as? String).flatMap(URL.init(string:))
    }

    /// The same reminder again tomorrow at the same time of day.
    nonisolated static func snoozeRequest(from content: UNNotificationContent, expenseID: UUID, now: Date = .now, calendar: Calendar = .gregorianLocal) -> UNNotificationRequest {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86_400)
        var components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: tomorrow)
        components.calendar = calendar
        return UNNotificationRequest(
            identifier: snoozePrefix + expenseID.uuidString,
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        )
    }

    /// Drops every pending reminder about the expense, the scheduler's
    /// and a snooze, when it is cancelled from the notification: the app
    /// may not come to the foreground to reschedule for a while.
    nonisolated static func removeReminders(for expenseID: UUID, center: UNUserNotificationCenter) async {
        let id = expenseID.uuidString
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        center.removePendingNotificationRequests(withIdentifiers: pending.filter { $0.contains(id) })
    }
}

/// The notification center's delegate, which iOS may call on any queue:
/// it reads what is Sendable out of the notification and hands the rest
/// to the router on the main actor.
private final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    /// A reminder that fires while the app is open is shown, with its
    /// sound; iOS drops it otherwise.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let content = response.notification.request.content
        if let link = NotificationRouter.link(in: content.userInfo) {
            if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
                await NotificationRouter.shared.open(link: link)
            }
            return
        }
        guard let expenseID = NotificationRouter.expenseID(in: content.userInfo) else { return }
        switch response.actionIdentifier {
        case NotificationRouter.Action.snooze.rawValue:
            try? await center.add(NotificationRouter.snoozeRequest(from: content, expenseID: expenseID))
        case NotificationRouter.Action.cancel.rawValue:
            await NotificationRouter.removeReminders(for: expenseID, center: center)
            await NotificationRouter.shared.perform(.cancel, on: expenseID)
        case UNNotificationDefaultActionIdentifier:
            await NotificationRouter.shared.open(expenseID: expenseID)
        default:
            break
        }
    }
}
