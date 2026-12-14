import Foundation

/// The minimal surface the calculator needs. `Expense` conforms; tests use a
/// plain struct so the math can be verified without touching SwiftData.
protocol ExpenseCosting {
    var amount: Decimal { get }
    var currencyCode: String { get }
    var cadence: Cadence { get }
    var category: ExpenseCategory { get }
    /// A category of the user's own, by id; `CategoryCatalog` resolves it.
    var customCategoryID: UUID? { get }
    /// The last day of a free trial, a civil day (`ChargeDay`); the first
    /// paid charge lands on it.
    var trialEndsAt: Date? { get }
    var isActive: Bool { get }
    var createdAt: Date { get }
    var chargeDate: Date? { get }
}

extension ExpenseCosting {
    /// Only `Expense` carries one; a test's plain struct never does.
    var customCategoryID: UUID? { nil }
    var trialEndsAt: Date? { nil }

    /// The trial's last day as a date in `calendar`, for a recurring
    /// expense that has one.
    func trialEnd(calendar: Calendar = .gregorianLocal) -> Date? {
        guard cadence.isRecurring, let trialEndsAt else { return nil }
        return ChargeDay.local(trialEndsAt, calendar: calendar)
    }

    /// Whether the free trial is still running on `now`'s day. The first
    /// charge lands on the trial's last day, so that day is no longer free.
    func isOnTrial(asOf now: Date = .now, calendar: Calendar = .gregorianLocal) -> Bool {
        guard let end = trialEnd(calendar: calendar) else { return false }
        return calendar.startOfDay(for: now) < calendar.startOfDay(for: end)
    }

    /// The trial's last day when it falls in a month after the one
    /// containing `date`: nothing is charged until then.
    func trialEnd(after date: Date, calendar: Calendar) -> Date? {
        guard let end = trialEnd(calendar: calendar),
              calendar.compare(end, to: date, toGranularity: .month) == .orderedDescending else { return nil }
        return end
    }

    /// True monthly cost after cadence normalization, in the expense's own currency.
    var monthlyEquivalent: Decimal {
        cadence.monthlyEquivalent(of: amount)
    }

    /// The single day a one-time expense hits, as a date in `calendar`
    /// (`chargeDate` is a civil day, see `ChargeDay`). Nil for recurring
    /// cadences.
    func oneTimeDate(calendar: Calendar) -> Date? {
        guard cadence == .oneTime else { return nil }
        return chargeDate.map { ChargeDay.local($0, calendar: calendar) } ?? createdAt
    }

    var oneTimeDate: Date? { oneTimeDate(calendar: .gregorianLocal) }

    /// The known charge day of a recurring expense when it is the first,
    /// more than one billing period after the month containing `date`
    /// (`Cadence.isFirstCharge`): the expense is on the books but costs
    /// nothing yet, as a subscription imported with a first payment next
    /// March. Nil otherwise, and for one-time expenses, which have no
    /// schedule to start.
    func laterStart(than date: Date, calendar: Calendar = .gregorianLocal) -> Date? {
        // A free trial that runs into a later month: the first charge is
        // its last day, whatever the schedule says.
        if let trialEnd = trialEnd(after: date, calendar: calendar) { return trialEnd }
        guard cadence.isRecurring, let start = chargeDate.map({ ChargeDay.local($0, calendar: calendar) }),
              cadence.isFirstCharge(start, asOf: date, calendar: calendar) else { return nil }
        return start
    }

    /// Whether this expense contributes to the month containing `date`.
    /// A one-time expense counts only in the month it hits. A recurring
    /// one counts while active, unless its known charge date is a first
    /// payment still more than a period away, or its free trial runs into
    /// a later month: before then nothing is charged, and a month must
    /// not freeze with money that never left.
    func counts(inMonthOf date: Date, calendar: Calendar = .gregorianLocal) -> Bool {
        guard isActive else { return false }
        if let oneTimeDate = oneTimeDate(calendar: calendar) {
            return calendar.isDate(oneTimeDate, equalTo: date, toGranularity: .month)
        }
        return laterStart(than: date, calendar: calendar) == nil
    }
}

/// One wedge of the category donut.
struct CategorySlice: Identifiable, Equatable {
    let category: CategoryKey
    /// The title, symbol and colour the wedge, its legend row and the
    /// headline draw.
    let display: CategoryDisplay
    let amount: Decimal
    /// Share of the monthly total, 0...1.
    let percentage: Double
    let count: Int

    init(category: CategoryKey, display: CategoryDisplay, amount: Decimal, percentage: Double, count: Int) {
        self.category = category
        self.display = display
        self.amount = amount
        self.percentage = percentage
        self.count = count
    }

    /// A built-in category's wedge.
    init(category: ExpenseCategory, amount: Decimal, percentage: Double, count: Int) {
        self.init(category: .builtIn(category), display: CategoryDisplay(category), amount: amount, percentage: percentage, count: count)
    }

    var id: CategoryKey { category }
    var amountDouble: Double { amount.doubleValue }
}

/// Pure functions over any collection of `ExpenseCosting`. This is the whole
/// app's math, so it lives in one place and is unit-tested.
enum ExpenseCalculator {
    /// Expenses that belong in the month containing `now`: active recurring
    /// ones plus one-time ones that hit that month.
    static func counted<E: ExpenseCosting>(_ expenses: [E], now: Date = .now, calendar: Calendar = .gregorianLocal) -> [E] {
        expenses.filter { $0.counts(inMonthOf: now, calendar: calendar) }
    }

    /// Sum of monthly equivalents for the month containing `now`, in the base currency.
    static func monthlyTotal<E: ExpenseCosting>(_ expenses: [E], converter: CurrencyConverter, now: Date = .now, calendar: Calendar = .gregorianLocal) -> Decimal {
        counted(expenses, now: now, calendar: calendar)
            .reduce(Decimal.zero) { $0 + converter.monthlyCostInBase(of: $1) }
    }

    /// Currency codes of this month's expenses that `converter` can't
    /// convert. Those amounts count 1:1 until the user enters a rate, so
    /// the dashboard warns and history isn't recorded while any are missing.
    static func missingRateCodes<E: ExpenseCosting>(_ expenses: [E], converter: CurrencyConverter, now: Date = .now, calendar: Calendar = .gregorianLocal) -> [String] {
        converter.missingCodes(in: counted(expenses, now: now, calendar: calendar).map(\.currencyCode))
    }

    /// Spend per category for the month containing `now`, in the base
    /// currency, sorted descending. Categories with zero spend are omitted.
    /// An expense in one of the user's own categories counts under it
    /// while `catalog` knows it, else under its built-in category.
    static func categoryBreakdown<E: ExpenseCosting>(_ expenses: [E], converter: CurrencyConverter, catalog: CategoryCatalog = .builtIn, now: Date = .now, calendar: Calendar = .gregorianLocal) -> [CategorySlice] {
        let active = counted(expenses, now: now, calendar: calendar)
        let total = monthlyTotal(active, converter: converter, now: now, calendar: calendar)
        let grouped = Dictionary(grouping: active) { catalog.key(for: $0) }

        return grouped
            .map { key, items in
                let amount = items.reduce(Decimal.zero) { $0 + converter.monthlyCostInBase(of: $1) }
                let share = total > 0 ? (amount / total).doubleValue : 0
                return CategorySlice(
                    category: key,
                    display: catalog.display(for: key),
                    amount: amount,
                    percentage: share,
                    count: items.count
                )
            }
            .filter { $0.amount > 0 }
            .sorted { lhs, rhs in
                if lhs.amount != rhs.amount { return lhs.amount > rhs.amount }
                return lhs.display.title < rhs.display.title
            }
    }
}
