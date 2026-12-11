import CloudKit
import Foundation
import Observation

/// What CloudKit says about the account: the one thing the app asks of it.
@MainActor
protocol AccountStatusProviding {
    func accountStatus() async throws -> CKAccountStatus
}

extension CKContainer: AccountStatusProviding {}

/// Whether this device's iCloud account can hold the app's data, asked of
/// CloudKit once at launch and again on `CKAccountChanged`. Until now the
/// answer came from `FileManager.ubiquityIdentityToken`, which belongs to
/// iCloud Drive: with iCloud Drive turned off for the account, the token
/// is nil while the account is signed in and CloudKit works, so Settings
/// said "Sign in to iCloud" under a sync toggle that worked, and the
/// restore card never appeared on a new device. CloudKit's answer takes a
/// moment, so the last one is kept in the preference store and shown
/// until the fresh one arrives.
@MainActor
@Observable
final class ICloudAccount {
    static let shared = ICloudAccount()

    nonisolated static let lastKnownKey = "icloud.accountAvailable"

    /// The account is signed in and available to CloudKit; the last
    /// known answer until the fresh one arrives.
    private(set) var isSignedIn: Bool
    @ObservationIgnored private let provider: any AccountStatusProviding
    @ObservationIgnored private let center: NotificationCenter
    @ObservationIgnored private let defaults: UserDefaults
    /// The observation, removed when the account goes away. Boxed so the
    /// nonisolated deinit may read it: the token only ever goes back to the
    /// center that issued it.
    @ObservationIgnored private var observer: ObserverToken?
    /// The question in flight, so a test can wait for the answer.
    @ObservationIgnored private(set) var refreshTask: Task<Void, Never>?

    private struct ObserverToken: @unchecked Sendable {
        let value: any NSObjectProtocol
    }

    init(provider: any AccountStatusProviding = CKContainer.default(), center: NotificationCenter = .default, defaults: UserDefaults = SyncPreference.standard) {
        self.provider = provider
        self.center = center
        self.defaults = defaults
        isSignedIn = defaults.bool(forKey: Self.lastKnownKey)
        observer = ObserverToken(value: center.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        })
        refresh()
    }

    deinit {
        if let observer { center.removeObserver(observer.value) }
    }

    /// Asks CloudKit again; the notification calls this. No answer (CloudKit
    /// itself unavailable) leaves the last one standing.
    func refresh() {
        refreshTask = Task { [weak self] in
            guard let self, let status = try? await provider.accountStatus() else { return }
            let available = status == .available
            if isSignedIn != available { isSignedIn = available }
            defaults.set(available, forKey: Self.lastKnownKey)
        }
    }
}
