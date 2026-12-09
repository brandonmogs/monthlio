import Foundation
import Observation

/// Whether this device is signed in to iCloud, read once and kept fresh
/// from `NSUbiquityIdentityDidChange`. `ubiquityIdentityToken` is a file
/// coordination call; Settings and the empty state used to make it on
/// every render.
@MainActor
@Observable
final class ICloudAccount {
    static let shared = ICloudAccount()

    private(set) var isSignedIn: Bool
    @ObservationIgnored private let fileManager: FileManager
    @ObservationIgnored private let center: NotificationCenter
    /// The observation, removed when the account goes away. Boxed so the
    /// nonisolated deinit may read it: the token only ever goes back to the
    /// center that issued it.
    @ObservationIgnored private var observer: ObserverToken?

    private struct ObserverToken: @unchecked Sendable {
        let value: any NSObjectProtocol
    }

    init(fileManager: FileManager = .default, center: NotificationCenter = .default) {
        self.fileManager = fileManager
        self.center = center
        isSignedIn = fileManager.ubiquityIdentityToken != nil
        observer = ObserverToken(value: center.addObserver(forName: .NSUbiquityIdentityDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        })
    }

    deinit {
        if let observer { center.removeObserver(observer.value) }
    }

    /// Re-reads the token; the notification calls this.
    func refresh() {
        isSignedIn = fileManager.ubiquityIdentityToken != nil
    }
}
