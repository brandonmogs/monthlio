import XCTest
@testable import Monthlio

final class RateInputTests: XCTestCase {
    private let us = Locale(identifier: "en_US")
    private let de = Locale(identifier: "de_DE")

    func testTypedDigitsReadAsTheRate() {
        XCTAssertEqual(RateInput.rate(from: "0.92", locale: us), Decimal(string: "0.92"))
        XCTAssertEqual(RateInput.rate(from: ".5", locale: us), Decimal(string: "0.5"))
        XCTAssertEqual(RateInput.rate(from: "1500", locale: us), 1500)
        XCTAssertEqual(RateInput.rate(from: " 0.0000385 ", locale: us), Decimal(string: "0.0000385"))
        XCTAssertEqual(RateInput.rate(from: "0,92", locale: de), Decimal(string: "0.92"))
        XCTAssertEqual(RateInput.rate(from: "٠٫٩٢", locale: Locale(identifier: "ar_EG")), Decimal(string: "0.92"), "every script's digits have a value")
    }

    /// The other locale's separator is not a rate rather than a figure off
    /// by a hundred, as the money fields decided; nor are grouping, signs
    /// or letters.
    func testWhatIsNotARate() {
        XCTAssertNil(RateInput.rate(from: "", locale: us))
        XCTAssertNil(RateInput.rate(from: "   ", locale: us))
        XCTAssertNil(RateInput.rate(from: ".", locale: us))
        XCTAssertNil(RateInput.rate(from: "0,92", locale: us))
        XCTAssertNil(RateInput.rate(from: "0.92", locale: de))
        XCTAssertNil(RateInput.rate(from: "1,500", locale: us))
        XCTAssertNil(RateInput.rate(from: "1.0.8", locale: us))
        XCTAssertNil(RateInput.rate(from: "-1", locale: us))
        XCTAssertNil(RateInput.rate(from: "1e3", locale: us))
        XCTAssertNil(RateInput.rate(from: "abc", locale: us))
    }

    func testTheTextKeepsTenPlacesWithoutGroupingAndReadsBack() {
        XCTAssertEqual(RateInput.text(for: Decimal(string: "0.0000385"), locale: us), "0.0000385")
        XCTAssertEqual(RateInput.text(for: 1500, locale: us), "1500.00")
        XCTAssertEqual(RateInput.text(for: Decimal(string: "1.08"), locale: de), "1,08")
        XCTAssertEqual(RateInput.text(for: nil, locale: us), "")
        for locale in [us, de, Locale(identifier: "fr_FR"), Locale(identifier: "hi_IN"), Locale(identifier: "de_CH")] {
            for value in [Decimal(string: "0.92")!, Decimal(string: "1.0825")!, 1500, Decimal(string: "0.0000385")!] {
                XCTAssertEqual(RateInput.rate(from: RateInput.text(for: value, locale: locale), locale: locale), value, "\(locale.identifier) \(value)")
            }
        }
    }
}
