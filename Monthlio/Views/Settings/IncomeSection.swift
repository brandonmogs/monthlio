import SwiftData
import SwiftUI

/// Monthly take-home, written when the field is left. Only an income the
/// user typed is written (`FieldDraft`): one another device changed while
/// Settings was open shows up here instead of being overwritten by the
/// stale seed when the section leaves the screen.
struct IncomeSection: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(CurrencyStore.self) private var currencyStore
    @Query(sort: \AppSettings.createdAt) private var settingsRows: [AppSettings]
    @State private var draft = FieldDraft<Decimal?>(stored: nil)
    @FocusState private var incomeFocused: Bool

    private var settings: AppSettings? { settingsRows.first }

    /// Nil for no income: the field shows its prompt, not "$0.00".
    private var storedIncome: Decimal? {
        (settings?.hasIncome ?? false) ? settings?.monthlyIncome : nil
    }

    private var income: Binding<Decimal?> {
        Binding(get: { draft.value }, set: { draft.typed($0) })
    }

    var body: some View {
        Section {
            CurrencyAmountField(
                "Monthly take-home",
                amount: income,
                currencyCode: currencyStore.baseCode,
                prompt: Text("Monthly take-home"),
                focus: $incomeFocused,
                equals: true
            )
            .onSubmit(commitIncome)
            // Written when the field is left, not on every keystroke (5200
            // used to be four saves and four CloudKit pushes).
            .onChange(of: incomeFocused) { _, focused in
                if !focused { commitIncome() }
            }
            // Read-only: `current` would insert a row, which on a fresh
            // synced device races the first iCloud import and leaves two.
            .onAppear { draft.reset(to: storedIncome) }
            // The stored income changed underneath (an import landed);
            // shown unless the field is being typed in.
            .onChange(of: storedIncome) { _, stored in
                draft.storeChanged(to: stored, editing: incomeFocused)
            }
            .onDisappear(perform: commitIncome)
        } header: {
            Text("Income")
        } footer: {
            Text("After-tax income per month in \(currencyStore.baseCode). Used to show what's left after expenses.")
        }
    }

    private func commitIncome() {
        guard draft.isEdited else { return }
        do {
            if try RowCommit.income(draft.value, in: modelContext) == .invalid {
                draft.reset(to: storedIncome)
                Haptics.warning()
            } else {
                draft.committed()
            }
        } catch {
            draft.reset(to: storedIncome)
            Haptics.warning()
        }
    }
}
