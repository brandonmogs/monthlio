import CommonCrypto
import CryptoKit
import Foundation

/// A backup sealed with a passphrase: the backup JSON under AES-GCM, with
/// the key drawn from the passphrase through PBKDF2 (HMAC-SHA256, a salt
/// per file, 600,000 rounds, so a guess costs a moment) and then HKDF.
/// The file is JSON itself, an envelope naming the format, the version,
/// the rounds and the salt, so a wrong passphrase is told from a damaged
/// file and a later version can raise the rounds without a new format.
enum BackupCipher {
    static let format = "monthlio-sealed-backup"
    static let currentVersion = 1
    static let defaultRounds: UInt32 = 600_000
    static let saltLength = 16
    static let minimumPassphraseLength = 8

    struct Envelope: Codable, Equatable {
        var format: String = BackupCipher.format
        var version: Int = BackupCipher.currentVersion
        var rounds: UInt32
        var salt: Data
        /// Nonce, ciphertext and tag, as `AES.GCM.SealedBox.combined`.
        var sealed: Data
    }

    private struct Header: Decodable {
        let format: String
    }

    enum Error: LocalizedError, Equatable {
        case notSealed
        case unsupportedVersion(Int)
        case wrongPassphrase
        case damaged
        case passphraseTooShort

        var errorDescription: String? {
            switch self {
            case .notSealed: String(localized: "This file isn't a sealed backup.")
            case .unsupportedVersion: String(localized: "This backup was sealed by a newer version of Monthlio. Update the app to open it.")
            case .wrongPassphrase: String(localized: "That passphrase doesn't open this backup.")
            case .damaged: String(localized: "The sealed backup is damaged and can't be opened.")
            case .passphraseTooShort: String(localized: "The passphrase needs at least ^[\(BackupCipher.minimumPassphraseLength) character](inflect: true).")
            }
        }
    }

    /// Whether `data` is a sealed backup's envelope.
    static func isSealed(_ data: Data) -> Bool {
        (try? JSONDecoder().decode(Header.self, from: data))?.format == format
    }

    static func seal(_ plaintext: Data, passphrase: String, rounds: UInt32 = defaultRounds) throws -> Data {
        guard passphrase.count >= minimumPassphraseLength else { throw Error.passphraseTooShort }
        let salt = Data((0..<saltLength).map { _ in UInt8.random(in: .min ... .max) })
        let key = try key(from: passphrase, salt: salt, rounds: rounds)
        guard let combined = try AES.GCM.seal(plaintext, using: key).combined else { throw Error.damaged }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(Envelope(rounds: rounds, salt: salt, sealed: combined))
    }

    static func open(_ data: Data, passphrase: String) throws -> Data {
        guard isSealed(data) else { throw Error.notSealed }
        let envelope: Envelope
        do {
            envelope = try JSONDecoder().decode(Envelope.self, from: data)
        } catch {
            throw Error.damaged
        }
        guard envelope.version <= currentVersion else { throw Error.unsupportedVersion(envelope.version) }
        let key = try key(from: passphrase, salt: envelope.salt, rounds: envelope.rounds)
        do {
            return try AES.GCM.open(AES.GCM.SealedBox(combined: envelope.sealed), using: key)
        } catch CryptoKitError.authenticationFailure {
            throw Error.wrongPassphrase
        } catch {
            throw Error.damaged
        }
    }

    /// The key for a passphrase and a file's salt. The passphrase is taken
    /// in its composed form, so an accent typed two ways is one passphrase.
    static func key(from passphrase: String, salt: Data, rounds: UInt32) throws -> SymmetricKey {
        guard rounds > 0, !salt.isEmpty else { throw Error.damaged }
        let password = passphrase.precomposedStringWithCanonicalMapping
        var stretched = [UInt8](repeating: 0, count: 32)
        let status = salt.withUnsafeBytes { saltBytes in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2),
                password, password.utf8.count,
                saltBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds,
                &stretched, stretched.count
            )
        }
        guard status == Int32(kCCSuccess) else { throw Error.damaged }
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: stretched), salt: salt, info: Data("monthlio-sealed-backup-v1".utf8), outputByteCount: 32)
    }
}
