import Foundation
import SwiftData

/// One CSV row that survived validation, ready to become an `Expense`.
struct ImportedExpense: Equatable {
    var name: String
    var amount: Decimal
    var currencyCode: String
    var category: ExpenseCategory
    /// A category of the user's own whose name the category column held.
    var customCategoryID: UUID?
    var cadence: Cadence
    var dueDay: Int?
    var isActive: Bool
    var notes: String?
    var createdAt: Date?
    /// When a one-time expense hits (falls back to `createdAt` on commit),
    /// or a known charge date a recurring expense's schedule steps from.
    var chargeDate: Date?
    /// "#RRGGBB" from a color column, already validated.
    var colorHex: String?
}

struct CSVImportPreview: Equatable {
    struct SkippedRow: Equatable {
        let line: Int
        let reason: String
    }

    var expenses: [ImportedExpense]
    var skipped: [SkippedRow]
    /// Rows matching an expense already in the store (same name, amount and cadence).
    var duplicates: Int
    var hadHeader: Bool
}

enum CSVImportError: LocalizedError, Equatable {
    case empty
    case noUsableColumns

    var errorDescription: String? {
        switch self {
        case .empty: String(localized: "The file has no rows.")
        case .noUsableColumns: String(localized: "Couldn't find a name and an amount column. The first row should name the columns, or each row should start with a name and an amount.")
        }
    }
}

/// Reads Monthlio's own CSV export and, best effort, exports from other
/// trackers. Column names are matched loosely; values like "$1,850.00",
/// "annual" or "Streaming" are normalized. Unknown categories become Other.
enum CSVImporter {
    /// The columns the importer fills; the header names each one goes by
    /// are in CSVAliases.swift.
    enum Column: CaseIterable {
        case name, amount, currency, cadence, category, dueDay, active, notes, created, chargeDate, color
    }

    // MARK: Preview

    /// `categories` are the user's own: a category cell naming one of
    /// them (as Monthlio's own export writes) is matched before the
    /// built-in names and aliases.
    static func preview(_ text: String, baseCurrency: String, existing: [Expense] = [], categories: [CategoryCatalog.Entry] = []) throws -> CSVImportPreview {
        let customByName = Dictionary(categories.map { (normalize($0.name), $0.id) }, uniquingKeysWith: { first, _ in first })
        let rows = CSVParser.parseRows(text, delimiter: CSVParser.sniffDelimiter(text)).filter { row in row.fields.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
        guard !rows.isEmpty else { throw CSVImportError.empty }

        let columns = detectColumns(in: rows[0].fields)
        let hadHeader = columns != nil
        let mapping = columns ?? [.name: 0, .amount: 1]
        guard mapping[.name] != nil, let amountIndex = mapping[.amount] else { throw CSVImportError.noUsableColumns }
        let style = amountStyle(of: rows.map(\.fields), amountIndex: amountIndex, skippingHeader: hadHeader)
        if !hadHeader, rows[0].fields.count < 2 || parseAmount(rows[0].fields[1], style: style).amount == nil {
            throw CSVImportError.noUsableColumns
        }

        // Grows with every accepted row, so a file that repeats a row (or a
        // file concatenated with itself) imports it once.
        var existingKeys = Set(existing.map { duplicateKey(name: $0.name, amount: $0.amount, cadence: $0.cadence) })
        var expenses: [ImportedExpense] = []
        var skipped: [CSVImportPreview.SkippedRow] = []
        var duplicates = 0

        for (offset, parsed) in rows.enumerated() where hadHeader ? offset > 0 : true {
            let row = parsed.fields
            // The line the file shows, not the row's place among the kept ones.
            let line = parsed.line
            func cell(_ column: Column) -> String? {
                guard let index = mapping[column], index < row.count else { return nil }
                let value = unescapeFormula(row[index].trimmingCharacters(in: .whitespacesAndNewlines))
                return value.isEmpty ? nil : value
            }

            let name = MoneyLimits.clampedName(cell(.name) ?? "")
            guard !name.isEmpty else {
                skipped.append(.init(line: line, reason: String(localized: "No name")))
                continue
            }
            let parsedAmount = parseAmount(cell(.amount) ?? "", style: style)
            guard let amount = parsedAmount.amount, MoneyLimits.isValidAmount(amount) else {
                skipped.append(.init(line: line, reason: String(localized: "No usable amount")))
                continue
            }

            var currency = cell(.currency).flatMap(parseCurrency) ?? parsedAmount.currency ?? baseCurrency
            var cadence = cell(.cadence).flatMap(parseCadence)
            let customCategoryID = cell(.category).flatMap { customByName[normalize($0)] }
            var category = customCategoryID == nil ? cell(.category).flatMap(parseCategory) : nil
            var dueDay = cell(.dueDay).flatMap(parseDueDay)
            // "Next payment 2026-10-15" is a full date: it anchors a recurring
            // schedule and is the charge date of a one-time expense.
            let dueDate = cell(.dueDay).flatMap(parseDate)

            if !hadHeader {
                // Headerless files: classify whatever follows name and amount.
                for extra in row.dropFirst(2).map({ $0.trimmingCharacters(in: .whitespaces) }) where !extra.isEmpty {
                    if currency == baseCurrency, let code = parseCurrency(extra) { currency = code }
                    else if cadence == nil, let value = parseCadence(extra) { cadence = value }
                    else if category == nil, let value = parseCategory(extra) { category = value }
                    else if dueDay == nil, let value = parseDueDay(extra) { dueDay = value }
                }
            }

            let resolvedCadence = cadence ?? .monthly
            if !existingKeys.insert(duplicateKey(name: name, amount: amount, cadence: resolvedCadence)).inserted {
                duplicates += 1
                continue
            }

            let chargeDate = (cell(.chargeDate).flatMap(parseDate) ?? dueDate).map { ChargeDay.stored($0) }
            // "Due day 5" beside "Charge date 2026-12-20": the full date is
            // the more exact of the two, and a monthly schedule stepping on
            // the 5th from a first payment on the 20th would be two
            // schedules at once.
            if resolvedCadence == .monthly, dueDay != nil, let chargeDate {
                dueDay = Calendar.gregorianLocal.component(.day, from: ChargeDay.local(chargeDate))
            }

            expenses.append(ImportedExpense(
                name: name,
                amount: amount,
                currencyCode: currency,
                category: category ?? .other,
                customCategoryID: customCategoryID,
                cadence: resolvedCadence,
                dueDay: resolvedCadence == .oneTime ? nil : dueDay,
                isActive: cell(.active).flatMap(parseActive) ?? true,
                notes: cell(.notes).map(MoneyLimits.clampedNotes).flatMap { $0.isEmpty ? nil : $0 },
                createdAt: cell(.created).flatMap(parseDate),
                chargeDate: chargeDate,
                colorHex: ExpenseColor.canonicalHex(cell(.color))
            ))
        }

        return CSVImportPreview(expenses: expenses, skipped: skipped, duplicates: duplicates, hadHeader: hadHeader)
    }

    @MainActor
    @discardableResult
    static func commit(_ preview: CSVImportPreview, into context: ModelContext) throws -> Int {
        for item in preview.expenses {
            context.insert(Expense(
                name: item.name,
                amount: item.amount,
                currencyCode: item.currencyCode,
                category: item.category,
                cadence: item.cadence,
                dueDay: item.dueDay,
                chargeDate: item.cadence == .oneTime ? (item.chargeDate ?? ChargeDay.stored(item.createdAt ?? .now)) : item.chargeDate,
                isActive: item.isActive,
                notes: item.notes,
                createdAt: item.createdAt ?? .now,
                colorHex: item.colorHex,
                customCategoryID: item.customCategoryID
            ))
        }
        try context.save()
        return preview.expenses.count
    }

    // MARK: Reading the file

    /// The file's text. Excel's "Unicode Text" export is UTF-16 with a
    /// byte-order mark, which failed UTF-8 and was then read as Latin-1
    /// into junk headers, so a good file was refused as having no usable
    /// columns. The mark decides; without one, UTF-8, then Latin-1, which
    /// reads any bytes.
    static func text(from data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) { return String(data: data.dropFirst(2), encoding: .utf16LittleEndian) }
        if data.starts(with: [0xFE, 0xFF]) { return String(data: data.dropFirst(2), encoding: .utf16BigEndian) }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    // MARK: Column detection

    /// Column indexes if `row` looks like a header, nil if it looks like data.
    static func detectColumns(in row: [String]) -> [Column: Int]? {
        var mapping: [Column: Int] = [:]
        for (index, raw) in row.enumerated() {
            let cell = normalize(raw)
            guard !cell.isEmpty else { continue }
            for column in Column.allCases where mapping[column] == nil && column.aliases.contains(cell) {
                mapping[column] = index
                break
            }
        }
        // Monthlio's export has a "Base Currency" column after "Currency";
        // exact alias matching keeps them apart.
        guard mapping[.name] != nil || mapping[.amount] != nil else { return nil }
        // One matching cell beside a number is a data row whose name happens
        // to be an alias ("Service,12.99,monthly"), not a header.
        if mapping.count == 1, row.dropFirst().contains(where: { parseAmount($0).amount != nil }) { return nil }
        return mapping
    }

    // MARK: Value parsing

    /// Reverses `CSVExporter.escape`: a leading apostrophe that was added to
    /// stop spreadsheets treating the cell as a formula is dropped again.
    static func unescapeFormula(_ value: String) -> String {
        guard value.hasPrefix("'"), value.count > 1 else { return value }
        let next = value[value.index(after: value.startIndex)]
        return "=+-@\t\r".contains(next) ? String(value.dropFirst()) : value
    }

    /// Lowercased, punctuation stripped, whitespace collapsed.
    static func normalize(_ raw: String) -> String {
        let lowered = raw.lowercased()
        let scalars = lowered.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) { return Character(scalar) }
            return " "
        }
        return String(scalars).split(separator: " ").joined(separator: " ")
    }

    private static let symbolCurrencies: [(Character, String)] = [
        ("€", "EUR"), ("£", "GBP"), ("¥", "JPY"), ("₹", "INR"), ("₩", "KRW"), ("₺", "TRY"),
        ("₪", "ILS"), ("₱", "PHP"), ("₫", "VND"), ("₦", "NGN"), ("₽", "RUB"), ("₴", "UAH"),
    ]

    /// How a file writes its decimals. A single dot followed by three digits
    /// ("1.850") is a decimal in a dot-decimal file and a thousands
    /// separator in a comma-decimal one.
    enum AmountStyle {
        case dotDecimal
        case commaDecimal
    }

    /// Comma-decimal when some amount looks like "49,90" and none like
    /// "49.90"; dot-decimal otherwise, which keeps today's reading for files
    /// that give no evidence either way.
    static func amountStyle(of rows: [[String]], amountIndex: Int, skippingHeader: Bool) -> AmountStyle {
        var commaDecimals = false
        var dotDecimals = false
        for (offset, row) in rows.enumerated() where (!skippingHeader || offset > 0) && amountIndex < row.count {
            let cell = row[amountIndex]
            if cell.range(of: #",\d{1,2}$"#, options: .regularExpression) != nil { commaDecimals = true }
            if cell.range(of: #"\.\d{1,2}$"#, options: .regularExpression) != nil { dotDecimals = true }
        }
        return commaDecimals && !dotDecimals ? .commaDecimal : .dotDecimal
    }

    /// Reads "1,850.00", "$15.49", "1.234,56", "12,5", "1.234.567", "'-12.50"
    /// (our own CSV escape). Negative (a minus of either kind, or accounting
    /// parentheses), scientific and non-numeric values come back nil.
    static func parseAmount(_ raw: String, style: AmountStyle = .dotDecimal) -> (amount: Decimal?, currency: String?) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("'") { text.removeFirst() }
        let currency = symbolCurrencies.first { text.contains($0.0) }?.1
        // "1.5e3" is not a price; stripping the letter would read it as 1.53.
        if text.range(of: #"[0-9][eE][+-]?[0-9]"#, options: .regularExpression) != nil { return (nil, currency) }
        // "−12.50" (Numbers and Excel write U+2212 in several locales) and
        // "(12.50)" are money owed back, refused like "-12.50"; the filter
        // below would have kept only the digits and read a charge.
        if text.contains("\u{2212}") || (text.hasPrefix("(") && text.hasSuffix(")")) { return (nil, currency) }
        var digits = String(text.filter { "0123456789.,-".contains($0) })
        guard !digits.isEmpty, !digits.contains("-") else { return (nil, currency) }

        let dots = digits.filter { $0 == "." }.count
        let commas = digits.filter { $0 == "," }.count
        if let lastDot = digits.lastIndex(of: "."), let lastComma = digits.lastIndex(of: ",") {
            if lastDot > lastComma {
                digits.removeAll { $0 == "," }
            } else {
                digits.removeAll { $0 == "." }
                digits = digits.replacingOccurrences(of: ",", with: ".")
            }
        } else if commas > 0 {
            let parts = digits.split(separator: ",", omittingEmptySubsequences: false)
            // One comma is the decimal separator in a comma-decimal file
            // whatever follows it ("4,005" is a KWD price there, where
            // thousands take a dot), and in any file when one or two digits
            // follow ("12,5"); otherwise commas group thousands.
            if parts.count == 2, style == .commaDecimal || (1...2).contains(parts[1].count) {
                digits = digits.replacingOccurrences(of: ",", with: ".")
            } else {
                digits.removeAll { $0 == "," }
            }
        } else if dots > 1 {
            // "1.234.567": dots can only be thousands separators.
            digits.removeAll { $0 == "." }
        } else if dots == 1, style == .commaDecimal, let dot = digits.firstIndex(of: "."), digits.distance(from: digits.index(after: dot), to: digits.endIndex) == 3 {
            // A comma-decimal file uses the dot for thousands: "1.850" is 1850.
            digits.removeAll { $0 == "." }
        }
        guard let value = Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX")), value.isFinite else { return (nil, currency) }
        return (value, currency)
    }

    static func parseCurrency(_ raw: String) -> String? {
        let code = raw.trimmingCharacters(in: .whitespaces).uppercased()
        guard code.count == 3, code.allSatisfy({ $0.isLetter && $0.isASCII }), Locale.commonISOCurrencyCodes.contains(code) else { return nil }
        return code
    }

    static func parseCadence(_ raw: String) -> Cadence? {
        let text = normalize(raw)
        guard !text.isEmpty else { return nil }
        if text.contains("one time") || text.contains("onetime") || text.contains("once") || text == "single" || text == "1x" { return .oneTime }
        if text.contains("biweek") || text.contains("bi week") || text.contains("fortnight") || text.contains("2 week") || text.contains("two week") || text == "2wk" || text.contains("every other week") { return .biweekly }
        if text.contains("week") || text == "wk" || text == "w" { return .weekly }
        if text.contains("quarter") || text == "qtr" || text == "q" || text.contains("3 month") || text.contains("three month") { return .quarterly }
        if text.contains("year") || text.contains("annual") || text == "yr" || text == "y" || text.contains("12 month") { return .yearly }
        if text.contains("month") || text == "mo" || text == "m" { return .monthly }
        return nil
    }

    static func parseCategory(_ raw: String) -> ExpenseCategory? {
        let text = normalize(raw)
        guard !text.isEmpty else { return nil }
        if let exact = ExpenseCategory.allCases.first(where: { $0.rawValue == text || normalize($0.title) == text }) { return exact }
        let words = text.split(separator: " ").map(String.init)
        for (category, aliases) in categoryAliases {
            for alias in aliases {
                let matches = alias.hasSuffix("*")
                    ? words.contains { $0.hasPrefix(alias.dropLast()) }
                    : words.contains(alias)
                if matches { return category }
            }
        }
        return nil
    }

    static func parseDueDay(_ raw: String) -> Int? {
        if let date = parseDate(raw) {
            return Calendar.gregorianLocal.component(.day, from: date)
        }
        let digits = raw.filter(\.isNumber)
        guard let day = Int(digits), (1...31).contains(day) else { return nil }
        return day
    }

    static func parseActive(_ raw: String) -> Bool? {
        switch normalize(raw) {
        case "true", "yes", "y", "1", "active", "on", "enabled": true
        case "false", "no", "n", "0", "inactive", "cancelled", "canceled", "paused", "off", "disabled": false
        default: nil
        }
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func parseDate(_ raw: String) -> Date? {
        let text = raw.trimmingCharacters(in: .whitespaces)
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text) { return date }
        if let date = try? Date.ISO8601FormatStyle().parse(text) { return date }
        // A bare day is read at local noon, the day it names here; a charge
        // date is then stored as a civil day (`ChargeDay`) by `preview`.
        return dayFormatter.date(from: text).map(Calendar.gregorianLocal.noon)
    }

    static func duplicateKey(name: String, amount: Decimal, cadence: Cadence) -> String {
        "\(normalize(name))|\(amount)|\(cadence.rawValue)"
    }
}
