import SwiftUI

/// The designated way to Monthlio Pro: first thing behind the gear for
/// everyone who hasn't bought it, a thank-you for everyone who has.
struct ProSection: View {
    @Environment(ProStore.self) private var pro
    @Environment(\.monthlioTint) private var tint
    /// Opens the paywall.
    var onUpgrade: () -> Void

    var body: some View {
        Section {
            if pro.isEntitled {
                Label("Monthlio Pro is unlocked", systemImage: "checkmark.seal.fill")
                    .accessibilityIdentifier("pro-unlocked")
            } else {
                Button(action: onUpgrade) {
                    HStack(spacing: 12) {
                        CategoryTile(color: tint, symbol: "sparkles", glyph: .white, font: .subheadline.weight(.semibold))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Get Monthlio Pro")
                                .font(.headline)
                            Text(pitch)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .tint(.primary)
                .accessibilityIdentifier("pro-upgrade")
            }
        } footer: {
            Text(pro.isEntitled ? String(localized: "Thanks for supporting Monthlio.") : String(localized: "Everything else in Monthlio is free."))
        }
    }

    private var pitch: String {
        let pitch = String(localized: "iCloud sync, custom colors, icons and tints, CSV export and Family Sharing.")
        guard let product = pro.product else { return pitch }
        return pitch + " " + String(localized: "One-time purchase, \(product.displayPrice).")
    }
}
