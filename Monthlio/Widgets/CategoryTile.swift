import SwiftUI

/// The rounded square with a symbol that starts every category row: 32
/// points in the app's lists, smaller in the widget. The glyph is light or
/// dark by the tile color's luminance (`Color.glyphColor`), so that rule
/// and the shape live here once; the widget target compiles this file too.
struct CategoryTile: View {
    let color: Color
    let symbol: String
    var size: CGFloat = 32
    /// Overrides the luminance rule, for a tile whose glyph must stay white.
    var glyph: Color? = nil
    /// Overrides the glyph's font.
    var font: Font? = nil

    init(color: Color, symbol: String, size: CGFloat = 32, glyph: Color? = nil, font: Font? = nil) {
        self.color = color
        self.symbol = symbol
        self.size = size
        self.glyph = glyph
        self.font = font
    }

    /// A category's own color and symbol, or the custom color an expense has.
    init(category: ExpenseCategory, color: Color? = nil, size: CGFloat = 32) {
        self.init(color: color ?? category.color, symbol: category.symbol, size: size)
    }

    /// The widget's 22- and 26-point tiles scale the glyph and the corners
    /// with the size; the app's 32-point tile keeps a text style so the
    /// glyph follows Dynamic Type like the row beside it.
    private var isCompact: Bool { size < 32 }

    var body: some View {
        Image(systemName: symbol)
            .font(font ?? (isCompact ? .system(size: size * 0.5, weight: .semibold) : .subheadline))
            .foregroundStyle(glyph ?? color.glyphColor)
            .frame(width: size, height: size)
            .background(color, in: RoundedRectangle(cornerRadius: isCompact ? size * 0.28 : 8))
            .accessibilityHidden(true)
    }
}
