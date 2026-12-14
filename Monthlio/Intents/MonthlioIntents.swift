import AppIntents
import Foundation
import SwiftData

/// "Add an expense in Monthlio": a name, an amount in the base currency,
/// how it repeats and a built-in category, saved without opening the app.
struct AddExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Expense"
    static let description = IntentDescription("Adds an expense to Monthlio in your base currency.")

    @Parameter(title: "Name")
    var name: String

    @Parameter(title: "Amount")
    var amount: Double

    @Parameter(title: "Repeats", default: .monthly)
    var cadence: Cadence

    @Parameter(title: "Category", default: .other)
    var category: ExpenseCategory

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$name) at \(\.$amount) \(\.$cadence)") {
            \.$category
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let context = try IntentStore.context()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw IntentError.emptyName }
        guard amount.isFinite, amount > 0 else { throw IntentError.badAmount }
        let base = CurrencyFormat.baseCode
        // A Double is not money; the currency's minor units are.
        let decimal = Decimal(amount).rounded(for: base)
        let expense = Expense(name: trimmed, amount: decimal, currencyCode: base, category: category, cadence: cadence)
        context.insert(expense)
        try context.save()
        await IntentStore.refreshAfterChange(context)
        let cost = decimal.currencyString(in: base) + cadence.shortSuffix
        return .result(dialog: "Added \(trimmed), \(cost).")
    }
}

/// "What's my monthly total in Monthlio": the dashboard's figure.
struct MonthlyTotalIntent: AppIntent {
    static let title: LocalizedStringResource = "Monthly Total"
    static let description = IntentDescription("What your expenses come to a month, in your base currency.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
        let context = try IntentStore.context()
        guard !IntentStore.isLocked() else { throw IntentError.locked }
        let expenses = try context.fetch(FetchDescriptor<Expense>())
        let converter = IntentStore.converter(in: context)
        let total = ExpenseCalculator.monthlyTotal(expenses, converter: converter).roundedForBase
        let count = ExpenseCalculator.counted(expenses).count
        return .result(value: total.doubleValue, dialog: "This month comes to \(total.currencyString) across ^[\(count) expense](inflect: true).")
    }
}

/// "What's coming up in Monthlio": the next seven days of charges.
struct UpcomingChargesIntent: AppIntent {
    static let title: LocalizedStringResource = "Upcoming Charges"
    static let description = IntentDescription("The charges due in the next seven days and what they add up to.")

    /// How many charges are named before "and n more".
    static let named = 4

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
        let context = try IntentStore.context()
        guard !IntentStore.isLocked() else { throw IntentError.locked }
        let expenses = try context.fetch(FetchDescriptor<Expense>())
        let converter = IntentStore.converter(in: context)
        let charges = UpcomingChargeCalculator.charges(for: expenses, from: .now, days: 7)
        let total = charges.reduce(Decimal.zero) { $0 + converter.toBase($1.expense.amount, from: $1.expense.currencyCode) }.roundedForBase
        guard !charges.isEmpty else {
            return .result(value: 0, dialog: "Nothing is due in the next seven days.")
        }
        let lines = charges.prefix(Self.named).map { charge in
            "\(charge.expense.name) \(charge.expense.amount.currencyString(in: charge.expense.currencyCode)) \(charge.date.formatted(.dateTime.weekday(.wide)))"
        }
        let more = charges.count - lines.count
        let list = more > 0 ? lines.joined(separator: ", ") + " " + String(localized: "and ^[\(more) more](inflect: true)") : lines.joined(separator: ", ")
        return .result(value: total.doubleValue, dialog: "^[\(charges.count) charge](inflect: true) in the next seven days, \(total.currencyString): \(list).")
    }
}

/// The phrases Siri and the Shortcuts app offer without any setup.
struct MonthlioShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddExpenseIntent(),
            phrases: ["Add an expense in \(.applicationName)", "Add an expense to \(.applicationName)"],
            shortTitle: "Add Expense",
            systemImageName: "plus.circle"
        )
        AppShortcut(
            intent: MonthlyTotalIntent(),
            phrases: ["What's my monthly total in \(.applicationName)", "How much do I spend a month in \(.applicationName)"],
            shortTitle: "Monthly Total",
            systemImageName: "chart.pie"
        )
        AppShortcut(
            intent: UpcomingChargesIntent(),
            phrases: ["What's coming up in \(.applicationName)", "What's due soon in \(.applicationName)"],
            shortTitle: "Upcoming Charges",
            systemImageName: "calendar"
        )
    }
}

extension Cadence: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Repeats"
    static let caseDisplayRepresentations: [Cadence: DisplayRepresentation] = [
        .monthly: "Monthly",
        .weekly: "Weekly",
        .biweekly: "Every two weeks",
        .quarterly: "Quarterly",
        .yearly: "Yearly",
        .oneTime: "Once",
    ]
}

extension ExpenseCategory: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Category"
    static let caseDisplayRepresentations: [ExpenseCategory: DisplayRepresentation] = [
        .housing: "Housing",
        .utilities: "Utilities",
        .phone: "Phone",
        .subscriptions: "Subscriptions",
        .food: "Food",
        .transport: "Transport",
        .insurance: "Insurance",
        .debt: "Debt",
        .loan: "Loan",
        .health: "Health",
        .school: "School",
        .kids: "Kids",
        .pets: "Pets",
        .entertainment: "Entertainment",
        .shopping: "Shopping",
        .other: "Other",
    ]
}
