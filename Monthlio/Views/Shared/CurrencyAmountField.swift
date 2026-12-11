import SwiftUI

/// A text field for a money amount that leaves the text alone while it is
/// being typed. SwiftUI's `TextField(value:format:)` rewrites an empty field
/// the moment its first digit parses: "1" becomes "$1.00" with the cursor at
/// the end, and the digits typed after it land behind the cents, so "1500"
/// typed at a person's pace was saved as $1.01. CI's add-expense test caught
/// it and a slow-typing probe reproduced it on iOS 27.2 (audit item 44).
/// Here the text is read into `amount` on every keystroke and formatted only
/// when focus leaves. The caller keeps its own focus state and says which
/// value means this field, so a form can still move focus here from the
/// field before it.
struct CurrencyAmountField<Focus: Hashable>: View {
    private let title: LocalizedStringKey
    @Binding private var amount: Decimal?
    private let currencyCode: String
    private let prompt: Text?
    private let focus: FocusState<Focus>.Binding
    private let focusValue: Focus
    /// True while the text is something but not an amount ("1.5" where the
    /// decimal separator is a comma), so the owner can say why Save is off
    /// instead of leaving a button that is merely disabled.
    private let unreadable: Binding<Bool>?
    @State private var text: String

    init(
        _ title: LocalizedStringKey,
        amount: Binding<Decimal?>,
        currencyCode: String,
        prompt: Text? = nil,
        focus: FocusState<Focus>.Binding,
        equals focusValue: Focus,
        unreadable: Binding<Bool>? = nil
    ) {
        self.title = title
        _amount = amount
        self.currencyCode = currencyCode
        self.prompt = prompt
        self.focus = focus
        self.focusValue = focusValue
        self.unreadable = unreadable
        _text = State(initialValue: CurrencyInput.text(for: amount.wrappedValue, code: currencyCode))
    }

    private var isEditing: Bool { focus.wrappedValue == focusValue }

    var body: some View {
        TextField(title, text: $text, prompt: prompt)
            .keyboardType(.decimalPad)
            .focused(focus, equals: focusValue)
            .onChange(of: text) { _, typed in
                guard isEditing else { return }
                amount = CurrencyInput.amount(from: typed, code: currencyCode)
                unreadable?.wrappedValue = amount == nil && !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            .onChange(of: isEditing) { _, editing in
                if !editing {
                    text = CurrencyInput.text(for: amount, code: currencyCode)
                    unreadable?.wrappedValue = false
                }
            }
            // The owner changed the amount from outside, such as reverting a
            // value the store refused; while editing, every change is ours.
            .onChange(of: amount) { _, changed in
                if !isEditing { text = CurrencyInput.text(for: changed, code: currencyCode) }
            }
            .onChange(of: currencyCode) { _, code in
                if !isEditing { text = CurrencyInput.text(for: amount, code: code) }
            }
    }
}
