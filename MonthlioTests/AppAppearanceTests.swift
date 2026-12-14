import UIKit
import XCTest
@testable import Monthlio

final class AppAppearanceTests: XCTestCase {
    func testEveryIconIsInTheBundleAndTheBuildListsTheAlternates() throws {
        for option in AppIconOption.allCases {
            XCTAssertNotNil(UIImage(named: option.previewName), "\(option.previewName) is missing from the asset catalog")
            XCTAssertEqual(AppIconOption.current(named: option.alternateIconName), option, "the choice reads back from iOS's name")
        }
        XCTAssertNil(AppIconOption.classic.alternateIconName, "the classic icon is the primary one")
        XCTAssertEqual(AppIconOption.mint.alternateIconName, "AppIcon-Mint")
        XCTAssertEqual(AppIconOption.current(named: "AppIcon-Unknown"), .classic, "an icon a later build dropped falls back")

        // The asset compiler writes the alternates into Info.plist from
        // ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES; a name the enum
        // offers and the build doesn't list would fail at the tap.
        let icons = try XCTUnwrap(Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any])
        let alternates = try XCTUnwrap(icons["CFBundleAlternateIcons"] as? [String: Any])
        for option in AppIconOption.allCases {
            guard let name = option.alternateIconName else { continue }
            XCTAssertNotNil(alternates[name], "\(name) is not in the build's alternate icons")
        }
    }

    func testTheTintIsADeviceSettingWithTheBrandGreenByDefault() {
        let defaults = UserDefaults(suiteName: "appearance-tests-\(UUID().uuidString)")!
        XCTAssertEqual(AppTint.stored(defaults), .green)
        defaults.set("purple", forKey: DeviceSettings.tintKey)
        XCTAssertEqual(AppTint.stored(defaults), .purple)
        defaults.set("neon", forKey: DeviceSettings.tintKey)
        XCTAssertEqual(AppTint.stored(defaults), .green, "an unknown value falls back")
        XCTAssertEqual(Set(AppTint.allCases.map(\.rawValue)).count, AppTint.allCases.count)
    }
}
