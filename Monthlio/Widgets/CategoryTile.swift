import SwiftUI
import WidgetKit

/// The rounded square with a symbol that starts every category row: 32
/// points in the app's lists, smaller in the widget. The glyph is light or
/// dark by the tile color's luminance (`Color.glyphColor`), so that rule
/// and the shape live here once; the widget target compiles this file too.
struct CategoryTile: View {
    let color: Color
    let symbol: String
    var size: CGFloat = 32
    /// Overrides the luminance rule, for a tile whose glyph must stay white.
    var glyph: Color?
    /// Overrides the glyph's font.
    var font: Font?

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

    /// The app's square grows with its glyph: at accessibility sizes the
    /// subheadline glyph grew and the 32 points didn't, and it spilled out
    /// of the tile in every list, legend and budget row. The widget's
    /// compact tiles keep their fixed sizes.
    @ScaledMetric(relativeTo: .subheadline) private var scale: CGFloat = 1
    private var side: CGFloat { isCompact ? size : size * scale }

    var body: some View {
        Image(systemName: symbol)
            .font(font ?? (isCompact ? .system(size: size * 0.5, weight: .semibold) : .subheadline))
            .foregroundStyle(glyph ?? color.glyphColor)
            // In a widget's tinted mode the glyph takes the tint while the
            // square stays plain, so the row keeps its hierarchy; no effect
            // in the app.
            .widgetAccentable()
            .frame(width: side, height: side)
            .background(color, in: RoundedRectangle(cornerRadius: isCompact ? size * 0.28 : 8 * scale))
            .accessibilityHidden(true)
    }
}
