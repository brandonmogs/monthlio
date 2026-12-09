import Foundation

// The words the importer recognizes, kept apart from the parsing so that
// supporting another tracker's export is a change to a list, not to code.

extension CSVImporter.Column {
    /// Header names this column goes by, lowercased; matched loosely by
    /// `CSVImporter.preview`.
    var aliases: [String] {
        switch self {
        case .name: ["name", "title", "description", "merchant", "service", "expense", "item", "payee", "subscription"]
        case .amount: ["amount", "price", "cost", "value", "total", "payment"]
        case .currency: ["currency", "currency code", "ccy"]
        case .cadence: ["cadence", "frequency", "billing", "billing cycle", "billing period", "period", "interval", "repeats", "recurrence", "cycle", "plan"]
        case .category: ["category", "type", "group", "kind"]
        case .dueDay: ["due day", "dueday", "due", "day", "billing day", "due date", "day of month", "next payment", "next charge"]
        case .active: ["active", "enabled", "status", "is active"]
        case .notes: ["notes", "note", "memo", "comment", "comments"]
        case .created: ["created", "created at", "date added", "added", "start date", "first payment"]
        case .chargeDate: ["charge date", "chargedate", "charged on", "date charged", "one time date", "payment date"]
        case .color: ["color", "colour", "hex", "color hex"]
        }
    }
}

extension CSVImporter {
    /// Whole-word aliases, checked in order so "car insurance" is insurance
    /// and "credit card" is debt. A trailing `*` matches a word prefix.
    static let categoryAliases: [(ExpenseCategory, [String])] = [
        (.insurance, ["insur*"]),
        (.loan, ["loan", "loans", "financ*"]),
        (.phone, ["phone*", "mobile", "cell", "cellphone", "cellular", "telephone"]),
        (.kids, ["kid", "kids", "child", "children", "childcare", "daycare", "nanny", "baby"]),
        (.pets, ["pet", "pets", "dog", "cat", "vet", "veterinary"]),
        (.school, ["school", "education", "tuition", "college", "university", "course", "courses"]),
        (.health, ["health", "healthcare", "medical", "gym", "fitness", "doctor", "dental", "dentist", "pharmacy", "wellness", "therapy"]),
        (.utilities, ["utilit*", "electric*", "power", "gas", "water", "internet", "wifi", "broadband", "trash", "sewer", "heating"]),
        (.housing, ["housing", "rent", "mortgage", "home", "house", "apartment", "hoa", "lease"]),
        (.food, ["food", "grocer*", "dining", "restaurant*", "meal", "meals", "coffee", "takeout", "delivery"]),
        (.transport, ["transport*", "transit", "car", "fuel", "petrol", "gasoline", "commute", "parking", "auto", "vehicle", "train", "bus", "taxi"]),
        (.subscriptions, ["subscri*", "streaming", "software", "saas", "membership*", "apps", "cloud", "music", "video", "news", "magazine*"]),
        (.debt, ["debt", "credit", "card"]),
        (.entertainment, ["entertain*", "game", "games", "gaming", "movie", "movies", "fun", "hobby", "hobbies", "concert*", "sport", "sports", "tickets"]),
        (.shopping, ["shopping", "clothes", "clothing", "shop", "retail"]),
    ]
}
