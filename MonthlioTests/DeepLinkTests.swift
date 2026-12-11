import XCTest
@testable import Monthlio

final class DeepLinkTests: XCTestCase {
    func testTabLinksAndExpenseLinksParse() {
        XCTAssertEqual(DeepLink(url: URL(string: "monthlio://upcoming")!), .tab(.upcoming))
        XCTAssertEqual(DeepLink(url: URL(string: "monthlio://dashboard")!), .tab(.dashboard))
        XCTAssertEqual(DeepLink(url: URL(string: "monthlio://recurring")!), .tab(.subscriptions), "the tab's name")
        XCTAssertEqual(DeepLink(url: URL(string: "monthlio://subscriptions")!), .tab(.subscriptions), "and its old one")
        let id = UUID()
        XCTAssertEqual(DeepLink.url(for: id).absoluteString, "monthlio://expense/\(id.uuidString)")
        XCTAssertEqual(DeepLink(url: DeepLink.url(for: id)), .expense(id))
    }

    func testOtherURLsAreNotLinks() {
        XCTAssertNil(DeepLink(url: URL(string: "https://example.com/upcoming")!))
        XCTAssertNil(DeepLink(url: URL(string: "monthlio://settings")!))
        XCTAssertNil(DeepLink(url: URL(string: "monthlio://expense/not-an-id")!))
        XCTAssertNil(DeepLink(url: URL(string: "monthlio://expense")!))
    }
}
