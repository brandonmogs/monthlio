import Foundation

/// What a `monthlio://` URL asks for: a tab, which the widgets link to, an
/// expense, which a tapped reminder links to, or the add form, which the
/// Control Center button opens. Pure, so the parsing is tested;
/// `RootTabView` does the opening.
enum DeepLink: Equatable {
    case tab(RootTabView.Tab)
    case expense(UUID)
    case add

    static let scheme = "monthlio"
    private static let expenseHost = "expense"
    private static let addHost = "add"

    /// `monthlio://add`: the Expenses tab with a new expense's form up.
    /// The widgets spell it in `WidgetLinks`.
    static let addURL = WidgetLinks.add

    init?(url: URL) {
        guard url.scheme == Self.scheme, let host = url.host() else { return nil }
        if host == Self.expenseHost {
            guard let id = UUID(uuidString: url.lastPathComponent) else { return nil }
            self = .expense(id)
        } else if host == Self.addHost {
            self = .add
        } else if host == "recurring" {
            // The tab's name since 1.7; its value, and older links, say subscriptions.
            self = .tab(.subscriptions)
        } else if let tab = RootTabView.Tab(rawValue: host) {
            self = .tab(tab)
        } else {
            return nil
        }
    }

    /// `monthlio://expense/<id>`: opens the expense's editor.
    static func url(for expenseID: UUID) -> URL {
        URL(string: "\(scheme)://\(expenseHost)/\(expenseID.uuidString)")!
    }

    /// `monthlio://upcoming` and the other tabs.
    static func url(for tab: RootTabView.Tab) -> URL {
        URL(string: "\(scheme)://\(tab.rawValue)")!
    }
}
