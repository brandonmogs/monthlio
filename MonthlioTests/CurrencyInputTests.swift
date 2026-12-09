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
