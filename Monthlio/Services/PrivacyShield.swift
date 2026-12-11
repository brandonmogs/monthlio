import SwiftUI
import UIKit

/// Hosts the lock screen and the app-switcher blur in their own window
/// above everything else, including sheets and alerts. A SwiftUI overlay
/// can't do that: presentations live in a layer above the root view.
@MainActor
final class PrivacyShield {
    enum Mode: Equatable {
        case hidden
        case blurred
        case locked
    }

    private var window: UIWindow?
    private var mode: Mode = .hidden

    /// What the shield shows for the app's state. The blur covers the
    /// app-switcher snapshot and the inactive moment on the way there, but
    /// not the app's own system presentations: the share sheet and the
    /// Files pickers move the scene to inactive while they are up, and a
    /// blur at alert level over them covered the picker and dropped its
    /// keyboard. In the background the blur always stands, picker or not.
    static func mode(locked: Bool, enabled: Bool, phase: ScenePhase, presentingSystemUI: Bool) -> Mode {
        if locked { return .locked }
        guard enabled else { return .hidden }
        switch phase {
        case .active: return .hidden
        case .inactive: return presentingSystemUI ? .hidden : .blurred
        default: return .blurred
        }
    }

    /// Whether one of the app's windows has a system view up: a Files
    /// picker (fileImporter, fileExporter) or the share sheet (ShareLink).
    /// Checked by class and by class name, since the system presents them
    /// through private subclasses.
    static func isPresentingSystemUI() -> Bool {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows where !window.isHidden {
                var presented = window.rootViewController?.presentedViewController
                while let controller = presented {
                    if isSystemPresentation(controller) { return true }
                    presented = controller.presentedViewController
                }
            }
        }
        return false
    }

    static func isSystemPresentation(_ controller: UIViewController) -> Bool {
        if controller is UIDocumentPickerViewController || controller is UIActivityViewController { return true }
        let name = String(describing: type(of: controller))
        return name.contains("DocumentPicker") || name.contains("ActivityViewController")
    }

    func update(to newMode: Mode, lock: AppLockService) {
        guard newMode != mode else { return }

        switch newMode {
        case .hidden:
            // Hand key status back so text fields raise the keyboard again.
            if let main = activeScene()?.windows.first(where: { $0 !== window && !$0.isHidden }) {
                main.makeKey()
            }
            window?.isHidden = true
            window = nil
            mode = .hidden
        case .blurred, .locked:
            // Recorded only once the window exists, so a failed lookup is
            // retried on the next change instead of leaving the shield down.
            guard let scene = activeScene() else { return }
            let content: AnyView = newMode == .locked
                ? AnyView(LockScreenView().environment(lock))
                : AnyView(BlurShieldView())
            let host = UIHostingController(rootView: content)
            host.view.backgroundColor = .clear
            host.view.accessibilityViewIsModal = true

            let window = window ?? UIWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            window.rootViewController = host
            window.isHidden = false
            self.window = window
            mode = newMode

            // Drop the keyboard in both modes: it floats above every window,
            // and the app-switcher snapshot is taken while blurred.
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            if newMode == .locked {
                window.makeKey()
            }
        }
    }

    private func activeScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive } ?? scenes.first
    }
}

/// Opaque enough that the app-switcher snapshot shows nothing useful.
private struct BlurShieldView: View {
    var body: some View {
        Rectangle()
            .fill(.thickMaterial)
            .ignoresSafeArea()
            .overlay {
                Image(systemName: "lock.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
            }
    }
}
