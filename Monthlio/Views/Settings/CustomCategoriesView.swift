import SwiftData
import SwiftUI

/// Settings › Categories, and the link under the expense form's picker:
/// the user's own categories beside the sixteen built in. Add one, rename
/// it, pick its symbol and colour, reorder, delete. Deleting one moves its
/// expenses back to the built-in category each keeps underneath.
struct CustomCategoriesView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.categoryCatalog) private var catalog
    @Query private var expenses: [Expense]
    @State private var adding = false
    @State private var editing: CategoryCatalog.Entry?
    @State private var notice: DataNotice?

    var body: some View {
        List {
            Section {
                ForEach(catalog.ordered) { entry in
                    Button {
                        editing = entry
                    } label: {
                        row(entry)
                    }
                    .buttonStyle(.plain)
                }
                .onDelete(perform: delete)
                .onMove(perform: move)

                Button {
                    adding = true
                } label: {
                    Label("Add Category", systemImage: "plus")
                }
                .accessibilityIdentifier("category-add")
            } footer: {
                Text("Your categories join the built-in ones in the picker, on the dashboard, in budgets and in widgets. Deleting one moves its expenses back to the built-in category they were added under.")
            }
        }
        .navigationTitle("Categories")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // The condition inside the item: Xcode 26 can't type an `if` at
            // the top of a toolbar closure (SubscriptionsView has the same).
            ToolbarItem(placement: .primaryAction) {
                if !catalog.isEmpty { EditButton() }
            }
        }
        .sheet(isPresented: $adding) {
            CustomCategoryForm(entry: nil, nextSortOrder: (catalog.ordered.map(\.sortOrder).max() ?? -1) + 1)
        }
        .sheet(item: $editing) { entry in
            CustomCategoryForm(entry: entry, nextSortOrder: entry.sortOrder)
        }
        .dataNoticeAlert($notice)
    }

    private func row(_ entry: CategoryCatalog.Entry) -> some View {
        let count = expenses.filter { $0.customCategoryID == entry.id }.count
        return HStack(spacing: 12) {
            CategoryTile(color: entry.display.color, symbol: entry.symbol)
            Text(entry.name)
            Spacer()
            Text("^[\(count) expense](inflect: true)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func rows(for ids: Set<UUID>) -> [CustomCategory] {
        ((try? modelContext.fetch(FetchDescriptor<CustomCategory>())) ?? []).filter { ids.contains($0.id) }
    }

    /// The expenses go back to their built-in category; the row, and any
    /// duplicate of it a sync merge left, goes.
    private func delete(at offsets: IndexSet) {
        let ids = Set(offsets.map { catalog.ordered[$0].id })
        for expense in expenses where expense.customCategoryID.map(ids.contains) ?? false {
            expense.customCategoryID = nil
        }
        for row in rows(for: ids) {
            modelContext.delete(row)
        }
        if let error = modelContext.saveReporting("the categories") {
            modelContext.rollback()
            notice = DataNotice(title: String(localized: "Couldn't delete"), message: Text(error.localizedDescription))
        }
    }

    private func move(from source: IndexSet, to destination: Int) {
        var ordered = catalog.ordered
        ordered.move(fromOffsets: source, toOffset: destination)
        let order = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($1.id, $0) })
        for row in rows(for: Set(order.keys)) {
            if let position = order[row.id], row.sortOrder != position { row.sortOrder = position }
        }
        if let error = modelContext.saveReporting("the category order") {
            modelContext.rollback()
            notice = DataNotice(title: String(localized: "Couldn't save"), message: Text(error.localizedDescription))
        }
    }
}

/// Add or edit one custom category: a name, a colour, a symbol.
struct CustomCategoryForm: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let entry: CategoryCatalog.Entry?
    /// Where a new category goes: after the last one.
    let nextSortOrder: Int

    @State private var name: String
    @State private var symbol: String
    @State private var colorHex: String
    @State private var notice: DataNotice?
    @State private var didSave = false
    @FocusState private var nameFocused: Bool

    init(entry: CategoryCatalog.Entry?, nextSortOrder: Int) {
        self.entry = entry
        self.nextSortOrder = nextSortOrder
        _name = State(initialValue: entry?.name ?? "")
        _symbol = State(initialValue: entry?.symbol ?? CustomCategory.defaultSymbol)
        _colorHex = State(initialValue: entry?.colorHex ?? CustomCategory.defaultColorHex)
    }

    private var color: Color { Color(hex: colorHex) ?? .gray }
    private var trimmedName: String { MoneyLimits.clampedName(name) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        CategoryTile(color: color, symbol: symbol, size: 44)
                        TextField("Name", text: $name, prompt: Text("Church, Side business, Pets…"))
                            .accessibilityIdentifier("category-name")
                            .focused($nameFocused)
                            .submitLabel(.done)
                    }
                }

                Section("Color") {
                    ExpenseColorPicker(selection: colorSelection, fallback: Color(hex: CustomCategory.defaultColorHex) ?? .gray)
                }

                Section("Symbol") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
                        ForEach(CustomCategory.symbols, id: \.self) { candidate in
                            symbolButton(candidate)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle(entry == nil ? "New Category" : "Edit Category")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(trimmedName.isEmpty)
                }
            }
            .onAppear { if entry == nil { nameFocused = true } }
            .dataNoticeAlert($notice)
        }
        .presentationDragIndicator(.visible)
    }

    /// The expense picker's "Auto" swatch means the default grey here.
    private var colorSelection: Binding<String?> {
        Binding(
            get: { colorHex == CustomCategory.defaultColorHex ? nil : colorHex },
            set: { colorHex = $0 ?? CustomCategory.defaultColorHex }
        )
    }

    private func symbolButton(_ candidate: String) -> some View {
        let isSelected = candidate == symbol
        return Button {
            symbol = candidate
            Haptics.selection()
        } label: {
            Image(systemName: candidate)
                .font(.title3)
                .foregroundStyle(isSelected ? color.glyphColor : Color.primary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(isSelected ? color : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: candidate.replacingOccurrences(of: ".", with: " ")))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func save() {
        guard !didSave, !trimmedName.isEmpty else { return }
        let hex = ExpenseColor.canonicalHex(colorHex) ?? CustomCategory.defaultColorHex
        if let entry {
            // Every copy of the row, should a sync merge have left two.
            let rows = ((try? modelContext.fetch(FetchDescriptor<CustomCategory>())) ?? []).filter { $0.id == entry.id }
            guard !rows.isEmpty else {
                notice = DataNotice(title: String(localized: "Couldn't save"), message: Text("This category was deleted on another device."))
                return
            }
            for row in rows {
                row.name = trimmedName
                row.symbol = symbol
                row.colorHex = hex
            }
        } else {
            modelContext.insert(CustomCategory(name: trimmedName, symbol: symbol, colorHex: hex, sortOrder: nextSortOrder))
        }
        if let error = modelContext.saveReporting("the category") {
            modelContext.rollback()
            Haptics.warning()
            notice = DataNotice(title: String(localized: "Couldn't save"), message: Text(error.localizedDescription))
            return
        }
        didSave = true
        Haptics.success()
        dismiss()
    }
}

#if DEBUG
#Preview {
    NavigationStack {
        CustomCategoriesView()
    }
    .modelContainer(PreviewContainer.shared)
}
#endif
