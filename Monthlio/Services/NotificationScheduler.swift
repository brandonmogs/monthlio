import Foundation
import Observation
import UserNotifications
import os

private let log = Logger(subsystem: "com.monthlio.app", category: "reminders")

/// Schedules local notifications: a reminder the day before each upcoming
/// charge when that setting is on, the notification an expense asks for
/// itself (`Expense.reminderDate`), which doesn't need the setting, a
/// reminder before a free trial ends, and, when that setting is on, a
/// Sunday-evening digest of the week ahead. All identifiers share a prefix
/// so we only ever touch our own requests.
@MainActor
@Observable
final class NotificationScheduler {
    static let shared = NotificationScheduler()

    /// The system's answer as of the last refresh. `.denied` after the user
    /// enabled reminders means they switched Monthlio off in the Settings
    /// app; Settings and the Upcoming bell say so instead of pretending.
    private(set) var authorization: UNAuthorizationStatus = .notDetermined
    /// Whether `authorization` has been read from the system this run;
    /// before that it holds the `.notDetermined` default, which is not an
    /// answer, and the rows don't show a slashed bell on it.
    private(set) var isAuthorizationKnown = false

    private let center = UNUserNotificationCenter.current()
    /// Bumped by every `reschedule`; a run that sees a newer generation
    /// after one of its awaits stops, so overlapping runs (the launch task
    /// and the scene activation, or an edit right after a delete) can't
    /// interleave their remove-all and add steps and resurrect a reminder
    /// for an expense that no longer exists.
    private var generation = 0
    nonisolated static let identifierPrefix = "monthlio.charge."
    nonisolated static let expensePrefix = "monthlio.expense."
    nonisolated static let trialPrefix = "monthlio.trial."
    nonisolated static let digestPrefix = "monthlio.digest."
    /// When the weekly digest fires: Sunday evening, before the week it
    /// describes, which starts the next day.
    nonisolated static let digestWeekday = 1
    nonisolated static let digestHour = 18
    /// How many Sundays ahead digests are pending: four weeks, within the
    /// charge lookahead, so a month without a launch still gets its digests.
    nonisolated static let digestWeeks = 4
    /// How many days before a free trial ends its reminder fires: time to
    /// cancel before the first charge.
    nonisolated static let trialLeadDays = 2
    /// How far ahead an expense's own notification is scheduled. A one-off
    /// months away must not wait for a launch within the charge window.
    nonisolated static let expenseLookaheadDays = 400
    /// Pending requests per expense for a repeating notification, by how
    /// often it fires: enough that a weekly reminder doesn't go silent
    /// after two weeks without a launch, as two of everything did, while
    /// the monthly and slower ones, whose charges the day-before reminders
    /// cover for 45 days anyway, don't crowd the cap. `allRequests` keeps
    /// the soonest `maxPending` of all of them.
    nonisolated static func expenseRequestsEach(for cadence: Cadence) -> Int {
        switch cadence {
        case .weekly: 7
        case .biweekly: 4
        case .monthly: 2
        case .quarterly, .yearly, .oneTime: 1
        }
    }
    /// How far ahead of its charge a reminder may sit and still mean "this
    /// many days before each charge" rather than a schedule of its own.
    nonisolated static let maxReminderLeadDays = 14
    nonisolated static let lookaheadDays = 45
    nonisolated static let reminderHour = 9
    /// iOS keeps at most 64 pending requests per app; leave headroom.
    nonisolated static let maxPending = 60

    private init() {}

    var isAuthorized: Bool {
        [.authorized, .provisional, .ephemeral].contains(authorization)
    }

    func requestAuthorization() async -> Bool {
        // UI tests can't answer the system prompt; treat it as granted.
        if LaunchOptions.current.inMemory { return true }
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        await refreshAuthorization()
        return granted
    }

    /// Re-reads the permission; called on every sync and when Settings opens.
    func refreshAuthorization() async {
        authorization = await center.notificationSettings().authorizationStatus
        isAuthorizationKnown = true
    }

    /// Asks for the permission when this device has never been asked. The
    /// toggle that asks lives in the form, on the device the reminder was
    /// set on; a reminder synced from another device scheduled nothing
    /// here while its row promised a date.
    func requestAuthorizationIfUndetermined() async {
        if LaunchOptions.current.inMemory { return }
        await refreshAuthorization()
        guard authorization == .notDetermined else { return }
        _ = await requestAuthorization()
    }

    /// Replaces all pending charge reminders. Pass `enabled: false` to clear.
    /// `discreet` hides names and amounts, for when the app lock is on.
    /// Nothing is scheduled while the permission is missing: iOS would
    /// drop the requests anyway, and the UI shows the denied state.
    func reschedule(for expenses: [Expense], enabled: Bool, discreet: Bool, hour: Int = reminderHour, digest: Bool = false, converter: CurrencyConverter = .identity, calendar: Calendar = .gregorianLocal) async {
        // A UI test run leaves the simulator's real notifications alone.
        if SyncPreference.isThrowawayRun { return }
        generation += 1
        let mine = generation
        // Read the models now, on the main actor, before any await.
        let requests = NotificationScheduler.allRequests(for: expenses, enabled: enabled, discreet: discreet, hour: hour, digest: digest, converter: converter, calendar: calendar)
        let active = Set(expenses.filter(\.isActive).map(\.id))
        await refreshAuthorization()
        guard mine == generation else { return }
        await removeAll(keepingSnoozesFor: active)
        guard mine == generation, !requests.isEmpty, isAuthorized else { return }
        for request in requests {
            guard mine == generation else { return }
            do {
                try await center.add(request)
            } catch {
                log.error("Couldn't schedule \(request.identifier, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// A request and when it fires, so the cap can keep the soonest.
    struct DatedRequest {
        let request: UNNotificationRequest
        let fireDate: Date
    }

    /// Everything that should be pending: the expenses' own notifications
    /// and, when that setting is on, the day-before reminders, soonest
    /// first. The cap then drops the far future rather than whichever
    /// expense the store happened to list last.
    nonisolated static func allRequests(for expenses: [Expense], enabled: Bool, now: Date = .now, discreet: Bool, hour: Int = reminderHour, digest: Bool = false, converter: CurrencyConverter = .identity, calendar: Calendar = .gregorianLocal) -> [UNNotificationRequest] {
        let own = datedExpenseRequests(for: expenses, now: now, discreet: discreet, calendar: calendar)
        let trials = datedTrialRequests(for: expenses, now: now, discreet: discreet, hour: hour, calendar: calendar)
        let dayBefore = enabled ? datedRequests(for: expenses, now: now, discreet: discreet, hour: hour, calendar: calendar) : []
        let digests = digest ? datedDigestRequests(for: expenses, converter: converter, now: now, discreet: discreet, calendar: calendar) : []
        return Array((own + trials + dayBefore + digests).sorted { $0.fireDate < $1.fireDate }.prefix(maxPending).map(\.request))
    }

    /// The next `weeks` digest moments after `now`: Sundays at six.
    nonisolated static func digestFireDates(from now: Date = .now, weeks: Int = digestWeeks, calendar: Calendar = .gregorianLocal) -> [Date] {
        var dates: [Date] = []
        var components = DateComponents(hour: digestHour, minute: 0, weekday: digestWeekday)
        components.calendar = calendar
        var cursor = now
        while dates.count < weeks, let next = calendar.nextDate(after: cursor, matching: components, matchingPolicy: .nextTime) {
            dates.append(next)
            cursor = next
        }
        return dates
    }

    /// Pure: one notification per Sunday evening for the week that starts
    /// the next day: how many charges it holds and what they add up to in
    /// the base currency, with the first by name. A week with nothing due
    /// gets no notification; silence is the news. The digest opens the
    /// Upcoming tab, not an expense, so it carries a link and no actions.
    nonisolated static func datedDigestRequests(for expenses: [Expense], converter: CurrencyConverter, now: Date = .now, discreet: Bool, calendar: Calendar = .gregorianLocal) -> [DatedRequest] {
        var requests: [DatedRequest] = []
        for fireDate in digestFireDates(from: now, calendar: calendar) {
            guard let weekStart = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: fireDate)) else { continue }
            let charges = UpcomingChargeCalculator.charges(for: expenses, from: weekStart, days: 7, calendar: calendar)
            guard let first = charges.first else { continue }
            var components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
            components.calendar = calendar

            let content = UNMutableNotificationContent()
            content.title = String(localized: "The week ahead")
            if discreet {
                content.body = String(localized: "Open Monthlio to see what's due in the coming week.")
            } else {
                let total = charges.reduce(Decimal.zero) { $0 + converter.toBase($1.expense.amount, from: $1.expense.currencyCode) }
                let amount = total.rounded(for: converter.baseCode).currencyString(in: converter.baseCode)
                let weekday = first.date.formatted(.dateTime.weekday(.wide))
                // Through AttributedString, which inflects "charge"; a plain
                // String(localized:) leaves the markup in the text.
                let body = AttributedString(localized: "^[\(charges.count) charge](inflect: true) totalling \(amount), starting with \(first.expense.name) on \(weekday).")
                content.body = String(body.characters)
            }
            content.sound = .default
            content.userInfo = NotificationRouter.userInfo(opening: DeepLink.url(for: .upcoming))

            let day = calendar.dateComponents([.year, .month, .day], from: fireDate)
            requests.append(DatedRequest(request: UNNotificationRequest(
                identifier: digestPrefix + "\(day.year ?? 0)-\(day.month ?? 0)-\(day.day ?? 0)",
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            ), fireDate: fireDate))
        }
        return requests
    }

    /// When the reminder before a free trial's end fires: `trialLeadDays`
    /// before its last day at the reminder hour, or the next of the days
    /// up to that one still ahead (a trial entered the evening before it
    /// ends is reminded on its last morning). Nil once that has passed.
    nonisolated static func trialReminderDate(for expense: Expense, from now: Date = .now, hour: Int = reminderHour, calendar: Calendar = .gregorianLocal) -> Date? {
        guard expense.isActive, let end = expense.trialEnd(calendar: calendar) else { return nil }
        for lead in stride(from: trialLeadDays, through: 0, by: -1) {
            guard let day = calendar.date(byAdding: .day, value: -lead, to: end),
                  let fireDate = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) else { continue }
            if fireDate > now { return fireDate }
        }
        return nil
    }

    /// Pure: one reminder per free trial still ahead, no setting needed (a
    /// trial is entered on purpose, and the first charge is the moment it
    /// is for). The day-before reminders, when on, cover the charge too.
    nonisolated static func datedTrialRequests(for expenses: [Expense], now: Date = .now, discreet: Bool, hour: Int = reminderHour, calendar: Calendar = .gregorianLocal) -> [DatedRequest] {
        var requests: [DatedRequest] = []
        for expense in expenses {
            guard let fireDate = trialReminderDate(for: expense, from: now, hour: hour, calendar: calendar),
                  let end = expense.trialEnd(calendar: calendar) else { continue }
            var components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
            components.calendar = calendar

            let content = UNMutableNotificationContent()
            let when = end.formatted(.dateTime.weekday(.wide).month().day())
            if discreet {
                content.title = String(localized: "A free trial is ending")
                content.body = String(localized: "Open Monthlio to see which one, and cancel it in time if you want to.")
            } else {
                let amount = expense.amount.currencyString(in: expense.currencyCode) + expense.cadence.shortSuffix
                content.title = String(localized: "\(expense.name) trial ends \(when)")
                content.body = calendar.isDate(end, inSameDayAs: fireDate)
                    ? String(localized: "The first charge of \(amount) is today unless you cancel.")
                    : String(localized: "The first charge is \(amount) unless you cancel before then.")
            }
            content.sound = .default
            content.categoryIdentifier = NotificationRouter.categoryIdentifier
            content.userInfo = NotificationRouter.userInfo(for: expense.id)

            requests.append(DatedRequest(request: UNNotificationRequest(
                identifier: trialPrefix + expense.id.uuidString,
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            ), fireDate: fireDate))
        }
        return requests
    }

    /// When an expense's own notification fires next: the chosen moment for
    /// a one-time expense; for a recurring one, the chosen moment and then
    /// the same lead before each later charge at the same time of day.
    ///
    /// The reminder belongs to the first charge on or after its day. Within
    /// `maxReminderLeadDays` of that charge it means "this many days before
    /// the charge" and follows the schedule, so a due day moved from the
    /// 12th to the 20th moves the reminder too. Further away, or with no
    /// schedule to follow (a weekly expense without a charge date), it
    /// repeats with the cadence from the chosen day, as before.
    nonisolated static func reminderOccurrences(for expense: Expense, from now: Date = .now, limit: Int? = nil, calendar: Calendar = .gregorianLocal) -> [Date] {
        let limit = limit ?? expenseRequestsEach(for: expense.cadence)
        guard let reminderDate = expense.reminderDate, expense.isActive, limit > 0 else { return [] }
        guard expense.cadence.isRecurring else { return reminderDate > now ? [reminderDate] : [] }
        let time = calendar.dateComponents([.hour, .minute], from: reminderDate)
        let reminderDay = calendar.startOfDay(for: reminderDate)
        // Earlier occurrences aren't wanted: start at the chosen day, or
        // today once that day has passed.
        let start = max(reminderDay, calendar.startOfDay(for: now))

        let days: [Date]
        if let lead = reminderLead(for: expense, calendar: calendar) {
            days = UpcomingChargeCalculator
                .occurrences(for: expense, from: start, days: expenseLookaheadDays + maxReminderLeadDays, calendar: calendar)
                .compactMap { calendar.date(byAdding: .day, value: -lead, to: $0) }
        } else {
            days = UpcomingChargeCalculator.occurrences(
                cadence: expense.cadence,
                dueDay: expense.cadence == .monthly ? calendar.component(.day, from: reminderDate) : nil,
                anchor: reminderDate,
                from: start,
                days: expenseLookaheadDays,
                calendar: calendar
            )
        }
        return Array(days
            .compactMap { calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: $0) }
            .filter { $0 > now }
            .prefix(limit))
    }

    /// Days between the reminder's day and the first charge on or after it,
    /// when that is within `maxReminderLeadDays`: the reminder then means
    /// "this many days before each charge". Nil when the reminder is far
    /// from any charge or the expense has no schedule to follow.
    nonisolated static func reminderLead(for expense: Expense, calendar: Calendar = .gregorianLocal) -> Int? {
        guard let reminderDate = expense.reminderDate, expense.cadence.isRecurring else { return nil }
        let reminderDay = calendar.startOfDay(for: reminderDate)
        guard let charge = UpcomingChargeCalculator.nextCharge(for: expense, after: reminderDay, calendar: calendar),
              let lead = calendar.dateComponents([.day], from: reminderDay, to: calendar.startOfDay(for: charge)).day,
              (0...maxReminderLeadDays).contains(lead) else { return nil }
        return lead
    }

    /// Pure: the notifications expenses asked for themselves, with their
    /// fire dates so `allRequests` can sort and cap them.
    nonisolated static func datedExpenseRequests(for expenses: [Expense], now: Date = .now, discreet: Bool, calendar: Calendar = .gregorianLocal) -> [DatedRequest] {
        var requests: [DatedRequest] = []
        for expense in expenses where expense.reminderDate != nil {
            for fireDate in reminderOccurrences(for: expense, from: now, calendar: calendar) {
                var components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
                components.calendar = calendar

                let content = UNMutableNotificationContent()
                let nextCharge = UpcomingChargeCalculator.nextCharge(for: expense, after: fireDate, calendar: calendar)
                if discreet {
                    content.title = String(localized: "A charge is coming up")
                    content.body = String(localized: "Open Monthlio to see what's due.")
                } else {
                    let amount = expense.amount.currencyString(in: expense.currencyCode)
                    content.title = expense.name
                    if let nextCharge {
                        let when = nextCharge.formatted(.dateTime.weekday(.wide).month().day())
                        content.body = calendar.isDate(nextCharge, inSameDayAs: fireDate)
                            ? String(localized: "\(amount) is due today.")
                            : String(localized: "\(amount) hits on \(when).")
                    } else {
                        content.body = amount
                    }
                }
                content.sound = .default
                content.categoryIdentifier = NotificationRouter.categoryIdentifier
                content.userInfo = NotificationRouter.userInfo(for: expense.id)

                requests.append(DatedRequest(request: UNNotificationRequest(
                    identifier: expensePrefix + "\(expense.id.uuidString)-\(fireDate.timeIntervalSince1970)",
                    content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                ), fireDate: fireDate))
            }
        }
        return requests
    }

    /// Pure: the day-before reminders that should be pending as of `now`,
    /// with their fire dates. A reminder fires at `hour` o'clock the day
    /// before the charge; it's skipped only once that moment has passed,
    /// not at midnight of that day. Callers go through `allRequests`.
    nonisolated static func datedRequests(for expenses: [Expense], now: Date = .now, discreet: Bool, hour: Int = reminderHour, calendar: Calendar = .gregorianLocal) -> [DatedRequest] {
        let charges = UpcomingChargeCalculator.charges(for: expenses, from: now, days: lookaheadDays, calendar: calendar)
        var requests: [DatedRequest] = []

        for charge in charges {
            guard let dayBefore = calendar.date(byAdding: .day, value: -1, to: charge.date) else { continue }
            var components = calendar.dateComponents([.year, .month, .day], from: dayBefore)
            components.hour = hour
            components.minute = 0
            // The trigger reads bare components in the device calendar: on a
            // Buddhist-calendar iPhone a Gregorian 2026 is a past year and
            // the reminder never fires. Carry the calendar they were made in.
            components.calendar = calendar
            guard let fireDate = calendar.date(from: components), fireDate > now else { continue }

            let content = UNMutableNotificationContent()
            let when = charge.date.formatted(.dateTime.weekday(.wide).month().day())
            if discreet {
                content.title = String(localized: "A charge is due tomorrow")
                content.body = String(localized: "Open Monthlio to see what hits on \(when).")
            } else {
                let amount = charge.expense.amount.currencyString(in: charge.expense.currencyCode)
                content.title = String(localized: "\(charge.expense.name) due tomorrow")
                content.body = String(localized: "\(amount) hits on \(when).")
            }
            content.sound = .default
            content.categoryIdentifier = NotificationRouter.categoryIdentifier
            content.userInfo = NotificationRouter.userInfo(for: charge.expense.id)

            requests.append(DatedRequest(request: UNNotificationRequest(
                identifier: identifierPrefix + charge.id,
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            ), fireDate: fireDate))
            if requests.count == maxPending { break }
        }
        return requests
    }

    /// Removes our reminders. A snooze (Remind Me Tomorrow, from the
    /// notification) survives for an expense that is still active: the
    /// user asked for it without opening the app, and the next launch
    /// must not take it back.
    private func removeAll(keepingSnoozesFor active: Set<UUID>) async {
        let kept = Set(active.map { NotificationRouter.snoozePrefix + $0.uuidString })
        let pending = await center.pendingNotificationRequests()
        let ours = pending.map(\.identifier).filter { id in
            id.hasPrefix(NotificationScheduler.identifierPrefix)
                || id.hasPrefix(NotificationScheduler.expensePrefix)
                || id.hasPrefix(NotificationScheduler.trialPrefix)
                || id.hasPrefix(NotificationScheduler.digestPrefix)
                || (id.hasPrefix(NotificationRouter.snoozePrefix) && !kept.contains(id))
        }
        center.removePendingNotificationRequests(withIdentifiers: ours)
    }
}
