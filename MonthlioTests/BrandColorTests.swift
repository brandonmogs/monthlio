import SwiftUI
import XCTest
@testable import Monthlio

final class BrandColorTests: XCTestCase {
    /// The widget extension does not bundle the asset catalog, so
    /// `MonthlioBrand.green` repeats `AccentColor` in code. This is what
    /// keeps the two the same when the brand green changes.
    func testTheCodeGreenMatchesTheAccentColorAsset() throws {
        let asset = try XCTUnwrap(UIColor(named: "AccentColor", in: Bundle(for: ProStore.self), compatibleWith: nil))
        let code = UIColor(MonthlioBrand.green)
        var a = (red: CGFloat(0), green: CGFloat(0), blue: CGFloat(0), alpha: CGFloat(0))
        var c = a
        XCTAssertTrue(asset.getRed(&a.red, green: &a.green, blue: &a.blue, alpha: &a.alpha))
        XCTAssertTrue(code.getRed(&c.red, green: &c.green, blue: &c.blue, alpha: &c.alpha))
        XCTAssertEqual(a.red, c.red, accuracy: 0.002)
        XCTAssertEqual(a.green, c.green, accuracy: 0.002)
        XCTAssertEqual(a.blue, c.blue, accuracy: 0.002)
        XCTAssertEqual(a.alpha, 1)
    }
}
