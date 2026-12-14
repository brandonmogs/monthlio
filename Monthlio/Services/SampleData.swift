import Foundation
import SwiftData

/// Starter expenses for the empty state and a richer DEBUG-only seed.
enum SampleData {
    /// Four one-tap starters shown in the empty state. Each can be placed
    /// on the timeline as it is: a weekly or yearly charge needs a date.
    static func starterExpenses(now: Date = .now) -> [Expense] {
        let today = ChargeDay.stored(now)
        let twentieth = UpcomingChargeCalculator.nextCharge(cadence: .monthly, dueDay: 20, anchor: nil, after: now).map { ChargeDay.stored($0) }
        return [
            Expense(name: String(localized: "Rent"), amount: 1500, category: .housing, cadence: .monthly, dueDay: 1),
            Expense(name: "Netflix", amount: 15.49, category: .subscriptions, cadence: .monthly, dueDay: 12),
            Expense(name: String(localized: "Groceries"), amount: 120, category: .food, cadence: .weekly, chargeDate: today),
            Expense(name: String(localized: "Car insurance"), amount: 840, category: .insurance, cadence: .yearly, chargeDate: twentieth),
        ]
    }

    #if DEBUG
    /// Seeds a realistic set of expenses on first launch of a DEBUG build.
    /// Pass `-MonthlioSkipSeed` as a launch argument to see the empty state.
    /// Simulator only, and never into a store that syncs: a Debug run on a
    /// phone signed in to iCloud with an empty local store would export the
    /// sample set to the Development environment and on to every
    /// development device on the account, where the dedupe can't take
    /// expenses back out.
    static func seedIfNeeded(in context: ModelContext) {
        guard shouldSeed(LaunchOptions.current, syncing: SyncPreference.isEnabled(), simulator: isSimulator) else { return }
        let existing = (try? context.fetchCount(FetchDescriptor<Expense>())) ?? 0
        guard existing == 0 else { return }

        for expense in debugSeed() {
            context.insert(expense)
        }
        // With sync off there is no import to race, so the settings row the
        // supporting data fills is created here; seedSupportingData itself
        // never adds one.
        _ = AppSettings.current(in: context)
        seedSupportingData(in: context)
        context.saveReporting("the sample data")
    }

    /// The seed's conditions, apart from the environment so a test can set them.
    static func shouldSeed(_ options: LaunchOptions, syncing: Bool, simulator: Bool) -> Bool {
        !options.skipSeed && !syncing && simulator
    }

    static let isSimulator: Bool = {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }()

    /// Income, a couple of budgets (one deliberately over), and eight months
    /// of history so the dashboard has something to chart. Fills the
    /// settings row the store has and never inserts one: a second row is
    /// what the dedupe at launch exists to undo.
    static func seedSupportingData(in context: ModelContext, now: Date = .now) {
        if let settings = AppSettings.existing(in: context), settings.monthlyIncome == 0 { settings.monthlyIncome = 5200 }

        let budgetCount = (try? context.fetchCount(FetchDescriptor<CategoryBudget>())) ?? 0
        if budgetCount == 0 {
            context.insert(CategoryBudget(category: .food, cap: 550))
            context.insert(CategoryBudget(category: .subscriptions, cap: 30))
            context.insert(CategoryBudget(category: .transport, cap: 200))
        }

        let rateCount = (try? context.fetchCount(FetchDescriptor<ExchangeRate>())) ?? 0
        if rateCount == 0, CurrencyFormat.baseCode != "EUR" {
            context.insert(ExchangeRate(code: "EUR", rateToBase: Decimal(string: "1.08")!, baseCode: CurrencyFormat.baseCode))
        }

        let snapshotCount = (try? context.fetchCount(FetchDescriptor<MonthSnapshot>())) ?? 0
        if snapshotCount == 0 {
            let calendar = Calendar.current
            let totals: [Decimal] = [3120, 3180, 3180, 3260, 3240, 3390, 3390, 3410]
            for (offset, total) in totals.enumerated() {
                let monthsAgo = totals.count - offset
                guard let date = calendar.date(byAdding: .month, value: -monthsAgo, to: now) else { continue }
                let parts = calendar.dateComponents([.year, .month], from: date)
                context.insert(MonthSnapshot(year: parts.year ?? 0, month: parts.month ?? 0, total: total, updatedAt: date, currencyCode: CurrencyFormat.baseCode))
            }
        }
    }

    static func debugSeed() -> [Expense] {
        [
            Expense(name: "Rent", amount: 1850, category: .housing, cadence: .monthly, dueDay: 1),
            Expense(name: "Electric", amount: 95, category: .utilities, cadence: .monthly, dueDay: 18),
            Expense(name: "Internet", amount: 70, category: .utilities, cadence: .monthly, dueDay: 22),
            Expense(name: "Netflix", amount: 15.49, category: .subscriptions, cadence: .monthly, dueDay: 12),
            Expense(name: "Spotify", amount: 10.99, category: .subscriptions, cadence: .monthly, dueDay: 3),
            Expense(name: "Amazon Prime", amount: 139, category: .subscriptions, cadence: .yearly, dueDay: 8),
            Expense(name: "Groceries", amount: 140, category: .food, cadence: .weekly),
            Expense(name: "Gas", amount: 55, category: .transport, cadence: .biweekly),
            Expense(name: "Car insurance", amount: 420, category: .insurance, cadence: .quarterly, dueDay: 15),
            Expense(name: "Student loan", amount: 310, category: .debt, cadence: .monthly, dueDay: 28),
            Expense(name: "Gym", amount: 45, category: .health, cadence: .monthly, dueDay: 5),
            Expense(name: "Concert tickets", amount: 180, category: .entertainment, cadence: .oneTime, chargeDate: ChargeDay.stored(.now)),
            Expense(name: "VPN", amount: 59.88, currencyCode: "EUR", category: .subscriptions, cadence: .yearly, dueDay: 14),
            Expense(name: "HBO Max", amount: 15.99, category: .subscriptions, cadence: .monthly, dueDay: 9, isActive: false, notes: "Cancelled in March"),
        ]
    }
    #endif
}
