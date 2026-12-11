import Foundation

/// Currencies offered in pickers: a curated common set plus anything the
/// device locale or existing data already uses.
enum CurrencyCatalog {
    static let common = [
        "USD", "EUR", "GBP", "CAD", "AUD", "NZD", "JPY", "CNY", "INR", "CHF",
        "SEK", "NOK", "DKK", "PLN", "CZK", "HUF", "BRL", "MXN", "ARS", "CLP",
        "COP", "ZAR", "NGN", "KES", "EGP", "AED", "SAR", "ILS", "TRY", "KRW",
        "SGD", "HKD", "TWD", "THB", "MYR", "IDR", "PHP", "VND",
    ]

    /// Common codes with `extra` merged in, keeping the common order first.
    static func codes(including extra: [String] = []) -> [String] {
        var seen = Set<String>()
        return (common + [CurrencyFormat.localeCode] + extra).filter { seen.insert($0).inserted }
    }

    static func label(for code: String) -> String {
        "\(code) · \(CurrencyFormat.name(for: code))"
    }

    /// The codes whose code or name contains `query`, case and diacritics
    /// folded, in catalog order; every code for an empty query.
    static func search(_ query: String, including extra: [String] = []) -> [String] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = codes(including: extra)
        guard !query.isEmpty else { return all }
        return all.filter { $0.localizedStandardContains(query) || CurrencyFormat.name(for: $0).localizedStandardContains(query) }
    }
}
