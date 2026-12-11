import Foundation
import LocalAuthentication
import Observation
import SwiftUI

enum AuthenticationOutcome: Equatable {
    case success
    /// The user dismissed the prompt; not an error, and not a reason to re-prompt.
    case cancelled
    case failed(String)
}

/// Abstracts LocalAuthentication so the lock state machine can be tested.
/// Main-actor isolated, like AppLockService: the prompt is UI.
@MainActor
protocol Authenticating {
    var biometryName: String { get }
    /// SF Symbol matching `biometryName`. Defaults to Face ID's glyph.
    var biometrySymbol: String { get }
    var canAuthenticate: Bool { get }
    func authenticate(reason: String) async -> AuthenticationOutcome
}

extension Authenticating {
    var biometrySymbol: String { "faceid" }
}

/// Face ID / Touch ID with device passcode fallback.
struct DeviceAuthenticator: Authenticating {
    /// Read once: the lock screen and Settings read the name and symbol in
    /// their bodies, and each read ran a policy evaluation. The biometric
    /// hardware does not change while the app runs; whether a passcode is
    /// set can, so `canAuthenticate` still asks every time.
    private let biometryType: LABiometryType

    init() {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
        biometryType = context.biometryType
    }

    var biometryName: String {
        switch biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return String(localized: "Passcode")
        }
    }

    var biometrySymbol: String {
        switch biometryType {
        case .touchID: return "touchid"
        case .opticID: return "opticid"
        case .faceID: return "faceid"
        default: return "lock.fill"
        }
    }

    var canAuthenticate: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    func authenticate(reason: String) async -> AuthenticationOutcome {
        let context = LAContext()
        context.localizedCancelTitle = String(localized: "Cancel")
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) ? .success : .failed(Self.genericFailure)
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .systemCancel, .appCancel, .userFallback:
                return .cancelled
            case .passcodeNotSet:
                return .failed(String(localized: "Set a device passcode in Settings to unlock Monthlio."))
            default:
                return .failed(Self.genericFailure)
            }
        } catch {
            return .failed(Self.genericFailure)
        }
    }

    private static var genericFailure: String {
        String(localized: "Couldn't verify it's you. Try again.")
    }
}

/// Locks the app when it leaves the foreground and gates it behind
/// biometrics or passcode on return.
@MainActor
@Observable
final class AppLockService {
    private(set) var isLocked: Bool
    private(set) var isAuthenticating = false
    private(set) var lastError: String?
    /// The prompt the first activation after a lock runs by itself; tests
    /// await it instead of sleeping.
    private(set) var autoPrompt: Task<Void, Never>?

    var isEnabled: Bool {
        didSet { if !isEnabled { isLocked = false } }
    }

    /// Seconds after leaving the app within which coming back skips the
    /// prompt. Zero locks on every return. The switcher snapshot is still
    /// covered, because the app locks the moment it leaves.
    var gracePeriod: TimeInterval
    /// The grace is measured on a clock that only moves forward and keeps
    /// running through sleep. Measured on the wall clock, setting the
    /// device's clock back (someone holding the already-unlocked phone, or
    /// an automatic correction while backgrounded) made the elapsed time
    /// negative, which passed the check and unlocked without a prompt, even
    /// with Immediately. Injected so tests can move time.
    var monotonicNow: () -> ContinuousClock.Instant = { ContinuousClock.now }

    /// Set when the app locks; consumed by the first return to `.active`.
    /// The biometric prompt itself bounces the scene inactive→active, so
    /// without this a cancelled prompt would re-prompt forever.
    private var pendingAutoUnlock: Bool
    private var backgroundedAt: ContinuousClock.Instant?
    private let authenticator: Authenticating

    /// `startsLocked` false begins an enabled lock in the unlocked state, as
    /// after a successful unlock; the UI tests use it to exercise the leave
    /// and return path without a biometric prompt.
    init(isEnabled: Bool, gracePeriod: TimeInterval = 0, startsLocked: Bool = true, authenticator: Authenticating = DeviceAuthenticator()) {
        self.isEnabled = isEnabled
        self.isLocked = isEnabled && startsLocked
        self.pendingAutoUnlock = isEnabled && startsLocked
        self.gracePeriod = gracePeriod
        self.authenticator = authenticator
    }

    var biometryName: String { authenticator.biometryName }
    var biometrySymbol: String { authenticator.biometrySymbol }
    var canAuthenticate: Bool { authenticator.canAuthenticate }

    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .background:
            lockIfEnabled()
        case .active:
            guard isLocked else { return }
            if let backgroundedAt, isWithinGrace(since: backgroundedAt) {
                // A quick hop to another app and back: no prompt.
                isLocked = false
                pendingAutoUnlock = false
                self.backgroundedAt = nil
                return
            }
            if pendingAutoUnlock {
                pendingAutoUnlock = false
                autoPrompt = Task { await unlock() }
            }
        default:
            break
        }
    }

    /// Only a forward elapsed time inside a finite, positive grace counts;
    /// anything else (a clock that went backwards, a grace of zero) means
    /// the grace has expired.
    private func isWithinGrace(since start: ContinuousClock.Instant) -> Bool {
        guard gracePeriod.isFinite, gracePeriod > 0 else { return false }
        let elapsed = start.duration(to: monotonicNow())
        return elapsed >= .zero && elapsed < .seconds(gracePeriod)
    }

    func lockIfEnabled() {
        guard isEnabled else { return }
        // The grace period is measured from an authenticated session only:
        // leaving while still locked (a cancelled prompt) must not let a
        // quick return in without authenticating.
        backgroundedAt = isLocked ? nil : monotonicNow()
        isLocked = true
        pendingAutoUnlock = true
        lastError = nil
    }

    func unlock() async {
        guard isLocked, !isAuthenticating else { return }
        isAuthenticating = true
        defer { isAuthenticating = false }

        switch await authenticator.authenticate(reason: String(localized: "Unlock Monthlio")) {
        case .success:
            isLocked = false
            lastError = nil
        case .cancelled:
            lastError = nil
        case .failed(let message):
            lastError = message
        }
    }

    /// One-off confirmation used before turning the lock on.
    func verify(reason: String) async -> Bool {
        await authenticator.authenticate(reason: reason) == .success
    }
}
