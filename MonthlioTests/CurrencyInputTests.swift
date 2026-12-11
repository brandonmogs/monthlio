@testable import Monthlio
import XCTest

final class CurrencyInputTests: XCTestCase {
    private let enUS = Locale(identifier: "en_US")
    private let deDE = Locale(identifier: "de_DE")

    func testTypedDigitsReadAsTheAmount() {
        XCTAssertEqual(CurrencyInput.amount(from: "1500", code: "USD", locale: enUS), 1500)
        XCTAssertEqual(CurrencyInput.amount(from: "1,500.5", code: "USD", locale: enUS), Decimal(string: "1500.5"))
        XCTAssertEqual(CurrencyInput.amount(from: " 42 ", code: "USD", locale: enUS), 42)
        XCTAssertEqual(CurrencyInput.amount(from: ".5", code: "USD", locale: enUS), Decimal(string: "0.5"))
    }

    func testTheFormattedTextReadsBack() {
        XCTAssertEqual(CurrencyInput.amount(from: "$1,500.50", code: "USD", locale: enUS), Decimal(string: "1500.5"))
        XCTAssertEqual(CurrencyInput.amount(from: "1.500,50 €", code: "EUR", locale: deDE), Decimal(string: "1500.5"))
        XCTAssertEqual(CurrencyInput.amount(from: "1500,5", code: "EUR", locale: deDE), Decimal(string: "1500.5"))
    }

    func testEmptyOrJunkTextIsNoAmount() {
        XCTAssertNil(CurrencyInput.amount(from: "", code: "USD", locale: enUS))
        XCTAssertNil(CurrencyInput.amount(from: "   ", code: "USD", locale: enUS))
        XCTAssertNil(CurrencyInput.amount(from: "abc", code: "USD", locale: enUS))
    }

    /// What the formatted text field made of "1500" typed one key at a
    /// time: "1" became "$1.00" and the rest followed the cents. The
    /// parser reads it as the field showed it, which is how $1.01 got
    /// saved; the field no longer rewrites while typing.
    func testTheOldRewriteReadsAsItLooked() {
        XCTAssertEqual(CurrencyInput.amount(from: "$1.00500", code: "USD", locale: enUS), Decimal(string: "1.005"))
    }

    /// Foundation's lenient reader took the stray separator for grouping
    /// and read these as 1, 150, 1 and 150: the wrong figure passed
    /// validation and was saved.
    func testTheOtherLocalesDecimalSeparatorIsNotAnAmount() {
        XCTAssertNil(CurrencyInput.amount(from: "1.5", code: "EUR", locale: deDE))
        XCTAssertNil(CurrencyInput.amount(from: "1.50", code: "EUR", locale: deDE))
        XCTAssertNil(CurrencyInput.amount(from: "1,5", code: "USD", locale: enUS))
        XCTAssertNil(CurrencyInput.amount(from: "1,50", code: "USD", locale: enUS))
        XCTAssertNil(CurrencyInput.amount(from: "12,34.5", code: "USD", locale: enUS))
        XCTAssertNil(CurrencyInput.amount(from: "1,,500", code: "USD", locale: enUS))
        XCTAssertNil(CurrencyInput.amount(from: "1500.5", code: "EUR", locale: Locale(identifier: "fr_FR")))
        // The locale's own grouping still reads, and so does its decimal.
        XCTAssertEqual(CurrencyInput.amount(from: "1.500", code: "EUR", locale: deDE), 1500)
        XCTAssertEqual(CurrencyInput.amount(from: "1,500", code: "EUR", locale: deDE), Decimal(string: "1.5"))
        XCTAssertEqual(CurrencyInput.amount(from: "1.500", code: "USD", locale: enUS), Decimal(string: "1.5"))
        XCTAssertEqual(CurrencyInput.amount(from: "1,500", code: "USD", locale: enUS), 1500)
        XCTAssertEqual(CurrencyInput.amount(from: "1500,", code: "EUR", locale: deDE), 1500, "a decimal separator with nothing after it yet")
        XCTAssertEqual(CurrencyInput.amount(from: "00.50", code: "USD", locale: enUS), Decimal(string: "0.5"))
        XCTAssertEqual(CurrencyInput.amount(from: "4.005", code: "KWD", locale: enUS), Decimal(string: "4.005"), "every typed place is kept; the currency's minor units are applied on save")
        XCTAssertEqual(CurrencyInput.amount(from: "USD 1,234,567.50", code: "USD", locale: Locale(identifier: "es_MX")), Decimal(string: "1234567.5"), "what iOS 17 shows for Mexican Spanish")
        XCTAssertEqual(CurrencyInput.amount(from: "١٬٢٣٤٫٥", code: "KWD", locale: Locale(identifier: "ar_KW")), Decimal(string: "1234.5"), "digits of any script")
    }

    func testSignsParenthesesAndExponentsAreNotAnAmount() {
        XCTAssertNil(CurrencyInput.amount(from: "(5)", code: "USD", locale: enUS))
        XCTAssertNil(CurrencyInput.amount(from: "-5", code: "USD", locale: enUS))
        XCTAssertNil(CurrencyInput.amount(from: "5-", code: "USD", locale: enUS))
        XCTAssertNil(CurrencyInput.amount(from: "1.5e3", code: "USD", locale: enUS))
    }

    func testOtherGroupingStylesRead() {
        let india = Locale(identifier: "en_IN")
        XCTAssertEqual(CurrencyInput.amount(from: "₹1,50,000.00", code: "INR", locale: india), 150000)
        XCTAssertEqual(CurrencyInput.amount(from: "1,50,000", code: "INR", locale: india), 150000)
        XCTAssertEqual(CurrencyInput.amount(from: "150,000", code: "INR", locale: india), 150000, "Western grouping is unambiguous too")
        XCTAssertNil(CurrencyInput.amount(from: "15,0000", code: "INR", locale: india))
        let france = Locale(identifier: "fr_FR")
        XCTAssertEqual(CurrencyInput.amount(from: "1 500,50 €", code: "EUR", locale: france), Decimal(string: "1500.5"))
        XCTAssertEqual(CurrencyInput.amount(from: "1\u{202F}500,50\u{00A0}€", code: "EUR", locale: france), Decimal(string: "1500.5"))
        let switzerland = Locale(identifier: "de_CH")
        XCTAssertEqual(CurrencyInput.amount(from: "CHF 1’500.50", code: "CHF", locale: switzerland), Decimal(string: "1500.5"))
        XCTAssertEqual(CurrencyInput.amount(from: "1'500.50", code: "CHF", locale: switzerland), Decimal(string: "1500.5"))
        XCTAssertEqual(CurrencyInput.amount(from: "¥1,500", code: "JPY", locale: Locale(identifier: "ja_JP")), 1500)
    }

    /// What the field shows when editing ends must read back when editing
    /// resumes, in every locale and currency the app may meet.
    func testTheFormattedTextReadsBackEverywhere() {
        let cases: [(code: String, locale: String)] = [
            ("USD", "en_US"), ("EUR", "de_DE"), ("EUR", "fr_FR"), ("INR", "en_IN"), ("CHF", "de_CH"), ("JPY", "ja_JP"),
            ("KWD", "ar_KW"), ("BRL", "pt_BR"), ("SEK", "sv_SE"), ("GBP", "en_GB"), ("CAD", "fr_CA"), ("EUR", "nl_NL"), ("USD", "es_MX"),
        ]
        for item in cases {
            let locale = Locale(identifier: item.locale)
            let amount = Decimal(string: "1234567.5")!
            let shown = CurrencyInput.text(for: amount, code: item.code, locale: locale)
            XCTAssertEqual(CurrencyInput.amount(from: shown, code: item.code, locale: locale), amount.rounded(for: item.code), "\(item.locale) \(item.code): \(shown)")
        }
    }

    func testTextIsFormattedOrEmpty() {
        XCTAssertEqual(CurrencyInput.text(for: 1500, code: "USD", locale: enUS), "$1,500.00")
        // The formatter puts a non-breaking space before the sign.
        XCTAssertEqual(CurrencyInput.text(for: Decimal(string: "1500.5"), code: "EUR", locale: deDE), "1.500,50\u{00A0}€")
        XCTAssertEqual(CurrencyInput.text(for: nil, code: "USD", locale: enUS), "")
    }

    func testTextRoundTrips() {
        let typed = CurrencyInput.amount(from: "1500", code: "USD", locale: enUS)
        let shown = CurrencyInput.text(for: typed, code: "USD", locale: enUS)
        XCTAssertEqual(shown, "$1,500.00")
        XCTAssertEqual(CurrencyInput.amount(from: shown, code: "USD", locale: enUS), typed)
    }
}
