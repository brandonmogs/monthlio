import Foundation

/// Text in and out of a money field, for `CurrencyAmountField`. Reading is
/// lenient about what surrounds the number, so the field accepts what people
/// type ("1500", "1,500.5") as well as what it shows once editing ends
/// ("$1,500.50"), and strict about the separators themselves: Foundation's
/// lenient reader drops a separator it takes for grouping, so "1.5" in a
/// comma-decimal locale came back as 1 and "1,50" in a dot-decimal one as
/// 150, and the wrong figure passed validation and was saved.
enum CurrencyInput {
    /// The amount the text means, or nil when it is empty, not a number, or
    /// written with a separator the locale reads another way.
    static func amount(from text: String, code: String, locale: Locale = .current) -> Decimal? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, isWellFormed(trimmed, code: code, locale: locale) else { return nil }
        return try? Decimal(trimmed, format: .currency(code: code).locale(locale), lenient: true)
    }

    /// The text for an amount once editing ends: formatted, or empty for nil.
    static func text(for amount: Decimal?, code: String, locale: Locale = .current) -> String {
        guard let amount else { return "" }
        return amount.formatted(.currency(code: code).locale(locale))
    }

    /// Whether `text` is digits with the locale's own separators in their
    /// own places: grouping separators ahead of whole groups (three digits,
    /// or the locale's smaller inner groups, as in "1,50,000") and at most
    /// one decimal separator. The currency's symbol and code, other letters
    /// and spaces are passed over; a sign, parentheses or any other
    /// character make it not an amount.
    static func isWellFormed(_ text: String, code: String, locale: Locale) -> Bool {
        // "1.5e3" is not a price; passing over the letter would read 1.53.
        guard text.range(of: #"\d[eE][+-]?\d"#, options: .regularExpression) == nil else { return false }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = locale
        formatter.currencyCode = code
        let decimal = formatter.currencyDecimalSeparator ?? formatter.decimalSeparator ?? "."
        let grouping = formatter.currencyGroupingSeparator ?? formatter.groupingSeparator ?? ","
        let primary = formatter.groupingSize > 0 ? formatter.groupingSize : 3
        let secondary = formatter.secondaryGroupingSize > 0 ? formatter.secondaryGroupingSize : primary

        var body = text
        for symbol in [formatter.currencySymbol, formatter.internationalCurrencySymbol, code].compactMap({ $0 }) where !symbol.isEmpty {
            body = body.replacingOccurrences(of: symbol, with: "")
        }
        // A Swiss grouping apostrophe is typed straight or curly.
        let apostrophes: Set<Character> = ["'", "\u{2018}", "\u{2019}"]
        let groupsWithApostrophe = grouping.count == 1 && apostrophes.contains(grouping.first!)
        body = String(body.compactMap { character -> Character? in
            if character.isWhitespace || character.isLetter || character.isCurrencySymbol || character.isFormatControl { return nil }
            if groupsWithApostrophe, apostrophes.contains(character) { return grouping.first }
            return character
        })

        let group = NSRegularExpression.escapedPattern(for: grouping)
        let point = NSRegularExpression.escapedPattern(for: decimal)
        let integer = "(?:\\d+|\\d{1,\(primary)}(?:\(group)\\d{\(primary)})+|\\d{1,\(secondary)}(?:\(group)\\d{\(secondary)})*\(group)\\d{\(primary)})"
        let pattern = "^(?:\(integer)(?:\(point)\\d*)?|\(point)\\d+)$"
        return body.range(of: pattern, options: .regularExpression) != nil
    }
}

private extension Character {
    /// Direction marks and the like, which some currency symbols carry.
    var isFormatControl: Bool {
        unicodeScalars.allSatisfy { $0.properties.generalCategory == .format }
    }
}
