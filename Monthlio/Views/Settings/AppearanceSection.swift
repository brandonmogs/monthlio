import SwiftUI

/// The app icon and the tint, Pro perks: everyone sees the choices, and
/// a tap without Pro opens the paywall. The icon is iOS's own setting;
/// the tint is a device setting.
struct AppearanceSection: View {
    @Environment(ProStore.self) private var pro
    @Environment(\.monthlioTint) private var tint
    @AppStorage(DeviceSettings.tintKey, store: SyncPreference.standard) private var tintValue = AppTint.green.rawValue
    @State private var icon = AppIconOption.current()
    @State private var notice: DataNotice?
    /// Opens the paywall.
    var onUpgrade: () -> Void

    /// A Mac running the iPad app has no alternate icons, so it gets the
    /// tint alone rather than a row of icons that only ever fails.
    private var offersIcons: Bool { !ProcessInfo.processInfo.isiOSAppOnMac }

    var body: some View {
        Section {
            if offersIcons {
                VStack(alignment: .leading, spacing: 10) {
                    Text("App icon")
                        .font(.subheadline.weight(.medium))
                    HStack(alignment: .top, spacing: 18) {
                        ForEach(AppIconOption.allCases) { option in
                            Button {
                                choose(option)
                            } label: {
                                VStack(spacing: 6) {
                                    Image(option.previewName)
                                        .resizable()
                                        .frame(width: 56, height: 56)
                                        .clipShape(RoundedRectangle(cornerRadius: 12.5, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12.5, style: .continuous)
                                                .strokeBorder(option == icon ? tint : .clear, lineWidth: 2.5)
                                        )
                                    Text(option.title)
                                        .font(.caption2)
                                        .foregroundStyle(option == icon ? .primary : .secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(option.title))
                            .accessibilityAddTraits(option == icon ? .isSelected : [])
                            .accessibilityIdentifier("icon-\(option.rawValue)")
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Tint")
                    .font(.subheadline.weight(.medium))
                HStack(spacing: 14) {
                    ForEach(AppTint.allCases) { option in
                        Button {
                            choose(option)
                        } label: {
                            Circle()
                                .fill(option.color)
                                .frame(width: 32, height: 32)
                                .overlay {
                                    if option.rawValue == tintValue {
                                        Image(systemName: "checkmark")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(option.title))
                        .accessibilityAddTraits(option.rawValue == tintValue ? .isSelected : [])
                        .accessibilityIdentifier("tint-\(option.rawValue)")
                    }
                }
            }
            .padding(.vertical, 4)
        } header: {
            HStack {
                Text("Appearance")
                if !pro.isEntitled { ProBadge() }
            }
        } footer: {
            if offersIcons {
                Text("The icon and the tint stay on this device.")
            } else {
                Text("The tint stays on this device.")
            }
        }
        .dataNoticeAlert($notice)
    }

    private func choose(_ option: AppIconOption) {
        guard pro.isEntitled else { return onUpgrade() }
        guard option != icon else { return }
        Task {
            do {
                try await AppIconOption.apply(option)
                icon = option
                Haptics.selection()
            } catch {
                Haptics.warning()
                notice = DataNotice(title: String(localized: "Couldn't change the icon"), message: Text(error.localizedDescription))
            }
        }
    }

    private func choose(_ option: AppTint) {
        guard pro.isEntitled else { return onUpgrade() }
        tintValue = option.rawValue
        Haptics.selection()
    }
}
