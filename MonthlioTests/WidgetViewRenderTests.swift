import SwiftUI
import Vision
import WidgetKit
import XCTest
@testable import Monthlio

/// Renders every widget family to a PNG so layout can be eyeballed without
/// adding the widget to a Home Screen. Files land in the temporary directory
/// printed by the test; the assertions only check that rendering works.
@MainActor
final class WidgetViewRenderTests: XCTestCase {
    private static let sizes: [(WidgetFamily, CGSize, String)] = [
        (.systemSmall, CGSize(width: 170, height: 170), "small"),
        (.systemMedium, CGSize(width: 364, height: 170), "medium"),
        (.systemLarge, CGSize(width: 364, height: 382), "large"),
        (.accessoryRectangular, CGSize(width: 172, height: 76), "rectangular"),
        (.accessoryCircular, CGSize(width: 76, height: 76), "circular"),
        (.accessoryInline, CGSize(width: 300, height: 30), "inline"),
    ]

    private func render(_ content: WidgetEntryContent, family: WidgetFamily, size: CGSize, mode: WidgetRenderingMode = .fullColor, redacted: Bool = false) -> UIImage? {
        let view = MonthlioWidgetView(content: content, family: family)
            .environment(\.widgetRenderingMode, mode)
            .redacted(reason: redacted ? .privacy : [])
            .frame(width: size.width, height: size.height)
            .padding([.systemSmall, .systemMedium, .systemLarge].contains(family) ? 16 : 0)
            .background(Color(.systemBackground))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        return renderer.uiImage
    }

    func testEveryFamilyRendersPlaceholderDiscreetAndEmptyStates() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "monthlio-widgets")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        print("WIDGET_RENDER_DIR=\(directory.path)")

        var discreet = WidgetEntryContent.placeholder()
        discreet.isDiscreet = true
        let empty = WidgetTimelineBuilder.content(from: nil, at: .now)
        var longName = WidgetEntryContent.placeholder()
        longName.nextCharge = .init(id: "long", name: "Northwestern Mutual term life insurance premium", amount: "1850", currencyCode: "USD", date: longName.nextCharge!.date, category: ExpenseCategory.insurance.rawValue)
        longName.daysUntilNext = 12
        longName.upcoming[0] = longName.nextCharge!
        longName.thirtyDays[0] = longName.nextCharge!
        let variants: [(String, WidgetEntryContent)] = [("placeholder", .placeholder()), ("discreet", discreet), ("empty", empty), ("long-name", longName)]

        for (family, size, name) in Self.sizes {
            for (variant, content) in variants {
                let image = try XCTUnwrap(render(content, family: family, size: size), "\(name) \(variant) did not render")
                XCTAssertGreaterThan(image.size.width, 0)
                if let data = image.pngData() {
                    try data.write(to: directory.appending(path: "\(name)-\(variant).png"))
                }
            }
        }
    }

    /// The Home Screen's tinted mode flattens every colour; the views read
    /// the mode and mark their glyphs accentable. The system does the
    /// flattening, so this only checks that the mode renders.
    func testTheHomeScreenFamiliesRenderInTheAccentedMode() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "monthlio-widgets")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (family, size, name) in Self.sizes where [.systemSmall, .systemMedium, .systemLarge].contains(family) {
            let image = try XCTUnwrap(render(.placeholder(), family: family, size: size, mode: .accented), "\(name) accented did not render")
            XCTAssertGreaterThan(image.size.width, 0)
            if let data = image.pngData() {
                try data.write(to: directory.appending(path: "\(name)-accented.png"))
            }
        }
    }

    /// Under `redacted(reason: .privacy)`, which the Lock Screen and the
    /// app switcher apply, the money must be gone from the pixels, not
    /// merely marked: the inline family once drew its total in the clear.
    /// Vision reads each render back, so the check is on what is drawn.
    func testEveryFamilyHidesTheMoneyWhenRedactedForPrivacy() throws {
        let content = WidgetEntryContent.placeholder()
        let digits: (String) -> String = { $0.filter(\.isNumber) }
        let total = "3459", rent = "1850"
        for (family, size, name) in Self.sizes {
            let plain = digits(try recognizedText(in: try XCTUnwrap(render(content, family: family, size: size))))
            let redacted = digits(try recognizedText(in: try XCTUnwrap(render(content, family: family, size: size, redacted: true))))
            if family != .accessoryCircular {
                XCTAssertTrue(plain.contains(total) || plain.contains(rent), "\(name) draws money in the clear: \(plain)")
            }
            XCTAssertFalse(redacted.contains(total), "\(name) shows the total when redacted: \(redacted)")
            XCTAssertFalse(redacted.contains(rent), "\(name) shows the next charge when redacted: \(redacted)")
        }
    }

    /// What Vision reads off the image.
    private func recognizedText(in image: UIImage) throws -> String {
        let cgImage = try XCTUnwrap(image.cgImage)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
    }
}
