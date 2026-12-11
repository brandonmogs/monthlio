import SwiftUI

/// A text field for an exchange rate that leaves the text alone while it is
/// typed. The money fields moved to `CurrencyAmountField` because SwiftUI's
/// `TextField(value:format:)` rewrites the text the moment it parses, and
/// digits typed at a person's pace on the hardware-keyboard path landed in
/// the wrong place (audit item 44); the rate field was the one left on that
/// API. Here the text is read into `rate` on every keystroke and formatted
/// only when focus leaves. Text that is not a rate (the other locale's
/// separator, two separators) changes nothing: the last readable rate
/// stands and the text is formatted back from it when focus leaves, as the
/// formatted field did. An empty field is a cleared rate.
struct RateField<Focus: Hashable>: View {
    @Binding private var rate: Decimal?
    private let focus: FocusState<Focus>.Binding
    private let focusValue: Focus
    @State private var text: String

    init(rate: Binding<Decimal?>, focus: FocusState<Focus>.Binding, equals focusValue: Focus) {
        _rate = rate
        self.focus = focus
        self.focusValue = focusValue
        _text = State(initialValue: RateInput.text(for: rate.wrappedValue))
    }

    private var isEditing: Bool { focus.wrappedValue == focusValue }

    var body: some View {
        TextField("0.00", text: $text)
            .keyboardType(.decimalPad)
            .focused(focus, equals: focusValue)
            .onChange(of: text) { _, typed in
                guard isEditing else { return }
                if typed.trimmingCharacters(in: .whitespaces).isEmpty {
                    rate = nil
                } else if let parsed = RateInput.rate(from: typed) {
                    rate = parsed
                }
            }
            .onChange(of: isEditing) { _, editing in
                if !editing { text = RateInput.text(for: rate) }
            }
            // The owner changed the rate from outside (a refused write
            // reverted, an import landed); while editing, every change is ours.
            .onChange(of: rate) { _, changed in
                if !isEditing { text = RateInput.text(for: changed) }
            }
    }
}
