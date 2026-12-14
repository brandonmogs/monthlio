import XCTest
@testable import Monthlio

private struct CatalogUnit: Decodable {
    let state: String
    let value: String
}

private struct CatalogLocalization: Decodable {
    let stringUnit: CatalogUnit?
}

private struct CatalogEntry: Decodable {
    let localizations: [String: CatalogLocalization]?
}

private struct Catalog: Decodable {
    let sourceLanguage: String
    let strings: [String: CatalogEntry]
}

/// The catalog is read from the source tree, so a key added without its
/// Spanish fails here, in CI too, naming the keys.
final class LocalizationTests: XCTestCase {
    private static let resources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "Monthlio/Resources")

    /// The placeholders of a format, without their positions, so a
    /// translation may reorder them.
    private static func placeholders(in text: String) -> [String] {
        text.matches(of: /%(\d+\$)?(@|lld|ld|d|lu|f)|\$\{[a-zA-Z]+\}/)
            .map { String($0.output.0).replacing(/\d+\$/, with: "") }
            .sorted()
    }

    private func catalog(_ name: String) throws -> Catalog {
        try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: Self.resources.appending(path: name)))
    }

    func testEveryStringHasASpanishValueWithTheSamePlaceholders() throws {
        for name in ["Localizable.xcstrings", "InfoPlist.xcstrings", "AppShortcuts.xcstrings"] {
            let catalog = try catalog(name)
            XCTAssertEqual(catalog.sourceLanguage, "en", name)
            var missing: [String] = []
            var mismatched: [String] = []
            for (key, entry) in catalog.strings {
                guard let unit = entry.localizations?["es"]?.stringUnit, unit.state == "translated", !unit.value.isEmpty else {
                    missing.append(key)
                    continue
                }
                // The Info.plist keys are names, not formats; their English is the value.
                let english = entry.localizations?["en"]?.stringUnit?.value ?? key
                if Self.placeholders(in: english) != Self.placeholders(in: unit.value) { mismatched.append(key) }
            }
            XCTAssertEqual(missing.sorted(), [], "\(name): every key needs a Spanish value in the catalog")
            XCTAssertEqual(mismatched.sorted(), [], "\(name): a Spanish value must keep the English placeholders")
        }
    }

    /// The Spanish the app ships, through the bundle: the table resolves,
    /// and the inflection markup gives Spanish plurals, agreement
    /// included, rather than staying in the text or taking English rules.
    func testTheSpanishStringsResolveAndInflect() throws {
        let app = Bundle.allBundles.first { $0.bundleURL.pathExtension == "app" } ?? Bundle.main
        let path = try XCTUnwrap(app.path(forResource: "es", ofType: "lproj"), "the app bundle carries es.lproj")
        let spanish = try XCTUnwrap(Bundle(path: path))
        let locale = Locale(identifier: "es")
        XCTAssertEqual(String(localized: "Cancel", bundle: spanish, locale: locale), "Cancelar")
        XCTAssertEqual(String(localized: "Done", bundle: spanish, locale: locale), "OK")

        func inflected(_ value: String.LocalizationValue) -> String {
            String(AttributedString(localized: value, bundle: spanish, locale: locale).characters)
        }
        XCTAssertEqual(inflected("Last ^[\(1) month](inflect: true)"), "Historial de 1 mes")
        XCTAssertEqual(inflected("Last ^[\(3) month](inflect: true)"), "Historial de 3 meses")
        XCTAssertEqual(inflected("^[\(1) active expense](inflect: true)"), "1 gasto activo")
        XCTAssertEqual(inflected("^[\(4) active expense](inflect: true)"), "4 gastos activos")
        XCTAssertEqual(inflected("Deleted ^[\(2) expense](inflect: true)"), "2 gastos eliminados")
        XCTAssertEqual(inflected("^[\(2) row](inflect: true) skipped: credits, refunds or no usable date or amount."), "2 filas omitidas: abonos, reembolsos o sin fecha o importe válidos.")
        XCTAssertEqual(inflected("Added ^[\(2) expense](inflect: true), ^[\(1) budget](inflect: true), ^[\(3) exchange rate](inflect: true) and ^[\(1) month](inflect: true) of history."), "Añadido: 2 gastos, 1 presupuesto, 3 tipos de cambio y 1 mes de historial.")
    }
}
