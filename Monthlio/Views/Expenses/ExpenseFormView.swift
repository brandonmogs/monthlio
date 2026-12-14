import SwiftData
import SwiftUI

/// Add/edit sheet. Pass an `Expense` to edit; omit it to create a new one.
struct ExpenseFormView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(CurrencyStore.self) private var currencyStore
    @Environment(ProStore.self) private var pro
    @Environment(DeletedExpenseBuffer.self) private var deleted
    @Environment(\.categoryCatalog) private var catalog

    @State private var viewModel: ExpenseFormViewModel
    @State private var showingDeleteConfirmation = false
    @State private var showingPaywall = false
    /// A second tap on Save before the sheet is gone must not insert twice.
    @State private var didSave = false
    /// The system refused notifications when the toggle went on.
    @State private var notificationsDenied = false
    /// The store refused a save or a delete.
    @State private var storeNotice: DataNotice?
    /// The row was deleted underneath the sheet (a sync import landed, or
    /// another screen removed it); the sheet says so and closes.
    @State private var expenseGone = false
    /// The base and the currencies the expenses already use, listed first
    /// in the picker; read once, when the sheet opens.
    @State private var codesInUse: [String] = []
    @FocusState private var focusedField: Field?

    private enum Field { case name, amount, notes }

    init(expense: Expense? = nil) {
        _viewModel = State(initialValue: ExpenseFormViewModel(expense: expense))
    }

    var body: some View {
        NavigationStack {
            Form {
                detailsSection
                scheduleSection
                notificationSection
                colorSection
                notesSection
                if viewModel.isEditing {
                    statusSection
                    deleteSection
                }
            }
            .navigationTitle(viewModel.title)
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!viewModel.canSave)
                }
            }
            .onAppear {
                if !viewModel.isEditing { focusedField = .name }
                codesInUse = Expense.currencyCodesInUse(in: modelContext, base: currencyStore.baseCode)
                viewModel.reconcileCategory(with: catalog)
            }
            // The category was deleted on the Categories screen while
            // this sheet was open: the picker shows the built-in one.
            .onChange(of: catalog) { _, catalog in
                viewModel.reconcileCategory(with: catalog)
            }
            .onChange(of: viewModel.reminderEnabled) { _, enabled in
                guard enabled else { notificationsDenied = false; return }
                Task { notificationsDenied = !(await NotificationScheduler.shared.requestAuthorization()) }
            }
            .clearsNotificationsDenied($notificationsDenied)
            .sheet(isPresented: $showingPaywall) {
                PaywallView()
            }
            .dataNoticeAlert($storeNotice)
            // Read on every render, which the parent's query drives: the
            // import that deletes the row re-renders the parent and so the sheet.
            .onChange(of: viewModel.isExistingGone(in: modelContext), initial: true) { _, gone in
                if gone { expenseGone = true }
            }
            .alert("This expense was deleted", isPresented: $expenseGone) {
                Button("OK") { dismiss() }
            } message: {
                Text("It was removed on another device while this was open, so there's nothing to save.")
            }
            .confirmationDialog(
                "Delete this expense?",
                isPresented: $showingDeleteConfirmation,
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    guard let existing = viewModel.existing, !viewModel.isExistingGone(in: modelContext) else { dismiss(); return }
                    storeNotice = ExpenseDeletion.perform(existing, in: modelContext, buffer: deleted)
                    if storeNotice == nil { dismiss() }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private var detailsSection: some View {
        Section {
            TextField("Name", text: $viewModel.name, prompt: Text("Netflix, Rent…"))
                .accessibilityIdentifier("expense-name")
                .focused($focusedField, equals: .name)
                .submitLabel(.next)
                .onSubmit { focusedField = .amount }

            CurrencyAmountField(
                "Amount",
                amount: $viewModel.amount,
                currencyCode: viewModel.currencyCode,
                prompt: Text(Decimal.zero.currencyString(in: viewModel.currencyCode)),
                focus: $focusedField,
                equals: .amount,
                unreadable: $viewModel.amountUnreadable
            )
            .accessibilityIdentifier("expense-amount")

            CurrencyPicker("Currency", selection: $viewModel.currencyCode, inUse: codesInUse)

            Picker("Category", selection: $viewModel.categoryKey) {
                if !catalog.isEmpty {
                    Section("Your categories") {
                        ForEach(catalog.customDisplays) { category in
                            Label(category.title, systemImage: category.symbol).tag(category.key)
                        }
                    }
                    Section("Built in") {
                        builtInCategories
                    }
                } else {
                    builtInCategories
                }
            }

            NavigationLink {
                CustomCategoriesView()
            } label: {
                Label("Custom categories", systemImage: "tag")
            }
            .accessibilityIdentifier("expense-categories")
        } footer: {
            if let error = viewModel.amountError {
                Text(error).foregroundStyle(.red)
            }
        }
    }

    private var builtInCategories: some View {
        ForEach(ExpenseCategory.allCases) { category in
            Label(category.title, systemImage: category.symbol).tag(CategoryKey.builtIn(category))
        }
    }

    private var scheduleSection: some View {
        Section {
            Picker("Repeats", selection: $viewModel.cadence) {
                ForEach(Cadence.allCases) { cadence in
                    Text(cadence.title).tag(cadence)
                }
            }

            if viewModel.cadence.isRecurring {
                Toggle("Free trial first", isOn: $viewModel.hasTrial.animation(Motion.animation()))
                    .accessibilityIdentifier("expense-trial")
                if viewModel.hasTrial {
                    DatePicker(
                        "Trial ends",
                        selection: Binding(get: { viewModel.trialEnd }, set: { viewModel.chooseTrialEnd($0) }),
                        displayedComponents: .date
                    )
                    .accessibilityIdentifier("expense-trial-end")
                }
            }

            if viewModel.cadence == .oneTime {
                DatePicker("Charge date", selection: $viewModel.chargeDate, displayedComponents: .date)
            } else if viewModel.hasTrial {
                // The schedule steps from the trial's last day.
            } else if viewModel.cadence == .monthly {
                Toggle("Due on a specific day", isOn: $viewModel.hasDueDay.animation(Motion.animation()))

                if viewModel.hasDueDay {
                    Picker("Day of month", selection: $viewModel.dueDay) {
                        ForEach(1...31, id: \.self) { day in
                            Text(OrdinalFormat.string(day)).tag(day)
                        }
                    }
                }
            } else {
                Toggle("I know the next charge date", isOn: $viewModel.hasChargeDate.animation(Motion.animation()))

                if viewModel.hasChargeDate {
                    DatePicker("Next charge", selection: $viewModel.chargeDate, displayedComponents: .date)
                }
            }
        } footer: {
            if !scheduleFooter.isEmpty {
                Text(scheduleFooter)
            }
        }
    }

    /// Monthly-equivalent preview plus, for cadences that step from a
    /// date, where the schedule lands next.
    private var scheduleFooter: String {
        if viewModel.cadence == .oneTime {
            return String(localized: "Counts toward the month it's charged in, then drops out of your monthly total.")
        }
        var lines: [String] = []
        if let preview = monthlyPreviewText { lines.append(preview) }
        if let trialEnd = viewModel.resolvedTrialEnd {
            let day = trialEnd.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
            lines.append(viewModel.cadence == .monthly
                ? String(localized: "Nothing is charged until \(day), the first charge; later charges land on that day of the month. Monthlio reminds you two days before the trial ends.")
                : String(localized: "Nothing is charged until \(day), the first charge; the schedule continues from there. Monthlio reminds you two days before the trial ends."))
            return lines.joined(separator: " ")
        }
        if let start = viewModel.laterStart {
            lines.append(String(localized: "Starts \(start.formatted(.dateTime.month(.abbreviated).day())). It joins your monthly total that month; Upcoming and reminders follow this date."))
        } else if viewModel.cadence != .monthly {
            if let next = viewModel.nextChargeDate {
                lines.append(String(localized: "Next charge \(next.formatted(.dateTime.month(.abbreviated).day())). Upcoming and reminders follow this date."))
            } else {
                lines.append(String(localized: "Add the next charge date to see it in Upcoming and get a reminder."))
            }
        }
        return lines.joined(separator: " ")
    }

    /// The expense's own notification, independent of the day-before
    /// reminders in Settings.
    private var notificationSection: some View {
        Section {
            Toggle("Notify me on the lock screen", isOn: $viewModel.reminderEnabled.animation(Motion.animation()))
                .accessibilityIdentifier("expense-reminder")
            if viewModel.reminderEnabled {
                DatePicker(
                    "On",
                    selection: Binding(get: { viewModel.reminderDate }, set: { viewModel.chooseReminderDate($0) }),
                    // A one-off whose notification was delivered shows that
                    // past moment rather than a clamped, wrong one.
                    in: min(viewModel.reminderDate, .now)...,
                    displayedComponents: [.date, .hourAndMinute]
                )
                .accessibilityIdentifier("expense-reminder-date")
            }
            if notificationsDenied {
                NotificationsDeniedFooter(message: "Notifications are turned off for Monthlio, so this can't be delivered.")
            }
        } header: {
            Text("Notification")
        } footer: {
            Text(notificationFooter)
        }
    }

    private var notificationFooter: String {
        guard viewModel.reminderEnabled else {
            return String(localized: "A notification for this expense on a date and time you choose. Nothing leaves your device.")
        }
        let when = viewModel.reminderDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
        if viewModel.cadence.isRecurring {
            return String(localized: "Delivered \(when), then with every \(viewModel.cadence.title.lowercased()) charge after that, until you turn this off.")
        }
        return String(localized: "Delivered \(when).")
    }

    /// Monthlio Pro perk: a color of the user's own for this expense.
    private var colorSection: some View {
        Section {
            if pro.isEntitled {
                ExpenseColorPicker(selection: $viewModel.colorHex, fallback: catalog.display(for: viewModel.categoryKey).color)
            } else {
                ProLockedRow(title: "Color", systemImage: "paintpalette") {
                    showingPaywall = true
                }
                .accessibilityIdentifier("expense-color")
            }
        } header: {
            Text("Color")
        } footer: {
            Text(pro.isEntitled
                ? String(localized: "Shown on every screen and in widgets. Auto uses the category's color.")
                : String(localized: "Monthlio Pro lets you give any expense its own color."))
        }
    }

    private var notesSection: some View {
        Section("Notes") {
            TextField("Optional", text: $viewModel.notes, axis: .vertical)
                .lineLimit(2...5)
                .focused($focusedField, equals: .notes)
        }
    }

    private var statusSection: some View {
        Section {
            Toggle("Active", isOn: $viewModel.isActive)
        } footer: {
            Text("Paused expenses stay in your list but don't count toward the monthly total.")
        }
    }

    private var deleteSection: some View {
        Section {
            Button("Delete Expense", role: .destructive) {
                showingDeleteConfirmation = true
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// "≈ $9.99 per month" in base currency, or a nudge to add a rate.
    private var monthlyPreviewText: String? {
        guard let monthly = viewModel.monthlyPreview else { return nil }
        let code = viewModel.currencyCode
        let isForeign = code != currencyStore.baseCode
        guard viewModel.cadence != .monthly || isForeign else { return nil }
        guard !isForeign || currencyStore.converter.hasRate(for: code) else {
            return String(localized: "≈ \(monthly.currencyString(in: code)) per month. Add a \(code) exchange rate in Settings to include it in totals accurately.")
        }
        return String(localized: "≈ \(currencyStore.converter.toBase(monthly, from: code).roundedForBase.currencyString) per month")
    }

    private func save() {
        guard !didSave else { return }
        do {
            if try viewModel.save(in: modelContext) {
                didSave = true
                dismiss()
            } else {
                Haptics.warning()
            }
        } catch ExpenseFormViewModel.SaveError.expenseDeleted {
            Haptics.warning()
            expenseGone = true
        } catch {
            Haptics.warning()
            storeNotice = DataNotice(title: String(localized: "Couldn't save"), message: Text(error.localizedDescription))
        }
    }
}

#if DEBUG
#Preview("New") {
    ExpenseFormView()
        .modelContainer(PreviewContainer.empty)
        .environment(CurrencyStore())
        .environment(ProStore(defaults: UserDefaults(suiteName: "preview")!))
        .environment(DeletedExpenseBuffer())
}
#endif

#if DEBUG
#Preview("Edit") {
    ExpenseFormView(expense: SampleData.starterExpenses()[2])
        .modelContainer(PreviewContainer.shared)
        .environment(CurrencyStore())
        .environment(ProStore(defaults: UserDefaults(suiteName: "preview")!))
        .environment(DeletedExpenseBuffer())
}
#endif
