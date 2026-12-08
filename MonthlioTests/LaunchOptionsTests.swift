import XCTest
@testable import Monthlio

final class LaunchOptionsTests: XCTestCase {
    func testEveryFlagIsParsed() {
        let options = LaunchOptions(arguments: [
            LaunchArgument.inMemory, "-AppleLocale", "en_US", LaunchArgument.tab, "expenses",
            LaunchArgument.lockEnabled, LaunchArgument.lockGrace, "60", LaunchArgument.freshInstall,
            LaunchArgument.grandfathered, LaunchArgument.skipSeed, LaunchArgument.settings, LaunchArgument.locked,
        ])
        XCTAssertTrue(options.inMemory)
        XCTAssertTrue(options.freshInstall)
        XCTAssertTrue(options.grandfathered)
        XCTAssertTrue(options.skipSeed)
        XCTAssertTrue(options.openSettings)
        XCTAssertEqual(options.startTab, "expenses")
        XCTAssertTrue(options.locked)
        XCTAssertTrue(options.lockEnabled)
        XCTAssertEqual(options.lockGrace, 60)
    }

    func testNothingIsOnWithoutArguments() {
        XCTAssertEqual(LaunchOptions(arguments: ["-AppleLanguages", "(en)"]), LaunchOptions())
        XCTAssertFalse(LaunchOptions().inMemory)
        XCTAssertNil(LaunchOptions().startTab)
        XCTAssertNil(LaunchOptions().lockGrace)
    }

    func testAValueFlagWithoutAUsableValueIsIgnored() {
        let trailing = LaunchOptions(arguments: [LaunchArgument.lockGrace, LaunchArgument.tab])
        XCTAssertNil(trailing.lockGrace)
        XCTAssertEqual(trailing.startTab, nil)
        XCTAssertNil(LaunchOptions(arguments: [LaunchArgument.lockGrace, "soon"]).lockGrace)
    }
}
