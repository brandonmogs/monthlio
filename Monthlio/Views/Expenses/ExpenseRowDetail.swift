import Foundation

/// The grey line under an expense's name: category, due day or next charge,
/// next reminder. The next-charge and reminder dates are calendar walks and
/// a list evaluates its rows often, so the text is built once per expense
/// and kept until a field it reads, or the day, changes.
@MainActor
enum ExpenseRowDetail {
    private struct Entry {
        let fingerprint: Int
        let text: String
    }

    private static var cache: [UUID: Entry] = [:]

    /// `canNotify` is whether this device may deliver the expense's
    /// reminder; when it can't, the line says so instead of promising a
    /// date.
    static func text(for expense: Expense, showsCategory: Bool, canNotify: Bool = true, catalog: CategoryCatalog = .builtIn, now: Date = .now, calendar: Calendar = .gregorianLocal) -> String {
        let title = showsCategory ? catalog.display(for: expense).title : ""
        let fingerprint = fingerprint(of: expense, title: title, canNotify: canNotify, now: now, calendar: calendar)
        if let entry = cache[expense.id], entry.fingerprint == fingerprint { return entry.text }
        let text = build(for: expense, showsCategory: showsCategory, canNotify: canNotify, catalog: catalog, now: now, calendar: calendar)
        // Deleted expenses leave their entry behind; a session never shows
        // this many, so the cap only guards against a runaway.
        if cache.count >= 2_000 { cache.removeAll() }
        cache[expense.id] = Entry(fingerprint: fingerprint, text: text)
        return text
    }

    /// Forgets every built line; tests call it.
    static func reset() {
        cache.removeAll()
    }

    /// Everything `build` reads, and the day, since "Next" and "Notifies"
    /// move with it. `title` is the category line, or empty when it is
    /// not shown: a renamed custom category changes it.
    private static func fingerprint(of expense: Expense, title: String, canNotify: Bool, now: Date, calendar: Calendar) -> Int {
        var hasher = Hasher()
        hasher.combine(title)
        hasher.combine(canNotify)
        hasher.combine(expense.cadenceRaw)
        hasher.combine(expense.dueDay)
        hasher.combine(expense.chargeDate)
        hasher.combine(expense.reminderDate)
        hasher.combine(expense.trialEndsAt)
        hasher.combine(expense.isActive)
        hasher.combine(calendar.startOfDay(for: now))
        return hasher.finalize()
    }

    static func build(for expense: Expense, showsCategory: Bool, canNotify: Bool = true, catalog: CategoryCatalog = .builtIn, now: Date = .now, calendar: Calendar = .gregorianLocal) -> String {
        var parts: [String] = []
        if showsCategory { parts.append(catalog.display(for: expense).title) }
        if expense.isOnTrial(asOf: now, calendar: calendar), let end = expense.trialEnd(calendar: calendar) {
            parts.append(String(localized: "Trial ends \(end.formatted(.dateTime.month(.abbreviated).day()))"))
        }
        if let oneTimeDate = expense.oneTimeDate {
            parts.append(oneTimeDate.formatted(.dateTime.month(.abbreviated).day().year()))
        } else if expense.cadence == .monthly, let dueDay = expense.dueDay {
            parts.append(String(localized: "Due on the \(OrdinalFormat.string(dueDay))"))
        } else if expense.cadence != .monthly {
            parts.append(expense.cadence.title)
            if let next = UpcomingChargeCalculator.nextCharge(for: expense, after: now, calendar: calendar) {
                parts.append(String(localized: "Next \(next.formatted(.dateTime.month(.abbreviated).day()))"))
            }
        }
        if let notifies = NotificationScheduler.reminderOccurrences(for: expense, from: now, limit: 1, calendar: calendar).first {
            // The date is a promise this device can't keep without the permission.
            parts.append(canNotify
                ? String(localized: "Notifies \(notifies.formatted(.dateTime.month(.abbreviated).day()))")
                : String(localized: "Notifications off"))
        }
        return parts.joined(separator: " · ")
    }
}
