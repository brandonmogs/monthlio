import SwiftUI

/// A row that opens a searchable list of currencies, the codes already in
/// use first. The wheel listed forty codes with no search, so finding VND
/// or ZAR meant scrolling the lot every time. Needs a navigation stack.
struct CurrencyPicker: View {
    let title: LocalizedStringKey
    @Binding var selection: String
    /// Listed first: the base, and what the expenses already use.
    var inUse: [String] = []

    init(_ title: LocalizedStringKey, selection: Binding<String>, inUse: [String] = []) {
        self.title = title
        _selection = selection
        self.inUse = inUse
    }

    var body: some View {
        NavigationLink {
            CurrencyPickerList(title: title, selection: $selection, inUse: inUse)
        } label: {
            LabeledContent(title) {
                Text(CurrencyCatalog.label(for: selection))
                    .lineLimit(1)
            }
        }
    }
}

struct CurrencyPickerList: View {
    @Environment(\.dismiss) private var dismiss
    let title: LocalizedStringKey
    @Binding var selection: String
    var inUse: [String]
    @State private var query = ""

    var body: some View {
        let shown = CurrencyCatalog.search(query, including: inUse + [selection])
        let first = shown.filter { inUse.contains($0) }
        let rest = shown.filter { !inUse.contains($0) }

        List {
            if shown.isEmpty {
                ContentUnavailableView.search(text: query)
                    .listRowBackground(Color.clear)
            }
            if !first.isEmpty {
                Section("In use") {
                    ForEach(first, id: \.self) { row($0) }
                }
            }
            if !rest.isEmpty {
                Section {
                    ForEach(rest, id: \.self) { row($0) }
                } header: {
                    if !first.isEmpty { Text("All currencies") }
                }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $query, prompt: "Code or name")
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ code: String) -> some View {
        Button {
            selection = code
            dismiss()
        } label: {
            HStack {
                Text(CurrencyCatalog.label(for: code))
                    .foregroundStyle(.primary)
                Spacer()
                if code == selection {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityAddTraits(code == selection ? .isSelected : [])
    }
}
