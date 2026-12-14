import Foundation
import Observation
import SwiftData

/// Form state and validation for adding or editing an expense.
@MainActor
@Observable
final class ExpenseFormViewModel {
    var name: String
    var amount: Decimal?
    /// Set by the amount field while its text is something but not an
    /// amount (a separator the locale reads another way), so the footer
    /// can say why Save is off.
    var amountUnreadable = false
    var currencyCode: String
    /// The built-in category: the one chosen, or the one kept underneath
    /// a custom one for a device that doesn't have it.
    var category: ExpenseCategory
    /// A category of the user's own, when one is chosen.
    var customCategoryID: UUID?
    /// What the picker binds to: the custom category while one is chosen,
    /// else the built-in one. Picking a built-in category drops the
    /// custom one; picking a custom category keeps the built-in underneath.
    var categoryKey: CategoryKey {
        get { customCategoryID.map { .custom($0) } ?? .builtIn(category) }
        set {
            switch newValue {
            case .builtIn(let builtIn):
                category = builtIn
                customCategoryID = nil
            case .custom(let id):
                customCategoryID = id
            }
        }
    }
    var cadence: Cadence
    var hasDueDay: Bool
    var dueDay: Int
    /// The charge date of a one-time expense, or the known next charge of
    /// a weekly, biweekly, quarterly or yearly one (see `hasChargeDate`).
    var chargeDate: Date
    var hasChargeDate: Bool
    /// A free trial first: nothing is charged until `trialEnd`, the first
    /// charge lands on it, and the schedule steps from it.
    var hasTrial: Bool {
        didSet {
            if hasTrial, !oldValue, !trialEndChosen { trialEnd = defaultTrialEnd }
        }
    }
    var trialEnd: Date
    /// Set once the row has a stored trial end or the user picked one.
    private var trialEndChosen: Bool
    var notes: String
    var isActive: Bool
    /// "#RRGGBB" or nil for the category color. Pro only; the form gates it.
    var colorHex: String?
    /// The expense's own lock-screen notification. Turning it on for a row
    /// that never had one offers the next charge at the reminder hour.
    var reminderEnabled: Bool {
        didSet {
            if reminderEnabled, !oldValue, !reminderDateChosen { reminderDate = defaultReminderDate }
        }
    }
    var reminderDate: Date
    /// Set once the row has a stored date or the user picked one, so the
    /// toggle doesn't overwrite it.
    private var reminderDateChosen: Bool
    /// Set when the user picked a date in this session: a schedule edit
    /// then leaves the pick alone instead of moving it with the charge.
    private var reminderDatePicked = false

    /// Non-nil when editing an existing expense.
    let existing: Expense?
    /// The row's identity, kept apart from the model: a sync import can
    /// delete the row under an open sheet, after which the model's
    /// properties can't be read (SwiftData ends the app on the attempt)
    /// but its identity still says what is gone.
    private let existingID: PersistentIdentifier?

    enum SaveError: LocalizedError, Equatable {
        /// The row was deleted while the sheet was open.
        case expenseDeleted

        var errorDescription: String? {
            String(localized: "This expense was deleted on another device while you were editing it, so your changes can't be saved.")
        }
    }

    init(expense: Expense? = nil) {
        // A sheet re-rendered after its row was deleted builds a view model
        // it then discards (the first stays in @State); reading the deleted
        // row's properties here would end the app, so a gone row reads as none.
        let expense = expense.flatMap { Self.isGone($0) ? nil : $0 }
        existing = expense
        existingID = expense?.persistentModelID
        name = expense?.name ?? ""
        amount = expense?.amount
        currencyCode = expense?.currencyCode ?? CurrencyFormat.baseCode
        category = expense?.category ?? .subscriptions
        customCategoryID = expense?.customCategoryID
        cadence = expense?.cadence ?? .monthly
        // Charge dates are stored as civil days; the form works in the
        // device's calendar (`ChargeDay`).
        let chargeDay = expense?.chargeDate.map { ChargeDay.local($0) }
        // A monthly expense imported with a charge date but no due day is
        // edited as its day of month, so saving doesn't lose the schedule.
        let importedDay = expense
            .flatMap { $0.cadence == .monthly && $0.dueDay == nil ? chargeDay : nil }
            .map { Calendar.gregorianLocal.component(.day, from: $0) }
        let anchorDay = chargeDay.map { Calendar.gregorianLocal.component(.day, from: $0) }
        hasDueDay = expense?.dueDay != nil || importedDay != nil
        // Switching a dated schedule to monthly offers its day of month.
        dueDay = expense?.dueDay ?? importedDay ?? anchorDay ?? 1
        // A yearly or quarterly row that only knows a day of month (pre-1.4
        // rows, CSVs with just a due day) offers the next such day, so the
        // one hint it has is a tap away from becoming a date.
        let dayOnlyAnchor = expense.flatMap { row -> Date? in
            guard row.cadence != .monthly, row.cadence != .oneTime, row.chargeDate == nil, let day = row.dueDay else { return nil }
            return UpcomingChargeCalculator.nextCharge(cadence: .monthly, dueDay: day, anchor: nil)
        }
        // A one-time row from before charge dates existed hits on the day it
        // was created; seeding today would move it on an unrelated edit.
        chargeDate = chargeDay ?? expense?.oneTimeDate ?? dayOnlyAnchor ?? .now
        hasChargeDate = (expense?.cadence.isRecurring ?? false) && expense?.chargeDate != nil
        let trialEndDay = expense?.trialEnd()
        hasTrial = trialEndDay != nil
        trialEnd = trialEndDay ?? .now
        trialEndChosen = trialEndDay != nil
        notes = expense?.notes ?? ""
        isActive = expense?.isActive ?? true
        colorHex = expense?.colorHex
        reminderEnabled = expense?.reminderDate != nil
        // A recurring notification that has already fired is shown at its
        // next delivery, not at the stored anchor (a date the picker can't
        // even select); a one-off that fired keeps its date.
        reminderDate = expense.flatMap { row in
            NotificationScheduler.reminderOccurrences(for: row, limit: 1).first ?? row.reminderDate
        } ?? .now
        reminderDateChosen = expense?.reminderDate != nil
    }

    /// The next charge at the device's reminder hour. When that moment has
    /// passed (the charge is today and it's afternoon) it is the charge
    /// after it, never the day after a charge; a one-time charge already
    /// today gets the next whole hour; a schedule that can't say gets
    /// tomorrow at the reminder hour.
    var defaultReminderDate: Date {
        let calendar = Calendar.gregorianLocal
        let hour = DeviceSettings.reminderHour()
        let now = Date.now
        func atReminderHour(_ day: Date) -> Date { calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day }

        if cadence.isRecurring, let next = nextChargeDate {
            let candidate = atReminderHour(next)
            if candidate > now { return candidate }
            if let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)),
               let following = UpcomingChargeCalculator.nextCharge(cadence: cadence, dueDay: resolvedDueDay, anchor: resolvedChargeDate, after: tomorrow) {
                return atReminderHour(following)
            }
        } else if cadence == .oneTime {
            let candidate = atReminderHour(chargeDate)
            if candidate > now { return candidate }
            let thisHour = calendar.date(from: calendar.dateComponents([.year, .month, .day, .hour], from: now)) ?? now
            return calendar.date(byAdding: .hour, value: 1, to: thisHour) ?? now
        }
        return atReminderHour(calendar.date(byAdding: .day, value: 1, to: now) ?? now)
    }

    /// A custom category the catalog no longer has (deleted on another
    /// device, or on the Categories screen under this sheet) falls back to
    /// the built-in one, as every row shows it.
    func reconcileCategory(with catalog: CategoryCatalog) {
        if let id = customCategoryID, !catalog.contains(id) { customCategoryID = nil }
    }

    /// Where a new trial's end is offered: the charge date already known
    /// when it is ahead, else a week from today, the most common trial.
    var defaultTrialEnd: Date {
        let calendar = Calendar.gregorianLocal
        let today = calendar.startOfDay(for: .now)
        if cadence.isRecurring, hasChargeDate || cadence == .oneTime, chargeDate >= today { return chargeDate }
        return calendar.date(byAdding: .day, value: 7, to: today) ?? today
    }

    /// Called when the user picks the trial's last day.
    func chooseTrialEnd(_ date: Date) {
        trialEnd = date
        trialEndChosen = true
    }

    /// The trial's last day, for a recurring expense with the toggle on.
    var resolvedTrialEnd: Date? {
        cadence.isRecurring && hasTrial ? trialEnd : nil
    }

    var storedTrialEnd: Date? {
        resolvedTrialEnd.map { ChargeDay.stored($0) }
    }

    /// Called when the user picks a date, so a later cadence change keeps it.
    func chooseReminderDate(_ date: Date) {
        reminderDate = date
        reminderDateChosen = true
        reminderDatePicked = true
    }

    var storedReminderDate: Date? { reminderEnabled ? reminderDate : nil }

    var isEditing: Bool { existing != nil }

    /// Deleted from its context, or saved to a store once and no longer
    /// registered with any context: the two states a row passes through
    /// when another screen or a sync import removes it. A row never
    /// inserted anywhere (previews, tests) has no store identifier and is
    /// not gone. Neither check reads a stored property.
    private static func isGone(_ expense: Expense) -> Bool {
        expense.isDeleted || (expense.modelContext == nil && expense.persistentModelID.storeIdentifier != nil)
    }

    /// The row being edited, or nil once it has been deleted underneath
    /// the sheet, so nothing here reads a deleted row's properties.
    private var liveExisting: Expense? {
        existing.flatMap { Self.isGone($0) ? nil : $0 }
    }

    /// Whether the row being edited has been deleted since the sheet
    /// opened: by a sync import landing, or by another screen. The store
    /// is asked by identity, so a row deleted and saved away is noticed
    /// even when the model still looks registered.
    func isExistingGone(in context: ModelContext) -> Bool {
        guard let existing, let existingID else { return false }
        if Self.isGone(existing) { return true }
        // A row never saved has nothing in the store to ask about.
        guard existingID.storeIdentifier != nil else { return false }
        let descriptor = FetchDescriptor<Expense>(predicate: #Predicate { $0.persistentModelID == existingID })
        return ((try? context.fetchCount(descriptor)) ?? 1) == 0
    }
    var title: String { isEditing ? String(localized: "Edit Expense") : String(localized: "New Expense") }

    var trimmedName: String {
        MoneyLimits.clampedName(name)
    }

    var amountIsValid: Bool {
        MoneyLimits.isValidAmount(amount)
    }

    /// Only shown once the user has typed something that fails validation,
    /// or something the field can't read as an amount at all.
    var amountError: String? {
        guard let amount else {
            guard amountUnreadable else { return nil }
            let example = CurrencyInput.text(for: Decimal(string: "1234.5"), code: currencyCode)
            return String(localized: "Couldn't read that amount. Write it like \(example).")
        }
        guard !MoneyLimits.isValidAmount(amount) else { return nil }
        if amount.isNaN || !amount.isFinite || amount > MoneyLimits.maxAmount {
            return String(localized: "That amount is too large.")
        }
        return String(localized: "Amount must be greater than zero.")
    }

    var canSave: Bool {
        !trimmedName.isEmpty && amountIsValid
    }

    var monthlyPreview: Decimal? {
        guard let amount, amount > 0 else { return nil }
        return cadence.monthlyEquivalent(of: amount).rounded(for: currencyCode)
    }

    /// What the schedule fields mean for `cadence`: monthly keeps a due
    /// day, one-time its date, the other cadences an optional charge date.
    var resolvedDueDay: Int? {
        // A trial's first charge lands on its last day, and the monthly
        // charges after it on that day of the month.
        if let trialEnd = resolvedTrialEnd {
            return cadence == .monthly ? Calendar.gregorianLocal.component(.day, from: trialEnd) : nil
        }
        return switch cadence {
        case .monthly: hasDueDay ? dueDay : nil
        case .oneTime: nil
        // A day-only schedule stays on the row until a charge date replaces
        // it, so editing the name doesn't silently drop it.
        case .weekly, .biweekly, .quarterly, .yearly: hasChargeDate ? nil : liveExisting?.dueDay
        }
    }

    var resolvedChargeDate: Date? {
        // The schedule steps from the trial's last day, the first charge.
        if let trialEnd = resolvedTrialEnd { return trialEnd }
        return switch cadence {
        case .oneTime: chargeDate
        // An imported "next payment" date months away stays until the
        // schedule itself is edited; the form has no field for it.
        case .monthly: liveExisting?.cadence == .monthly && liveExisting?.dueDay == resolvedDueDay ? liveExisting?.chargeDate.map { ChargeDay.local($0) } : nil
        case .weekly, .biweekly, .quarterly, .yearly: hasChargeDate ? chargeDate : nil
        }
    }

    /// What is written: the picked day as a civil day (`ChargeDay`), so a
    /// trip across time zones, or a second device in a distant one, can't
    /// shift the schedule or a one-time charge's month.
    var storedChargeDate: Date? {
        resolvedChargeDate.map { ChargeDay.stored($0) }
    }

    /// The next date this schedule hits, for the form's footer.
    var nextChargeDate: Date? {
        guard cadence.isRecurring else { return nil }
        return UpcomingChargeCalculator.nextCharge(cadence: cadence, dueDay: resolvedDueDay, anchor: resolvedChargeDate)
    }

    /// The charge date when it is a first payment more than a billing
    /// period away (`Cadence.isFirstCharge`): the expense is on the books
    /// but out of the monthly total until then.
    var laterStart: Date? {
        if let trialEnd = resolvedTrialEnd, Calendar.gregorianLocal.compare(trialEnd, to: .now, toGranularity: .month) == .orderedDescending { return trialEnd }
        guard cadence.isRecurring, let start = resolvedChargeDate,
              cadence.isFirstCharge(start, asOf: .now, calendar: .gregorianLocal) else { return nil }
        return start
    }

    /// Writes the form into the model context. Returns false if invalid;
    /// throws when the store refuses the save (nothing is then pretended),
    /// or `SaveError.expenseDeleted` when the row is gone, so nothing is
    /// written into a deleted row.
    @discardableResult
    func save(in context: ModelContext) throws -> Bool {
        guard canSave, let typed = amount else { return false }
        if isExistingGone(in: context) { throw SaveError.expenseDeleted }
        // Kept in the currency's minor units: a yen has no fraction.
        let amount = typed.rounded(for: currencyCode)
        let trimmedNotes = MoneyLimits.clampedNotes(notes)

        if let existing {
            // The lead a reminder had under the old schedule ("a day before
            // the charge"), so a moved due day or charge date moves it too.
            let previousLead = NotificationScheduler.reminderLead(for: existing)
            let scheduleChanged = existing.cadence != cadence || existing.dueDay != resolvedDueDay || existing.chargeDate != storedChargeDate
            existing.name = trimmedName
            if existing.currencyCode != currencyCode || existing.cadence != cadence {
                // A new billing basis: the old amount no longer compares, so
                // "$15.49 monthly" becoming "$155.88 yearly" is not a price rise.
                existing.amount = amount
                existing.clearPriceChange()
            } else {
                let before = existing.amount
                if existing.updateAmount(amount) {
                    PriceHistory.record(existing, from: before, to: amount, in: context)
                }
            }
            existing.currencyCode = currencyCode
            existing.category = category
            existing.customCategoryID = customCategoryID
            existing.cadence = cadence
            existing.dueDay = resolvedDueDay
            existing.chargeDate = storedChargeDate
            existing.trialEndsAt = storedTrialEnd
            existing.notes = trimmedNotes.isEmpty ? nil : trimmedNotes
            existing.isActive = isActive
            existing.colorHex = colorHex
            existing.reminderDate = storedReminderDate
            // Re-anchored on the first charge of the new schedule on or after
            // the reminder's own day, so a reminder that starts next month
            // stays in next month.
            let calendar = Calendar.gregorianLocal
            if scheduleChanged, reminderEnabled, !reminderDatePicked, let previousLead,
               let next = UpcomingChargeCalculator.nextCharge(for: existing, after: calendar.startOfDay(for: reminderDate)),
               let day = calendar.date(byAdding: .day, value: -previousLead, to: next) {
                let time = calendar.dateComponents([.hour, .minute], from: reminderDate)
                existing.reminderDate = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: day)
            }
        } else {
            let expense = Expense(
                name: trimmedName,
                amount: amount,
                currencyCode: currencyCode,
                category: category,
                cadence: cadence,
                dueDay: resolvedDueDay,
                chargeDate: storedChargeDate,
                isActive: isActive,
                notes: trimmedNotes.isEmpty ? nil : trimmedNotes,
                colorHex: colorHex,
                reminderDate: storedReminderDate,
                trialEndsAt: storedTrialEnd,
                customCategoryID: customCategoryID
            )
            context.insert(expense)
        }

        if let error = context.saveReporting("the expense") { throw error }
        Haptics.success()
        return true
    }
}
