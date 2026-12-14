import SwiftData
import XCTest
@testable import Monthlio

@MainActor
final class BackupCipherTests: XCTestCase {
    private var container: ModelContainer?

    override func tearDown() async throws {
        container = nil
        try await super.tearDown()
    }

    func testASealedBackupOpensWithItsPassphraseAndNotAnother() throws {
        let container = try TestContainer.make()
        self.container = container
        let context = container.mainContext
        context.insert(Expense(name: "Rent", amount: 1850, currencyCode: "USD", category: .housing, dueDay: 1))
        try context.save()
        let plain = try BackupService.data(from: context)

        let sealed = try BackupCipher.seal(plain, passphrase: "correct horse battery", rounds: 1_000)
        XCTAssertTrue(BackupCipher.isSealed(sealed))
        XCTAssertFalse(BackupCipher.isSealed(plain))
        XCTAssertFalse(String(decoding: sealed, as: UTF8.self).contains("Rent"), "nothing of the backup shows through")
        let envelope = try JSONDecoder().decode(BackupCipher.Envelope.self, from: sealed)
        XCTAssertEqual(envelope.format, "monthlio-sealed-backup")
        XCTAssertEqual(envelope.version, 1)
        XCTAssertEqual(envelope.rounds, 1_000)
        XCTAssertEqual(envelope.salt.count, BackupCipher.saltLength)

        let opened = try BackupCipher.open(sealed, passphrase: "correct horse battery")
        XCTAssertEqual(try BackupService.decode(opened), try BackupService.decode(plain))
        XCTAssertEqual(try BackupService.decode(opened).expenses.first?.name, "Rent")

        XCTAssertThrowsError(try BackupCipher.open(sealed, passphrase: "correct horse batter")) {
            XCTAssertEqual($0 as? BackupCipher.Error, .wrongPassphrase)
        }
        XCTAssertThrowsError(try BackupCipher.open(plain, passphrase: "correct horse battery")) {
            XCTAssertEqual($0 as? BackupCipher.Error, .notSealed)
        }
        XCTAssertThrowsError(try BackupCipher.seal(plain, passphrase: "short", rounds: 1_000)) {
            XCTAssertEqual($0 as? BackupCipher.Error, .passphraseTooShort)
        }

        let again = try BackupCipher.seal(plain, passphrase: "correct horse battery", rounds: 1_000)
        XCTAssertNotEqual(again, sealed, "a salt per file: the same backup seals differently each time")

        var tampered = envelope
        tampered.sealed[tampered.sealed.count / 2] ^= 0xFF
        XCTAssertThrowsError(try BackupCipher.open(try JSONEncoder().encode(tampered), passphrase: "correct horse battery"), "a changed byte fails the tag")
        var newer = envelope
        newer.version = 99
        XCTAssertThrowsError(try BackupCipher.open(try JSONEncoder().encode(newer), passphrase: "correct horse battery")) {
            XCTAssertEqual($0 as? BackupCipher.Error, .unsupportedVersion(99))
        }
    }

    func testThePassphraseIsOneWhicheverWayItsAccentsWereTyped() throws {
        let composed = "caf\u{E9} au lait"
        let decomposed = "cafe\u{301} au lait"
        let sealed = try BackupCipher.seal(Data("hello".utf8), passphrase: composed, rounds: 1_000)
        XCTAssertEqual(try BackupCipher.open(sealed, passphrase: decomposed), Data("hello".utf8))
    }

    /// A sealed file picked or opened from Mail is offered as locked, and
    /// the flow asks for the passphrase before anything else.
    func testASealedFileIsOfferedLocked() throws {
        let container = try TestContainer.make()
        self.container = container
        let sealed = try BackupCipher.seal(Data("{}".utf8), passphrase: "correct horse battery", rounds: 1_000)
        let url = FileManager.default.temporaryDirectory.appending(path: "sealed-\(UUID().uuidString).monthliosealed")
        try sealed.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        guard case .locked(let data) = BackupRestore.offer(url, in: container.mainContext, syncing: true) else {
            return XCTFail("a sealed file is offered locked")
        }
        XCTAssertEqual(data, sealed)
        XCTAssertEqual(BackupDocument.fileName(for: Date(timeIntervalSince1970: 1_765_000_000), sealed: true).hasSuffix(".monthliosealed"), true)
    }
}
