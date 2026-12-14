import UserNotifications
import XCTest
@testable import Monthlio

final class NotificationSchedulerTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private let rent = Expense(name: "Rent", amount: 1500, currencyCode: "USD", category: .housing, dueDay: 1)

    /// Sunday evening says what the week from Monday holds, in the base
    /// currency, and says nothing for a week with nothing due.
    func testTheWeeklyDigestSumsTheComingWeek() throws {
        let netflix = Expense(name: "Netflix", amount: Decimal(string: "15.49")!, currencyCode: "USD", category: .subscriptions, dueDay: 15)
        let spotify = Expense(name: "Spotify", amount: Decimal(string: "10.99")!, currencyCode: "USD", category: .subscriptions, dueDay: 16)
        let vpn = Expense(name: "VPN", amount: 5, currencyCode: "EUR", category: .subscriptions, dueDay: 17)
        let converter = CurrencyConverter(baseCode: "USD", rates: ["EUR": 2])
        // Friday 11 December 2026; the Sundays are the 13th, 20th, 27th and 3 January.
        let now = date(2026, 12, 11, 10)
        let requests = NotificationScheduler.allRequests(for: [rent, netflix, spotify, vpn], enabled: false, now: now, discreet: false, digest: true, converter: converter, calendar: calendar)
        XCTAssertEqual(requests.map(\.identifier), ["monthlio.digest.2026-12-13", "monthlio.digest.2026-12-27"], "the weeks from the 21st and from 4 January hold nothing")
        let triggers = requests.compactMap { $0.trigger as? UNCalendarNotificationTrigger }.map(\.dateComponents)
        XCTAssertEqual(triggers.map(\.hour), [18, 18])
        XCTAssertEqual(triggers.map(\.day), [13, 27])
        XCTAssertEqual(requests[0].content.title, "The week ahead")
        XCTAssertEqual(requests[0].content.body, "3 charges totalling $36.48, starting with Netflix on Tuesday.")
        XCTAssertEqual(requests[1].content.body, "1 charge totalling $1,500.00, starting with Rent on Friday.")
        XCTAssertEqual(NotificationRouter.link(in: requests[0].content.userInfo), URL(string: "monthlio://upcoming"))
        XCTAssertNil(NotificationRouter.expenseID(in: requests[0].content.userInfo), "no one expense to open")
        XCTAssertEqual(requests[0].content.categoryIdentifier, "", "no snooze or cancel on a digest")

        let discreet = NotificationScheduler.allRequests(for: [rent, netflix, spotify, vpn], enabled: false, now: now, discreet: true, digest: true, converter: converter, calendar: calendar)
        XCTAssertEqual(discreet[0].content.body, "Open Monthlio to see what's due in the coming week.")
        XCTAssertFalse(discreet[0].content.body.contains("Netflix"))

        XCTAssertTrue(NotificationScheduler.allRequests(for: [rent, netflix], enabled: false, now: now, discreet: false, converter: converter, calendar: calendar).isEmpty, "off by default")
        let sunday = NotificationScheduler.digestFireDates(from: date(2026, 12, 13, 18), calendar: calendar)
        XCTAssertEqual(sunday.first, date(2026, 12, 20, 18), "six on a Sunday has passed: the next one")
    }

    // Every test goes through allRequests, the entry point production uses:
    // `enabled` is the day-before reminders setting, so `enabled: false`
    // leaves only the notifications the expenses asked for themselves.

    /// A charge day is a civil day (noon UTC), so the day-before lead is a
    /// day in whichever zone reads it: a yearly premium saved in Tokyo for
    /// the 1st reminds at nine on the 30th in Los Angeles too. Stored as
    /// the instant it was saved at, it read as the 30th there and reminded
    /// on the 29th.
    func testTheDayBeforeLeadIsOneDayInAnotherZone() {
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let savedInTokyo = tokyo.date(from: DateComponents(year: 2026, month: 10, day: 1, hour: 0, minute: 30))!
        let premium = Expense(name: "Premium", amount: 840, currencyCode: "USD", category: .insurance, cadence: .yearly, chargeDate: ChargeDay.stored(savedInTokyo, calendar: tokyo))
        let requests = NotificationScheduler.allRequests(for: [premium], enabled: true, now: date(2026, 9, 20), discreet: false, calendar: calendar)
        let trigger = requests.compactMap { $0.trigger as? UNCalendarNotificationTrigger }.map(\.dateComponents).first
        XCTAssertEqual([trigger?.month, trigger?.day, trigger?.hour], [9, 30, 9])
    }

    func testReminderStillScheduledBeforeNineOnTheReminderDay() {
        // Charge on Oct 1, reminder at 9 AM Sep 30. Opening the app at 8 AM Sep 30 must keep it.
        let requests = NotificationScheduler.allRequests(for: [rent], enabled: true, now: date(2026, 9, 30, 8), discreet: false, calendar: calendar)
        let triggers = requests.compactMap { $0.trigger as? UNCalendarNotificationTrigger }.map(\.dateComponents)
        XCTAssertEqual(triggers.map(\.day), [30, 31], "Sep 30 for Oct 1, Oct 31 for Nov 1")
        XCTAssertEqual(triggers.map(\.hour), [9, 9])
    }

    func testReminderDroppedOnceNineHasPassed() {
        let requests = NotificationScheduler.allRequests(for: [rent], enabled: true, now: date(2026, 9, 30, 10), discreet: false, calendar: calendar)
        let triggers = requests.compactMap { $0.trigger as? UNCalendarNotificationTrigger }.map(\.dateComponents)
        XCTAssertEqual(triggers.map(\.month), [10], "Sep 30 9 AM has passed; only the Oct 31 reminder for Nov 1 remains")
    }

    func testBodyUsesTheExpenseCurrency() {
        let vpn = Expense(name: "VPN", amount: Decimal(string: "59.88")!, currencyCode: "EUR", category: .subscriptions, dueDay: 14)
        let requests = NotificationScheduler.allRequests(for: [vpn], enabled: true, now: date(2026, 9, 1), discreet: false, calendar: calendar)
        XCTAssertEqual(requests.count, 2, "Sep 14 and Oct 14 fall in the 45-day window")
        XCTAssertTrue(requests[0].content.body.contains("€59.88"), requests[0].content.body)
        XCTAssertTrue(requests[0].content.title.hasPrefix("VPN"))
    }

    func testDiscreetModeHidesNameAndAmount() {
        let requests = NotificationScheduler.allRequests(for: [rent], enabled: true, now: date(2026, 9, 1), discreet: true, calendar: calendar)
        XCTAssertFalse(requests.isEmpty)
        XCTAssertFalse(requests[0].content.title.contains("Rent"))
        XCTAssertFalse(requests[0].content.body.contains("1,500"))
    }

    func testReminderHourFollowsTheSetting() {
        let requests = NotificationScheduler.allRequests(for: [rent], enabled: true, now: date(2026, 9, 30, 8), discreet: false, hour: 18, calendar: calendar)
        let triggers = requests.compactMap { $0.trigger as? UNCalendarNotificationTrigger }.map(\.dateComponents)
        XCTAssertEqual(triggers.map(\.hour), [18, 18])

        let evening = NotificationScheduler.allRequests(for: [rent], enabled: true, now: date(2026, 9, 30, 19), discreet: false, hour: 18, calendar: calendar)
        XCTAssertEqual(evening.count, 1, "6 PM on the reminder day has passed")
    }

    func testTriggersCarryTheirCalendar() throws {
        // Without one, the device calendar reads the components: 2026 is a
        // past year in the Buddhist era, and nothing ever fires.
        let requests = NotificationScheduler.allRequests(for: [rent], enabled: true, now: date(2026, 9, 1), discreet: false, calendar: calendar)
        let trigger = try XCTUnwrap(requests.first?.trigger as? UNCalendarNotificationTrigger)
        XCTAssertEqual(trigger.dateComponents.calendar?.identifier, .gregorian)
        XCTAssertEqual(trigger.dateComponents.calendar?.timeZone, calendar.timeZone)
        XCTAssertEqual(trigger.dateComponents.year, 2026)
        XCTAssertNotNil(Calendar(identifier: .buddhist).date(from: trigger.dateComponents))
    }

    func testAOneTimeExpenseNotifiesAtItsChosenMoment() throws {
        let tickets = Expense(name: "Concert", amount: 180, currencyCode: "USD", category: .entertainment, cadence: .oneTime, chargeDate: date(2026, 10, 24), reminderDate: date(2026, 10, 23, 18, 30))
        let requests = NotificationScheduler.allRequests(for: [tickets], enabled: false, now: date(2026, 10, 7), discreet: false, calendar: calendar)
        XCTAssertEqual(requests.count, 1)
        let trigger = try XCTUnwrap(requests.first?.trigger as? UNCalendarNotificationTrigger)
        XCTAssertEqual([trigger.dateComponents.month, trigger.dateComponents.day, trigger.dateComponents.hour, trigger.dateComponents.minute], [10, 23, 18, 30])
        XCTAssertEqual(trigger.dateComponents.calendar?.identifier, .gregorian)
        XCTAssertEqual(requests.first?.content.title, "Concert")
        XCTAssertTrue(requests.first?.content.body.contains("$180.00") ?? false, requests.first?.content.body ?? "")
        XCTAssertTrue(requests.first?.identifier.hasPrefix(NotificationScheduler.expensePrefix) ?? false)

        XCTAssertTrue(NotificationScheduler.allRequests(for: [tickets], enabled: false, now: date(2026, 10, 23, 19), discreet: false, calendar: calendar).isEmpty, "a moment that has passed is not rescheduled")
    }

    func testARecurringExpenseRepeatsItsNotificationWithTheSchedule() {
        let gym = Expense(name: "Gym", amount: 40, currencyCode: "USD", category: .health, cadence: .monthly, dueDay: 20, reminderDate: date(2026, 10, 20, 9, 30))
        let dates = NotificationScheduler.reminderOccurrences(for: gym, from: date(2026, 10, 7), calendar: calendar)
        XCTAssertEqual(dates, [date(2026, 10, 20, 9, 30), date(2026, 11, 20, 9, 30)])

        let later = NotificationScheduler.reminderOccurrences(for: gym, from: date(2026, 12, 1), calendar: calendar)
        XCTAssertEqual(later, [date(2026, 12, 20, 9, 30), date(2027, 1, 20, 9, 30)], "it keeps going after the chosen day")

        let weekly = Expense(name: "Groceries", amount: 120, currencyCode: "USD", category: .food, cadence: .weekly, chargeDate: date(2026, 10, 9), reminderDate: date(2026, 10, 8, 20, 0))
        XCTAssertEqual(NotificationScheduler.reminderOccurrences(for: weekly, from: date(2026, 10, 7), calendar: calendar).prefix(2), [date(2026, 10, 8, 20), date(2026, 10, 15, 20)])

        let paused = Expense(name: "Gym", amount: 40, currencyCode: "USD", category: .health, cadence: .monthly, dueDay: 20, isActive: false, reminderDate: date(2026, 10, 20, 9, 30))
        XCTAssertTrue(NotificationScheduler.reminderOccurrences(for: paused, from: date(2026, 10, 7), calendar: calendar).isEmpty, "a paused expense is quiet")
    }

    /// A free trial gets its reminder two days before its last day without
    /// any setting, at the reminder hour; entered later than that, on the
    /// next morning still ahead, up to the last day itself.
    func testAFreeTrialIsRemindedTwoDaysBeforeItEnds() throws {
        let ends = ChargeDay.stored(date(2026, 12, 20), calendar: calendar)
        let netflix = Expense(name: "Netflix", amount: 15, currencyCode: "USD", category: .subscriptions, cadence: .monthly, dueDay: 20, chargeDate: ends, trialEndsAt: ends)
        XCTAssertEqual(NotificationScheduler.trialReminderDate(for: netflix, from: date(2026, 12, 1), calendar: calendar), date(2026, 12, 18, 9))
        XCTAssertEqual(NotificationScheduler.trialReminderDate(for: netflix, from: date(2026, 12, 18, 10), hour: 8, calendar: calendar), date(2026, 12, 19, 8), "two days before has passed: the day before")
        XCTAssertEqual(NotificationScheduler.trialReminderDate(for: netflix, from: date(2026, 12, 19, 21), calendar: calendar), date(2026, 12, 20, 9), "entered the evening before: the last morning")
        XCTAssertNil(NotificationScheduler.trialReminderDate(for: netflix, from: date(2026, 12, 20, 10), calendar: calendar), "over")
        netflix.isActive = false
        XCTAssertNil(NotificationScheduler.trialReminderDate(for: netflix, from: date(2026, 12, 1), calendar: calendar), "a cancelled trial is quiet")
        netflix.isActive = true

        let requests = NotificationScheduler.allRequests(for: [netflix], enabled: false, now: date(2026, 12, 1), discreet: false, calendar: calendar)
        let trial = try XCTUnwrap(requests.first { $0.identifier == NotificationScheduler.trialPrefix + netflix.id.uuidString })
        XCTAssertEqual(trial.content.title, "Netflix trial ends \(date(2026, 12, 20).formatted(.dateTime.weekday(.wide).month().day()))")
        XCTAssertEqual(trial.content.body, "The first charge is $15.00/mo unless you cancel before then.")
        XCTAssertEqual(NotificationRouter.expenseID(in: trial.content.userInfo), netflix.id)
        XCTAssertEqual(trial.content.categoryIdentifier, NotificationRouter.categoryIdentifier, "cancel and snooze work on it")
        let trigger = try XCTUnwrap(trial.trigger as? UNCalendarNotificationTrigger)
        XCTAssertEqual(trigger.nextTriggerDate(), date(2026, 12, 18, 9))
        XCTAssertEqual(requests.count, 1, "no day-before reminders without the setting")

        let discreet = NotificationScheduler.datedTrialRequests(for: [netflix], now: date(2026, 12, 19, 21), discreet: true, calendar: calendar)
        XCTAssertEqual(discreet.first?.request.content.title, "A free trial is ending")
        XCTAssertFalse(discreet.first?.request.content.body.contains("Netflix") ?? true)
        let lastDay = NotificationScheduler.datedTrialRequests(for: [netflix], now: date(2026, 12, 19, 21), discreet: false, calendar: calendar)
        XCTAssertEqual(lastDay.first?.request.content.body, "The first charge of $15.00/mo is today unless you cancel.")
    }

    func testAReminderMeansDaysBeforeEachCharge() {
        // Set for the day before a charge on the 20th, the reminder means
        // "a day before each charge" (the form moves it when the schedule
        // is edited; see ExpenseFormViewModelTests).
        let gym = Expense(name: "Gym", amount: 40, currencyCode: "USD", category: .health, cadence: .monthly, dueDay: 20, reminderDate: date(2026, 10, 19, 9, 30))
        XCTAssertEqual(NotificationScheduler.reminderLead(for: gym, calendar: calendar), 1)
        XCTAssertEqual(NotificationScheduler.reminderOccurrences(for: gym, from: date(2026, 10, 7), calendar: calendar), [date(2026, 10, 19, 9, 30), date(2026, 11, 19, 9, 30)])

        // Day 31 clamps in short months and the lead still holds.
        let rent = Expense(name: "Rent", amount: 1500, currencyCode: "USD", category: .housing, cadence: .monthly, dueDay: 31, reminderDate: date(2026, 10, 30, 8))
        XCTAssertEqual(NotificationScheduler.reminderOccurrences(for: rent, from: date(2026, 10, 7), calendar: calendar), [date(2026, 10, 30, 8), date(2026, 11, 29, 8)], "Nov 30 is the charge, so the 29th is the day before")

        // A weekly expense charged on Fridays, reminded on Thursdays.
        let groceries = Expense(name: "Groceries", amount: 120, currencyCode: "USD", category: .food, cadence: .weekly, chargeDate: date(2026, 10, 9), reminderDate: date(2026, 10, 8, 20))
        XCTAssertEqual(NotificationScheduler.reminderLead(for: groceries, calendar: calendar), 1)
        XCTAssertEqual(NotificationScheduler.reminderOccurrences(for: groceries, from: date(2026, 10, 7), calendar: calendar).prefix(2), [date(2026, 10, 8, 20), date(2026, 10, 15, 20)])

        // Far from any charge the reminder is its own schedule, as before.
        let loose = Expense(name: "Gym", amount: 40, currencyCode: "USD", category: .health, cadence: .monthly, dueDay: 20, reminderDate: date(2026, 10, 1, 9, 30))
        XCTAssertEqual(NotificationScheduler.reminderOccurrences(for: loose, from: date(2026, 9, 7), calendar: calendar), [date(2026, 10, 1, 9, 30), date(2026, 11, 1, 9, 30)])
        XCTAssertNil(NotificationScheduler.reminderLead(for: loose, calendar: calendar))
    }

    /// Two requests per expense, whatever the cadence, covered a weekly
    /// reminder for two weeks without a launch while the day-before
    /// reminders for the same expense covered 45 days.
    func testAWeeklyReminderCoversSixWeeksWithoutALaunch() {
        let weekly = Expense(name: "Groceries", amount: 120, currencyCode: "USD", category: .food, cadence: .weekly, chargeDate: date(2026, 10, 9), reminderDate: date(2026, 10, 8, 20))
        let dates = NotificationScheduler.reminderOccurrences(for: weekly, from: date(2026, 10, 7), calendar: calendar)
        XCTAssertEqual(dates.count, 7)
        XCTAssertEqual(dates.last, date(2026, 11, 19, 20), "six weeks after the first")
        let requests = NotificationScheduler.allRequests(for: [weekly], enabled: false, now: date(2026, 10, 7), discreet: false, calendar: calendar)
        XCTAssertEqual(requests.count, 7)

        let fortnightly = Expense(name: "Cleaner", amount: 80, currencyCode: "USD", category: .other, cadence: .biweekly, chargeDate: date(2026, 10, 9), reminderDate: date(2026, 10, 8, 20))
        XCTAssertEqual(NotificationScheduler.reminderOccurrences(for: fortnightly, from: date(2026, 10, 7), calendar: calendar).count, 4)

        let yearly = Expense(name: "Domain", amount: 12, currencyCode: "USD", category: .other, cadence: .yearly, chargeDate: date(2026, 12, 1), reminderDate: date(2026, 11, 24, 9))
        XCTAssertEqual(NotificationScheduler.reminderOccurrences(for: yearly, from: date(2026, 10, 7), calendar: calendar).count, 1, "a year away is one request")
    }

    /// A tap and the actions need to know which expense a notification is
    /// about, for both kinds of reminder.
    func testEveryRequestNamesItsExpenseAndCarriesTheActions() {
        let gym = Expense(name: "Gym", amount: 40, currencyCode: "USD", category: .health, cadence: .monthly, dueDay: 20, reminderDate: date(2026, 10, 20, 9, 30))
        let requests = NotificationScheduler.allRequests(for: [gym], enabled: true, now: date(2026, 10, 7), discreet: false, calendar: calendar)
        XCTAssertTrue(requests.contains { $0.identifier.hasPrefix(NotificationScheduler.expensePrefix) })
        XCTAssertTrue(requests.contains { $0.identifier.hasPrefix(NotificationScheduler.identifierPrefix) })
        for request in requests {
            XCTAssertEqual(NotificationRouter.expenseID(in: request.content.userInfo), gym.id, request.identifier)
            XCTAssertEqual(request.content.categoryIdentifier, NotificationRouter.categoryIdentifier, request.identifier)
        }
    }

    func testExpenseNotificationsDoNotNeedTheDayBeforeSetting() {
        let gym = Expense(name: "Gym", amount: 40, currencyCode: "USD", category: .health, cadence: .monthly, dueDay: 20, reminderDate: date(2026, 10, 20, 9, 30))
        let off = NotificationScheduler.allRequests(for: [gym, rent], enabled: false, now: date(2026, 10, 7), discreet: false, calendar: calendar)
        XCTAssertEqual(off.count, 2, "only the gym's own notifications")
        XCTAssertTrue(off.allSatisfy { $0.identifier.hasPrefix(NotificationScheduler.expensePrefix) })

        let on = NotificationScheduler.allRequests(for: [gym, rent], enabled: true, now: date(2026, 10, 7), discreet: false, calendar: calendar)
        XCTAssertGreaterThan(on.count, 2, "plus the day-before reminders")
        XCTAssertTrue(on.contains { $0.identifier.hasPrefix(NotificationScheduler.expensePrefix) })
        XCTAssertTrue(on.contains { $0.identifier.hasPrefix(NotificationScheduler.identifierPrefix) })
        let fireDates = on.compactMap { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() }
        XCTAssertEqual(fireDates, fireDates.sorted(), "soonest first")
        XCTAssertLessThanOrEqual(on.count, NotificationScheduler.maxPending)
    }

    func testTheCapKeepsTheSoonestNotifications() {
        // Thirty expenses with their own notifications next summer overflow
        // the cap on their own; the one listed last fires tomorrow and must
        // survive, and so must this month's day-before reminders.
        var expenses: [Expense] = (1...30).map { index in
            Expense(name: "Far \(index)", amount: 1, currencyCode: "USD", category: .other, cadence: .monthly, dueDay: 15, reminderDate: date(2027, 6, 14, 9))
        }
        expenses.append(Expense(name: "Soon", amount: 1, currencyCode: "USD", category: .other, cadence: .monthly, dueDay: 9, reminderDate: date(2026, 10, 8, 9)))

        let requests = NotificationScheduler.allRequests(for: expenses, enabled: true, now: date(2026, 10, 7), discreet: false, calendar: calendar)

        XCTAssertEqual(requests.count, NotificationScheduler.maxPending)
        XCTAssertTrue(requests.contains { $0.content.title == "Soon" }, "the soonest notification survives the cap")
        XCTAssertTrue(requests.contains { $0.identifier.hasPrefix(NotificationScheduler.identifierPrefix) }, "day-before reminders this month beat notifications next summer")
        let years = requests.compactMap { ($0.trigger as? UNCalendarNotificationTrigger)?.dateComponents.year }
        XCTAssertEqual(years.count, requests.count)
        XCTAssertTrue(years.allSatisfy { $0 == 2026 }, "next summer's notifications are the ones dropped (the Far expenses' day-before reminders this month stay)")
    }

    func testDiscreetExpenseNotificationsHideTheDetails() {
        let gym = Expense(name: "Gym", amount: 40, currencyCode: "USD", category: .health, cadence: .monthly, dueDay: 20, reminderDate: date(2026, 10, 20, 9, 30))
        let requests = NotificationScheduler.allRequests(for: [gym], enabled: false, now: date(2026, 10, 7), discreet: true, calendar: calendar)
        XCTAssertFalse(requests.isEmpty)
        XCTAssertFalse(requests[0].content.title.contains("Gym"))
        XCTAssertFalse(requests[0].content.body.contains("40"))
    }

    func testPendingRequestsAreCapped() {
        let many: [Expense] = (1...31).map { (day: Int) -> Expense in
            Expense(name: "Bill \(String(day))", amount: 1, category: .other, dueDay: day)
        }
        let requests = NotificationScheduler.allRequests(for: many, enabled: true, now: date(2026, 9, 1), discreet: false, calendar: calendar)
        XCTAssertLessThanOrEqual(requests.count, NotificationScheduler.maxPending)
        XCTAssertEqual(Set(requests.map(\.identifier)).count, requests.count)
    }
}
