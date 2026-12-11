import Foundation

/// Text in and out of a money field, for `CurrencyAmountField`. Reading is
/// lenient about what surrounds the number, so the field accepts what people
/// type ("1500", "1,500.5") as well as what it shows once editing ends
/// ("$1,500.50"), and strict about the separators themselves: Foundation's
/// lenient reader dropped a separator it took for grouping, so "1.5" in a
/// comma-decimal locale came back as 1 and "1,50" in a dot-decimal one as
/// 150, and the wrong figure passed validation and was saved. The value is
/// read from the digits here, not by Foundation: on iOS 17 its parser can't
/// read back what its own formatter wrote for some locales ("USD 1,234.50"
/// in es_MX).
enum CurrencyInput {
    /// The amount the text means, or nil when it is empty, not a number, or
    /// written with a separator the locale reads another way.
    static func amount(from text: String, code: String, locale: Locale = .current) -> Decimal? {
        guard let number = wellFormedNumber(in: text, code: code, locale: locale) else { return nil }
        let separators = Separators(code: code, locale: locale)
        // Every script's digits have a value; grouping separators drop out.
        var digits = ""
        for character in number {
            if let value = character.wholeNumberValue, (0...9).contains(value) {
                digits.append(String(value))
            } else if String(character) == separators.decimal {
                digits.append(".")
            }
        }
        return Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX"))
    }

    /// The text for an amount once editing ends: formatted, or empty for nil.
    static func text(for amount: Decimal?, code: String, locale: Locale = .current) -> String {
        guard let amount else { return "" }
        return amount.formatted(.currency(code: code).locale(locale))
    }

    /// The number in `text` when it is well formed, else nil: digits with
    /// the locale's own separators in their own places, grouping separators
    /// ahead of whole groups (three digits, or the locale's smaller inner
    /// groups, as in "1,50,000") and at most one decimal separator. The
    /// currency's symbol and code, other letters and spaces are passed
    /// over; a sign, parentheses or any other character make it not an
    /// amount.
    private static func wellFormedNumber(in text: String, code: String, locale: Locale) -> String? {
        // "1.5e3" is not a price; passing over the letter would read 1.53.
        guard text.range(of: #"\d[eE][+-]?\d"#, options: .regularExpression) == nil else { return nil }
        let separators = Separators(code: code, locale: locale)

        var body = text
        for symbol in separators.symbols {
            body = body.replacingOccurrences(of: symbol, with: "")
        }
        // A Swiss grouping apostrophe is typed straight or curly.
        let apostrophes: Set<Character> = ["'", "\u{2018}", "\u{2019}"]
        let groupsWithApostrophe = separators.grouping.count == 1 && apostrophes.contains(separators.grouping.first!)
        body = String(body.compactMap { character -> Character? in
            if character.isWhitespace || character.isLetter || character.isCurrencySymbol || character.isFormatControl { return nil }
            if groupsWithApostrophe, apostrophes.contains(character) { return separators.grouping.first }
            return character
        })
        guard !body.isEmpty else { return nil }

        let group = NSRegularExpression.escapedPattern(for: separators.grouping)
        let point = NSRegularExpression.escapedPattern(for: separators.decimal)
        let primary = separators.primaryGroup
        let secondary = separators.secondaryGroup
        let integer = "(?:\\d+|\\d{1,\(primary)}(?:\(group)\\d{\(primary)})+|\\d{1,\(secondary)}(?:\(group)\\d{\(secondary)})*\(group)\\d{\(primary)})"
        let pattern = "^(?:\(integer)(?:\(point)\\d*)?|\(point)\\d+)$"
        return body.range(of: pattern, options: .regularExpression) != nil ? body : nil
    }

    /// How the locale writes a currency amount.
    private struct Separators {
        let decimal: String
        let grouping: String
        let primaryGroup: Int
        let secondaryGroup: Int
        /// The currency's symbol, ISO symbol and code, as the formatter writes them.
        let symbols: [String]

        init(code: String, locale: Locale) {
            let formatter = NumberFormatter()
            formatter.numberStyle = .currency
            formatter.locale = locale
            formatter.currencyCode = code
            decimal = formatter.currencyDecimalSeparator ?? formatter.decimalSeparator ?? "."
            grouping = formatter.currencyGroupingSeparator ?? formatter.groupingSeparator ?? ","
            primaryGroup = formatter.groupingSize > 0 ? formatter.groupingSize : 3
            secondaryGroup = formatter.secondaryGroupingSize > 0 ? formatter.secondaryGroupingSize : primaryGroup
            symbols = [formatter.currencySymbol, formatter.internationalCurrencySymbol, code].compactMap { $0 }.filter { !$0.isEmpty }
        }
    }
}

private extension Character {
    /// Direction marks and the like, which some currency symbols carry.
    var isFormatControl: Bool {
        unicodeScalars.allSatisfy { $0.properties.generalCategory == .format }
    }
}
