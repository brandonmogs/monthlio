import SwiftData
import SwiftUI

/// Monthly take-home, written when the field is left.
struct IncomeSection: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(CurrencyStore.self) private var currencyStore
    @Query(sort: \AppSettings.createdAt) private var settingsRows: [AppSettings]
    @State private var income: Decimal?
    @FocusState private var incomeFocused: Bool

    private var settings: AppSettings? { settingsRows.first }

    var body: some View {
        Section {
            TextField(
                "Monthly take-home",
                value: $income,
                format: .currency(code: currencyStore.baseCode),
                prompt: Text("Monthly take-home")
            )
            .keyboardType(.decimalPad)
            .focused($incomeFocused)
            .onSubmit(commitIncome)
            // Written when the field is left, not on every keystroke (5200
            // used to be four saves and four CloudKit pushes).
            .onChange(of: incomeFocused) { _, focused in
                if !focused { commitIncome() }
            }
            .onAppear {
                // Read-only: `current` would insert a row, which on a fresh
                // synced device races the first iCloud import and leaves two.
                let current = AppSettings.existing(in: modelContext)
                income = (current?.hasIncome ?? false) ? current?.monthlyIncome : nil
            }
            .onDisappear(perform: commitIncome)
        } header: {
            Text("Income")
        } footer: {
            Text("After-tax income per month in \(currencyStore.baseCode). Used to show what's left after expenses.")
        }
    }

    private func commitIncome() {
        do {
            if try RowCommit.income(income, in: modelContext) == .invalid {
                income = settings?.monthlyIncome
                Haptics.warning()
            }
        } catch {
            income = settings?.monthlyIncome
            Haptics.warning()
        }
    }
}
