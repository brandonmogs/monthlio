import XCTest
@testable import Monthlio

final class SupportLinksTests: XCTestCase {
    func testTheVersionTextComesFromTheBundle() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        let version = try XCTUnwrap(info["CFBundleShortVersionString"] as? String)
        let build = try XCTUnwrap(info["CFBundleVersion"] as? String)
        XCTAssertEqual(SupportLinks.versionText, "\(version) (\(build))")
        XCTAssertNotNil(SupportLinks.versionText.wholeMatch(of: #/\d+(\.\d+)* \(\d+\)/#), SupportLinks.versionText)
    }
}
