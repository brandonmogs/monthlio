import Foundation

/// Text in and out of a money field, for `CurrencyAmountField`. Reading is
/// lenient so the field accepts what people type ("1500", "1,500.5") as
/// well as what it shows once editing ends ("$1,500.50"), in the locale's
/// separators.
enum CurrencyInput {
    /// The amount the text means, or nil when it is empty or not a number.
    static func amount(from text: String, code: String, locale: Locale = .current) -> Decimal? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return try? Decimal(trimmed, format: .currency(code: code).locale(locale), lenient: true)
    }

    /// The text for an amount once editing ends: formatted, or empty for nil.
    static func text(for amount: Decimal?, code: String, locale: Locale = .current) -> String {
        guard let amount else { return "" }
        return amount.formatted(.currency(code: code).locale(locale))
    }
}
