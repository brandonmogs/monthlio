import Foundation
import os

/// Currency formatting. `baseCode` is the app's base currency and is kept in
/// sync with settings by `CurrencyStore`; totals and charts use it. Native
/// amounts format with their own code via `currencyString(in:)`.
enum CurrencyFormat {
    static var localeCode: String {
        Locale.current.currency?.identifier ?? "USD"
    }

    /// Base currency for totals. Defaults to the device locale until settings
    /// load. CurrencyStore writes it on the main actor and model code reads
    /// it from wherever amounts are built, so a lock guards it rather than
    /// an actor.
    private static let baseCodeStorage = OSAllocatedUnfairLock(initialState: localeCode)
    static var baseCode: String {
        get { baseCodeStorage.withLock { $0 } }
        set { baseCodeStorage.withLock { $0 = newValue } }
    }

    static func string(_ value: Decimal, code: String = baseCode) -> String {
        value.formatted(.currency(code: code))
    }

    /// Whole-unit formatting for large headline numbers, e.g. "$2,340".
    static func wholeString(_ value: Decimal, code: String = baseCode) -> String {
        value.formatted(.currency(code: code).precision(.fractionLength(0)))
    }

    static func name(for code: String) -> String {
        Locale.current.localizedString(forCurrencyCode: code) ?? code
    }

    /// Minor units per currency, filled on first use. The lock owns the
    /// dictionary, so nothing here is `nonisolated(unsafe)`.
    private static let minorUnitsCache = OSAllocatedUnfairLock(initialState: [String: Int]())

    /// The fraction digits the currency is kept in: 0 for JPY, 2 for USD,
    /// 3 for KWD. Rounding to two places everywhere turned KWD 4.005 into
    /// 4.010 and let a JPY amount carry half a yen.
    static func minorUnits(for code: String) -> Int {
        minorUnitsCache.withLock { cache in
            if let cached = cache[code] { return cached }
            let formatter = NumberFormatter()
            formatter.numberStyle = .currency
            formatter.currencyCode = code
            let digits = formatter.maximumFractionDigits
            cache[code] = digits
            return digits
        }
    }
}

extension Decimal {
    /// Formatted in the base currency.
    var currencyString: String { CurrencyFormat.string(self) }

    func currencyString(in code: String) -> String { CurrencyFormat.string(self, code: code) }
}

enum OrdinalFormat {
    private static let formatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .ordinal
        return formatter
    }()

    static func string(_ day: Int) -> String {
        formatter.string(from: NSNumber(value: day)) ?? "\(day)"
    }
}
