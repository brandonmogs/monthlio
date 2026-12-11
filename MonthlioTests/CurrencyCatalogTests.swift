import XCTest
@testable import Monthlio

final class CurrencyCatalogTests: XCTestCase {
    /// Finding VND meant scrolling a wheel of forty; the picker's list
    /// searches code and name.
    func testSearchMatchesCodeOrNameInCatalogOrder() {
        XCTAssertEqual(CurrencyCatalog.search("vnd"), ["VND"])
        XCTAssertEqual(CurrencyCatalog.search(" ZAR "), ["ZAR"])
        XCTAssertTrue(CurrencyCatalog.search("dollar").contains("USD"), "the name matches too")
        XCTAssertEqual(CurrencyCatalog.search(""), CurrencyCatalog.codes(), "an empty query lists everything")
        XCTAssertTrue(CurrencyCatalog.search("zzzz").isEmpty)
        XCTAssertEqual(CurrencyCatalog.search("kwd", including: ["KWD"]), ["KWD"], "a code outside the common set is searched when it is in use")
        let order = CurrencyCatalog.search("d")
        XCTAssertEqual(order, CurrencyCatalog.codes().filter(order.contains), "catalog order, not alphabetical")
    }

    func testCodesKeepTheCommonOrderAndAddExtrasOnce() {
        let codes = CurrencyCatalog.codes(including: ["USD", "XTS", "XTS", "EUR"])
        XCTAssertEqual(Array(codes.prefix(CurrencyCatalog.common.count)), CurrencyCatalog.common, "the common set comes first, in its order")
        XCTAssertTrue(codes.contains(CurrencyFormat.localeCode), "the device's currency is always offered")
        XCTAssertEqual(codes.filter { $0 == "USD" }.count, 1, "an extra already in the set is not repeated")
        XCTAssertEqual(codes.filter { $0 == "XTS" }.count, 1, "a repeated extra appears once")
        XCTAssertEqual(codes.last, "XTS", "extras go at the end")
        XCTAssertEqual(Set(codes).count, codes.count)
    }

    func testLabelsNameTheCurrencyAndFallBackToTheCode() {
        let dollars = CurrencyCatalog.label(for: "USD")
        XCTAssertTrue(dollars.hasPrefix("USD · "), dollars)
        XCTAssertNotEqual(dollars, "USD · USD", "a known code gets its name")
        XCTAssertEqual(CurrencyCatalog.label(for: "ZZZ"), "ZZZ · ZZZ", "an unknown code is shown as itself")
    }
}
