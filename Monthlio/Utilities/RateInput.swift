import Foundation

/// Text in and out of the exchange-rate field, for `RateField`: the idea of
/// `CurrencyInput` without a currency. Reading is strict: digits and at
/// most one of the locale's decimal separator, nothing else, so a rate
/// typed with the other locale's separator is "not a rate" rather than a
/// figure off by a factor of a hundred.
enum RateInput {
    /// The rate the text means, or nil when it is empty or not a number.
    static func rate(from text: String, locale: Locale = .current) -> Decimal? {
        let separator = locale.decimalSeparator ?? "."
        var digits = ""
        var separators = 0
        for character in text where !character.isWhitespace {
            if let value = character.wholeNumberValue, (0...9).contains(value) {
                digits.append(String(value))
            } else if String(character) == separator {
                separators += 1
                digits.append(".")
            } else {
                return nil
            }
        }
        guard separators <= 1, digits.contains(where: \.isNumber) else { return nil }
        return Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX"))
    }

    /// The text for a rate once editing ends: two to ten places, so 1 VND
    /// at 0.0000385 USD is not rounded away, and no grouping, so the text
    /// reads back. Empty for nil.
    static func text(for rate: Decimal?, locale: Locale = .current) -> String {
        guard let rate else { return "" }
        return rate.formatted(.number.precision(.fractionLength(2...10)).grouping(.never).locale(locale))
    }
}
