import SwiftUI

/// The red footnote under a reminder control when the system permission is
/// missing, with the shortcut into the app's notification settings. The
/// expense form and Settings show it with their own wording.
struct NotificationsDeniedFooter: View {
    @Environment(\.openURL) private var openURL
    let message: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message)
                .font(.footnote)
                .foregroundStyle(.red)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
            }
            .font(.footnote.weight(.semibold))
        }
    }
}

extension View {
    /// Clears `denied` as soon as the permission stops being denied, e.g.
    /// on coming back from iOS Settings, so the red notice goes with it
    /// instead of waiting for the next toggle.
    func clearsNotificationsDenied(_ denied: Binding<Bool>) -> some View {
        onChange(of: NotificationScheduler.shared.authorization) { _, status in
            if status != .denied { denied.wrappedValue = false }
        }
    }
}
