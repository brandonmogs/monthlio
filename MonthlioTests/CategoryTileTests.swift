import SwiftUI
import XCTest
@testable import Monthlio

@MainActor
final class CategoryTileTests: XCTestCase {
    private func width(size: CGFloat, type: DynamicTypeSize) -> CGFloat {
        let renderer = ImageRenderer(content: CategoryTile(category: .food, size: size).environment(\.dynamicTypeSize, type))
        return renderer.uiImage?.size.width ?? 0
    }

    /// At accessibility sizes the glyph grew with the row's text and the
    /// 32-point square did not. The widget's compact tiles are fixed.
    func testTheAppsTileGrowsWithDynamicTypeAndTheWidgetsDoesNot() {
        let regular = width(size: 32, type: .large)
        XCTAssertGreaterThan(regular, 0)
        XCTAssertGreaterThan(width(size: 32, type: .accessibility3), regular)
        XCTAssertEqual(width(size: 26, type: .accessibility3), width(size: 26, type: .large))
    }
}
