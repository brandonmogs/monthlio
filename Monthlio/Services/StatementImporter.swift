import Foundation
import SwiftData

/// "Find recurring charges": a bank or card statement export, one row per
/// transaction with a date, a description and an amount, grouped by
/// merchant and sifted for the ones that come back at a steady interval.
/// Each candidate is offered with a tick; the ticked ones become expenses
/// with the cadence, the latest amount and the schedule the statement
/// showed. Credits, refunds and one-off purchases fall out on the way.
enum StatementImporter {
    struct Transaction: Equatable {
        let date: Date
        let description: String
        let amount: Decimal
        let currencyCode: String
    }

    struct Candidate: Identifiable, Equatable {
        /// The merchant key with the currency, unique within a preview.
        let id: String
        var name: String
        let cadence: Cadence
        /// The latest charge: a price rise shows up as the current price.
        let amount: Decimal
        let currencyCode: String
        /// Oldest first.
        let dates: [Date]
        /// Monthly: the day of the month the charges land on.
        let dueDay: Int?
        /// Every other cadence: the latest charge, the day the schedule steps from.
        let chargeDate: Date?
        let category: ExpenseCategory
        /// More than two different amounts: a bill that varies, not a plan
        /// with a price rise.
        let amountVaries: Bool
        /// An expense with this name, amount and cadence is already in the store.
        let alreadyTracked: Bool
        var isSelected: Bool

        var count: Int { dates.count }
        var lastDate: Date { dates.last ?? .distantPast }
    }

    struct Preview: Identifiable, Equatable {
        let id = UUID()
        var candidates: [Candidate]
        /// Charges read from the file.
        let transactions: Int
        /// Rows without a usable date or amount, and credits.
        let skipped: Int
        /// Distinct merchants among the charges.
        let merchants: Int

        var selected: [Candidate] { candidates.filter(\.isSelected) }
    }

    enum Column: CaseIterable {
        case date, description, amount, debit, credit

        var aliases: [String] {
            switch self {
            case .date: ["date", "transaction date", "posted date", "posting date", "post date", "booking date", "value date", "trans date", "datum", "fecha", "data"]
            case .description: ["description", "merchant", "payee", "name", "narrative", "details", "memo", "transaction", "transaction description", "reference", "beschreibung", "concepto", "descrizione", "libelle"]
            case .amount: ["amount", "transaction amount", "value", "betrag", "importe", "importo", "montant", "sum", "total"]
            case .debit: ["debit", "debits", "withdrawal", "withdrawals", "money out", "paid out", "out", "charge", "charges", "spent"]
            case .credit: ["credit", "credits", "deposit", "deposits", "money in", "paid in", "in", "received"]
            }
        }
    }

    enum Error: LocalizedError, Equatable {
        case empty
        case noUsableColumns

        var errorDescription: String? {
            switch self {
            case .empty: String(localized: "The file has no rows.")
            case .noUsableColumns: String(localized: "Couldn't find a date, a description and an amount column. A statement export names them in its first row.")
            }
        }
    }

    /// Fewest charges that make a pattern: three for the short cadences,
    /// two for the long ones, where a statement rarely holds three.
    static func minimumCount(for cadence: Cadence) -> Int {
        switch cadence {
        case .weekly, .biweekly, .monthly: 3
        case .quarterly, .yearly: 2
        case .oneTime: .max
        }
    }

    // MARK: Preview

    static func preview(_ text: String, baseCurrency: String, existing: [Expense] = [], calendar: Calendar = .gregorianLocal) throws -> Preview {
        let rows = CSVParser.parseRows(text, delimiter: CSVParser.sniffDelimiter(text)).filter { row in row.fields.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
        guard let header = rows.first else { throw Error.empty }
        guard let columns = detectColumns(in: header.fields) else { throw Error.noUsableColumns }
        let (transactions, skipped) = transactions(from: rows.dropFirst().map(\.fields), columns: columns, baseCurrency: baseCurrency, calendar: calendar)
        let candidates = candidates(from: transactions, existing: existing, calendar: calendar)
        let merchants = Set(transactions.map { merchantKey($0.description) }).count
        return Preview(candidates: candidates, transactions: transactions.count, skipped: skipped, merchants: merchants)
    }

    /// Column indexes when `row` is a statement header: a date, a
    /// description and an amount or a debit column.
    static func detectColumns(in row: [String]) -> [Column: Int]? {
        var mapping: [Column: Int] = [:]
        for (index, raw) in row.enumerated() {
            let cell = CSVImporter.normalize(raw)
            guard !cell.isEmpty else { continue }
            for column in Column.allCases where mapping[column] == nil && column.aliases.contains(cell) {
                mapping[column] = index
                break
            }
        }
        guard mapping[.date] != nil, mapping[.description] != nil, mapping[.amount] != nil || mapping[.debit] != nil else { return nil }
        return mapping
    }

    /// The charges in the rows: a debit column's values as they are, or an
    /// amount column's rows of the sign most rows have, since a bank
    /// writes charges negative and a card writes them positive, and the
    /// other sign is money coming back. Returns the charges and how many
    /// rows were skipped.
    static func transactions(from rows: [[String]], columns: [Column: Int], baseCurrency: String, calendar: Calendar = .gregorianLocal) -> ([Transaction], Int) {
        let dayFirst = datesAreDayFirst(rows.compactMap { cell(.date, in: $0, columns: columns) })
        let amountIndex = columns[.amount] ?? columns[.debit] ?? 0
        let style = CSVImporter.amountStyle(of: rows, amountIndex: amountIndex, skippingHeader: false)
        struct Read {
            let transaction: Transaction
            let negative: Bool
        }
        var reads: [Read] = []
        var skipped = 0
        for row in rows {
            guard let dateText = cell(.date, in: row, columns: columns), let date = parseDate(dateText, dayFirst: dayFirst, calendar: calendar),
                  let description = cell(.description, in: row, columns: columns) else {
                skipped += 1
                continue
            }
            let signed: (amount: Decimal, currency: String?, negative: Bool)?
            if let debitIndex = columns[.debit], columns[.amount] == nil {
                // A debit column: every value is a charge; a filled credit
                // column with an empty debit is money in.
                if let text = row.indices.contains(debitIndex) ? row[debitIndex] : nil, let parsed = parseSignedAmount(text, style: style) {
                    signed = (parsed.amount, parsed.currency, false)
                } else {
                    signed = nil
                }
            } else if let text = cell(.amount, in: row, columns: columns) {
                signed = parseSignedAmount(text, style: style)
            } else {
                signed = nil
            }
            guard let signed, signed.amount > 0, MoneyLimits.isValidAmount(signed.amount) else {
                skipped += 1
                continue
            }
            reads.append(Read(transaction: Transaction(date: calendar.startOfDay(for: date), description: description, amount: signed.amount, currencyCode: signed.currency ?? baseCurrency), negative: signed.negative))
        }
        let negatives = reads.filter(\.negative).count
        let positives = reads.count - negatives
        // Both signs: the charges are the many, the credits the few.
        let chargesAreNegative = negatives > 0 && positives > 0 ? negatives >= positives : negatives > 0
        let charges = reads.filter { negatives == 0 || positives == 0 || $0.negative == chargesAreNegative }
        return (charges.map(\.transaction), skipped + reads.count - charges.count)
    }

    private static func cell(_ column: Column, in row: [String], columns: [Column: Int]) -> String? {
        guard let index = columns[column], index < row.count else { return nil }
        let value = row[index].trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    /// "-12.50", "−12.50", "(12.50)", "12.50-" and "12.50 DR" are negative;
    /// the amount itself is read as `CSVImporter.parseAmount` reads it.
    static func parseSignedAmount(_ raw: String, style: CSVImporter.AmountStyle = .dotDecimal) -> (amount: Decimal, currency: String?, negative: Bool)? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var negative = false
        if text.hasPrefix("(") && text.hasSuffix(")") {
            negative = true
            text = String(text.dropFirst().dropLast())
        }
        for marker in ["DR", "dr", "Dr"] where text.hasSuffix(" " + marker) {
            negative = true
            text = String(text.dropLast(marker.count + 1))
        }
        for marker in ["CR", "cr", "Cr"] where text.hasSuffix(" " + marker) {
            text = String(text.dropLast(marker.count + 1))
        }
        if text.hasSuffix("-") {
            negative = true
            text = String(text.dropLast())
        }
        let signs: Set<Character> = ["-", "\u{2212}"]
        // The sign may sit before or after a currency symbol: "-$12.50", "$-12.50".
        var scalars = Array(text)
        if let sign = scalars.prefix(3).firstIndex(where: { signs.contains($0) }), scalars[..<sign].allSatisfy({ !$0.isNumber }) {
            negative = true
            scalars.remove(at: sign)
        }
        if scalars.contains(where: { signs.contains($0) }) { return nil }
        let parsed = CSVImporter.parseAmount(String(scalars), style: style)
        guard let amount = parsed.amount else { return nil }
        return (amount, parsed.currency, negative)
    }

    /// Whether slashed and dotted dates put the day first: any first
    /// component over twelve says so, any second component over twelve
    /// says the month comes first; without evidence, the month first.
    static func datesAreDayFirst(_ texts: [String]) -> Bool {
        for text in texts {
            let parts = text.split(whereSeparator: { "/.-".contains($0) }).compactMap { Int($0) }
            guard parts.count == 3, parts[0] <= 31, parts[1] <= 31 else { continue }
            if parts[0] > 12 { return true }
            if parts[1] > 12 { return false }
        }
        return false
    }

    private static let formats = ["yyyy-MM-dd", "yyyy/MM/dd", "MMM d, yyyy", "MMMM d, yyyy", "d MMM yyyy", "d MMMM yyyy", "MMM d yyyy", "yyyyMMdd"]

    /// A statement's date in its many spellings, at local noon of the day
    /// it names.
    static func parseDate(_ raw: String, dayFirst: Bool, calendar: Calendar = .gregorianLocal) -> Date? {
        let text = raw.trimmingCharacters(in: .whitespaces)
        if let date = CSVImporter.parseDate(text) { return calendar.noon(of: date) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        let slashed = dayFirst ? ["dd/MM/yyyy", "d/M/yyyy", "dd.MM.yyyy", "d.M.yyyy", "dd-MM-yyyy", "dd/MM/yy"] : ["MM/dd/yyyy", "M/d/yyyy", "MM.dd.yyyy", "M.d.yyyy", "MM-dd-yyyy", "MM/dd/yy"]
        for format in slashed + formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return calendar.noon(of: date) }
        }
        return nil
    }

    // MARK: Merchants

    /// Words a statement adds around a merchant's name.
    private static let noise: Set<String> = [
        "pos", "card", "purchase", "debit", "credit", "visa", "mastercard", "mc", "amex", "payment", "online", "recurring", "ref",
        "txn", "trans", "auth", "pending", "paypal", "sq", "sp", "tst", "www", "com", "inc", "llc", "ltd", "co", "the", "direct", "dd",
        "sepa", "lastschrift", "cardholder", "contactless", "chip", "pin", "international", "intl", "usd", "eur", "gbp", "us", "ca", "uk", "de",
    ]

    /// The merchant's name as the row wrote it, with the bank's additions
    /// taken off: "PAYPAL *SPOTIFY" is Spotify, "STARBUCKS #1234 SEATTLE
    /// WA" is Starbucks, and a name shouted in capitals is spoken.
    static func displayName(_ description: String) -> String {
        var text = description
        if let star = text.lastIndex(of: "*") { text = String(text[text.index(after: star)...]) }
        if let hash = text.range(of: " #") { text = String(text[..<hash.lowerBound]) }
        let words = text.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "|" }).map(String.init)
            .filter { word in
                let digits = word.filter(\.isNumber).count
                return digits < 3 && !noise.contains(CSVImporter.normalize(word)) && !word.allSatisfy { !$0.isLetter && !$0.isNumber }
            }
        let kept = Array(words.prefix(3))
        let name = kept.joined(separator: " ")
        // "NETFLIX.COM" is Netflix.com: the first letter of each word, and
        // nothing after a dot or an apostrophe, which localizedCapitalized
        // would raise ("Netflix.Com", "Joe'S").
        let spoken = name == name.uppercased() && name.contains(where: \.isLetter)
            ? kept.map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }.joined(separator: " ")
            : name
        return MoneyLimits.clampedName(spoken.isEmpty ? description.trimmingCharacters(in: .whitespaces) : spoken)
    }

    /// What groups a merchant's rows: the first two words of the cleaned
    /// name, so "NETFLIX.COM 866-579-7172" and "Netflix.com" are one.
    static func merchantKey(_ description: String) -> String {
        let words = CSVImporter.normalize(displayName(description)).split(separator: " ").map(String.init)
            .filter { !noise.contains($0) && $0.filter(\.isNumber).count < 3 }
        return words.prefix(2).joined(separator: " ")
    }

    /// A merchant's charges, grouped and sifted: those with a steady
    /// interval become candidates, sorted by what they cost a month.
    static func candidates(from transactions: [Transaction], existing: [Expense] = [], calendar: Calendar = .gregorianLocal) -> [Candidate] {
        let groups = Dictionary(grouping: transactions) { merchantKey($0.description) + "|" + $0.currencyCode }
        let tracked = Set(existing.map { CSVImporter.duplicateKey(name: $0.name, amount: $0.amount, cadence: $0.cadence) })
        var candidates: [Candidate] = []
        for (key, rows) in groups where !key.hasPrefix("|") {
            let byDate = rows.sorted { $0.date < $1.date }
            var dates: [Date] = []
            for row in byDate where dates.last != row.date { dates.append(row.date) }
            guard let cadence = cadence(for: dates, calendar: calendar), let latest = byDate.last else { continue }
            // A plan has one price, or two across a rise; a bill has a new
            // figure every time.
            let varies = Set(rows.map(\.amount)).count > 2
            let name = displayName(latest.description)
            let isTracked = tracked.contains(CSVImporter.duplicateKey(name: name, amount: latest.amount, cadence: cadence))
            candidates.append(Candidate(
                id: key,
                name: name,
                cadence: cadence,
                amount: latest.amount,
                currencyCode: latest.currencyCode,
                dates: dates,
                dueDay: cadence == .monthly ? calendar.component(.day, from: latest.date) : nil,
                chargeDate: cadence == .monthly ? nil : ChargeDay.stored(latest.date, calendar: calendar),
                category: guessCategory(name),
                amountVaries: varies,
                alreadyTracked: isTracked,
                isSelected: !isTracked
            ))
        }
        return candidates.sorted { a, b in
            let left = a.cadence.monthlyEquivalent(of: a.amount)
            let right = b.cadence.monthlyEquivalent(of: b.amount)
            return left == right ? a.name < b.name : left > right
        }
    }

    /// The cadence the dates keep, if they keep one: the typical gap says
    /// which, and most gaps have to agree with it.
    static func cadence(for dates: [Date], calendar: Calendar = .gregorianLocal) -> Cadence? {
        guard dates.count >= 2 else { return nil }
        let gaps = zip(dates, dates.dropFirst()).compactMap { calendar.dateComponents([.day], from: $0, to: $1).day }
        guard !gaps.isEmpty else { return nil }
        let typical = gaps.sorted()[gaps.count / 2]
        let (cadence, tolerance): (Cadence, Int)
        switch typical {
        case 6...8: (cadence, tolerance) = (.weekly, 2)
        case 13...15: (cadence, tolerance) = (.biweekly, 2)
        case 27...32: (cadence, tolerance) = (.monthly, 5)
        case 84...98: (cadence, tolerance) = (.quarterly, 10)
        case 350...380: (cadence, tolerance) = (.yearly, 20)
        default: return nil
        }
        guard dates.count >= minimumCount(for: cadence) else { return nil }
        let agreeing = gaps.filter { abs($0 - typical) <= tolerance }.count
        return agreeing * 3 >= gaps.count * 2 ? cadence : nil
    }

    private static let merchantCategories: [(ExpenseCategory, [String])] = [
        (.subscriptions, ["netflix", "spotify", "hulu", "disney", "hbo", "max", "apple", "icloud", "youtube", "prime", "audible", "kindle", "patreon", "dropbox", "google", "microsoft", "adobe", "nytimes", "substack", "twitch", "paramount", "peacock", "crunchyroll", "nintendo", "playstation", "xbox", "steam"]),
        (.health, ["gym", "fitness", "planet", "peloton", "equinox", "yoga", "pharmacy", "cvs", "walgreens", "dental", "clinic", "doctor", "strava"]),
        (.phone, ["verizon", "t mobile", "tmobile", "at t", "att", "sprint", "vodafone", "o2", "ee", "three", "telekom", "orange", "mint mobile", "visible", "cricket"]),
        (.utilities, ["electric", "power", "energy", "water", "gas", "utility", "utilities", "comcast", "xfinity", "spectrum", "internet", "broadband", "fiber", "sewer", "trash", "waste"]),
        (.insurance, ["insurance", "geico", "allstate", "progressive", "state farm", "aetna", "cigna", "lemonade", "allianz", "axa"]),
        (.housing, ["rent", "mortgage", "hoa", "landlord", "property", "apartment", "lease"]),
        (.transport, ["uber", "lyft", "shell", "chevron", "exxon", "bp", "parking", "transit", "metro", "mta", "bart", "toll", "ezpass", "amtrak", "fuel", "petrol"]),
        (.food, ["grocery", "groceries", "market", "trader", "whole foods", "safeway", "kroger", "aldi", "lidl", "costco", "instacart", "hellofresh", "blue apron", "doordash", "grubhub", "deliveroo"]),
        (.debt, ["loan", "credit card payment", "capital one", "discover", "chase card", "amex payment", "klarna", "affirm", "afterpay"]),
        (.entertainment, ["cinema", "theater", "theatre", "amc", "regal", "concert", "ticketmaster", "museum"]),
        (.pets, ["chewy", "petco", "petsmart", "vet", "veterinary", "rover"]),
        (.kids, ["daycare", "childcare", "nursery", "tuition", "school"]),
    ]

    /// A category from the merchant's name: Monthlio's own aliases first,
    /// then the merchants a statement tends to carry; Other otherwise.
    static func guessCategory(_ name: String) -> ExpenseCategory {
        if let category = CSVImporter.parseCategory(name) { return category }
        let text = " " + CSVImporter.normalize(name) + " "
        for (category, merchants) in merchantCategories where merchants.contains(where: { text.contains(" \($0) ") }) {
            return category
        }
        return .other
    }

    // MARK: Commit

    /// The ticked candidates as expenses.
    @MainActor
    @discardableResult
    static func commit(_ candidates: [Candidate], into context: ModelContext) throws -> Int {
        for candidate in candidates where candidate.isSelected {
            context.insert(Expense(
                name: candidate.name,
                amount: candidate.amount,
                currencyCode: candidate.currencyCode,
                category: candidate.category,
                cadence: candidate.cadence,
                dueDay: candidate.dueDay,
                chargeDate: candidate.chargeDate,
                notes: String(AttributedString(localized: "From a statement: ^[\(candidate.count) charge](inflect: true), the last on \(candidate.lastDate.formatted(date: .abbreviated, time: .omitted)).").characters)
            ))
        }
        try context.save()
        return candidates.filter(\.isSelected).count
    }
}
