import SwiftUI

/// Which category an expense counts under: one of the sixteen built in, or
/// one of the user's own (`CustomCategory`) by its id. Everything that
/// groups, selects or budgets by category is keyed by this, so a custom
/// category is a first-class slice of the donut and section of the list.
enum CategoryKey: Hashable, Sendable {
    case builtIn(ExpenseCategory)
    case custom(UUID)

    /// "housing", or "custom:<uuid>": what a list section and a budget row
    /// (`CategoryBudget.categoryRaw`) are keyed by.
    var rawValue: String {
        switch self {
        case .builtIn(let category): category.rawValue
        case .custom(let id): "custom:" + id.uuidString
        }
    }

    init?(rawValue: String) {
        if let category = ExpenseCategory(rawValue: rawValue) {
            self = .builtIn(category)
        } else if rawValue.hasPrefix("custom:"), let id = UUID(uuidString: String(rawValue.dropFirst("custom:".count))) {
            self = .custom(id)
        } else {
            return nil
        }
    }

    var builtIn: ExpenseCategory? {
        if case .builtIn(let category) = self { return category }
        return nil
    }

    var customID: UUID? {
        if case .custom(let id) = self { return id }
        return nil
    }
}

/// What a category looks like wherever it is drawn: the built-in's title,
/// symbol and colour, or the custom row's.
struct CategoryDisplay: Hashable, Identifiable, Sendable {
    let key: CategoryKey
    let title: String
    let symbol: String
    let color: Color

    var id: CategoryKey { key }

    init(key: CategoryKey, title: String, symbol: String, color: Color) {
        self.key = key
        self.title = title
        self.symbol = symbol
        self.color = color
    }

    init(_ category: ExpenseCategory) {
        self.init(key: .builtIn(category), title: category.title, symbol: category.symbol, color: category.color)
    }
}

/// The user's own categories as plain values, built from the rows by
/// `RootTabView` and handed down the environment: the calculator, the
/// rows, the pickers and the widget writer resolve an expense's category
/// through it. An expense whose custom category is gone (deleted on
/// another device, a backup restored where it never existed) resolves to
/// the built-in category it keeps underneath, so nothing is ever lost.
struct CategoryCatalog: Equatable, Sendable {
    struct Entry: Hashable, Identifiable, Sendable {
        let id: UUID
        let name: String
        let symbol: String
        let colorHex: String
        let sortOrder: Int

        var display: CategoryDisplay {
            CategoryDisplay(key: .custom(id), title: name, symbol: symbol, color: Color(hex: colorHex) ?? .gray)
        }
    }

    private let entries: [UUID: Entry]
    /// The user's order, then by name.
    let ordered: [Entry]

    init(entries: [Entry] = []) {
        var byID: [UUID: Entry] = [:]
        for entry in entries where byID[entry.id] == nil { byID[entry.id] = entry }
        self.entries = byID
        ordered = byID.values.sorted {
            if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    init(_ categories: [CustomCategory]) {
        // `CustomCategory.all` would sort too; the rows come in query order.
        self.init(entries: categories.map { Entry(id: $0.id, name: $0.name, symbol: $0.symbol, colorHex: $0.colorHex, sortOrder: $0.sortOrder) })
    }

    /// No categories of the user's own: the sixteen built in.
    static let builtIn = CategoryCatalog()

    var isEmpty: Bool { entries.isEmpty }

    func contains(_ id: UUID) -> Bool { entries[id] != nil }

    func entry(for id: UUID) -> Entry? { entries[id] }

    /// The custom categories, in order, as they are drawn.
    var customDisplays: [CategoryDisplay] { ordered.map(\.display) }

    /// Every category a picker offers: the user's own first, then the built in.
    var allDisplays: [CategoryDisplay] { customDisplays + ExpenseCategory.allCases.map(CategoryDisplay.init) }

    /// The category an expense counts under: its custom one while that
    /// exists, else the built-in one underneath.
    func key<E: ExpenseCosting>(for expense: E) -> CategoryKey {
        if let id = expense.customCategoryID, contains(id) { return .custom(id) }
        return .builtIn(expense.category)
    }

    func display(for key: CategoryKey) -> CategoryDisplay {
        switch key {
        case .builtIn(let category): CategoryDisplay(category)
        case .custom(let id): entries[id]?.display ?? CategoryDisplay(.other)
        }
    }

    func display<E: ExpenseCosting>(for expense: E) -> CategoryDisplay {
        display(for: key(for: expense))
    }

    /// The tile colour of an expense: its own custom colour, else its
    /// category's, custom or built in.
    func color(of expense: Expense) -> Color {
        expense.colorHex.flatMap { Color(hex: $0) } ?? display(for: expense).color
    }

    /// The custom category's own colour and symbol for a row that has one,
    /// for the widget snapshot, which can't read the rows.
    func customStyle<E: ExpenseCosting>(for expense: E) -> (symbol: String, colorHex: String)? {
        guard let id = expense.customCategoryID, let entry = entries[id] else { return nil }
        return (entry.symbol, entry.colorHex)
    }
}

private struct CategoryCatalogKey: EnvironmentKey {
    static let defaultValue = CategoryCatalog.builtIn
}

extension EnvironmentValues {
    /// The user's custom categories, set once on the root and read by
    /// every row and picker.
    var categoryCatalog: CategoryCatalog {
        get { self[CategoryCatalogKey.self] }
        set { self[CategoryCatalogKey.self] = newValue }
    }
}
