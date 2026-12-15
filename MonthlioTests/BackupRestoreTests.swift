import SwiftData
import UniformTypeIdentifiers
import XCTest
@testable import Monthlio

@MainActor
final class BackupRestoreTests: XCTestCase {
    private var containers: [ModelContainer] = []
    private var directory: URL!

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory.appending(path: "restore-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        containers = []
        try? FileManager.default.removeItem(at: directory)
        try await super.tearDown()
    }

    private func makeContext() throws -> ModelContext {
        let container = try TestContainer.make()
        containers.append(container)
        return container.mainContext
    }

    private func writeBackup(named name: String, expenses: Int = 1) throws -> URL {
        let source = try makeContext()
        for index in 0..<expenses {
            source.insert(Expense(name: "Row \(index)", amount: 10, category: .other))
        }
        try source.save()
        let url = directory.appending(path: name)
        try BackupService.data(from: source).write(to: url)
        return url
    }

    /// The picker filtered on JSON, which showed every JSON file on the
    /// device, and Mail offered no "Open in Monthlio": the backup had no
    /// type of its own.
    func testABackupHasItsOwnTypeUnderItsOwnExtension() {
        XCTAssertEqual(UTType.monthlioBackup.identifier, "com.monthlio.backup")
        XCTAssertTrue(UTType.monthlioBackup.conforms(to: .json), "still JSON, so anything that reads JSON reads it")
        XCTAssertEqual(UTType.monthlioBackup.preferredFilenameExtension, BackupDocument.fileExtension, "the declaration in Info.plist and the code agree")
        XCTAssertEqual(BackupDocument.fileName(for: Date(timeIntervalSince1970: 1_800_000_000)).split(separator: ".").last.map(String.init), "monthliobackup")
        XCTAssertEqual(BackupFileDocument.writableContentTypes, [.monthlioBackup, .monthlioSealedBackup], "plain, and sealed with a passphrase")
        XCTAssertEqual(UTType.monthlioSealedBackup.preferredFilenameExtension, BackupDocument.sealedFileExtension)
        XCTAssertTrue(BackupFileDocument.readableContentTypes.contains(.json), "backups made before the type was declared end in .json")
    }

    func testAnEmptyUnsyncedStoreTakesTheBackupWithoutAsking() throws {
        let url = try writeBackup(named: "Monthlio Backup.monthliobackup", expenses: 2)
        let target = try makeContext()

        guard case .restored(let notice) = BackupRestore.offer(url, in: target, syncing: false) else { return XCTFail("expected a silent restore") }

        XCTAssertEqual(notice.title, "Restore complete")
        XCTAssertEqual(try target.fetchCount(FetchDescriptor<Expense>()), 2)
    }

    /// With sync on, the first iCloud import may still be arriving and a
    /// silent replace would double it; and a store with data is asked.
    func testASyncedOrFilledStoreIsAskedReplaceOrMerge() throws {
        let url = try writeBackup(named: "Monthlio Backup.monthliobackup")
        let empty = try makeContext()
        guard case .ask(let document) = BackupRestore.offer(url, in: empty, syncing: true) else { return XCTFail("expected a question") }
        XCTAssertEqual(document.expenses.count, 1)
        XCTAssertEqual(try empty.fetchCount(FetchDescriptor<Expense>()), 0, "nothing written until the answer")

        let filled = try makeContext()
        filled.insert(Expense(name: "Rent", amount: 1850, category: .housing))
        try filled.save()
        guard case .ask = BackupRestore.offer(url, in: filled, syncing: false) else { return XCTFail("expected a question") }
        XCTAssertEqual(try filled.fetchCount(FetchDescriptor<Expense>()), 1)
    }

    func testAFileThatIsNotABackupIsReportedAndNothingChanges() throws {
        let url = directory.appending(path: "notes.json")
        try Data("{\"hello\": 1}".utf8).write(to: url)
        let target = try makeContext()
        target.insert(Expense(name: "Rent", amount: 1850, category: .housing))
        try target.save()

        guard case .failed(let notice) = BackupRestore.offer(url, in: target, syncing: false) else { return XCTFail("expected a failure") }

        XCTAssertEqual(notice.title, "Couldn't restore")
        XCTAssertEqual(try target.fetchCount(FetchDescriptor<Expense>()), 1)

        guard case .failed(let missing) = BackupRestore.offer(directory.appending(path: "gone.monthliobackup"), in: target, syncing: false) else { return XCTFail("expected a failure") }
        XCTAssertEqual(missing.title, "Couldn't open the file")
    }

    /// What was here goes to the automatic backups before a restore replaces
    /// it, in case this was the wrong file.
    func testARestoreSavesACopyOfWhatWasThereFirst() throws {
        let backupsDirectory = directory.appending(path: "Backups")
        let previous = AutomaticBackups.directory
        AutomaticBackups.directory = backupsDirectory
        defer { AutomaticBackups.directory = previous }
        let url = try writeBackup(named: "Monthlio Backup.monthliobackup", expenses: 2)
        let target = try makeContext()
        target.insert(Expense(name: "Rent", amount: 1850, category: .housing))
        try target.save()
        let document = try BackupService.decode(try Data(contentsOf: url))

        let notice = BackupRestore.perform(document, mode: .replace, in: target)

        XCTAssertEqual(notice.title, "Restore complete")
        XCTAssertEqual(try target.fetchCount(FetchDescriptor<Expense>()), 2)
        let copies = AutomaticBackups.files(in: backupsDirectory)
        XCTAssertEqual(copies.count, 1)
        XCTAssertEqual(try BackupService.decode(try Data(contentsOf: copies[0].url)).expenses.map(\.name), ["Rent"])
    }

    /// Mail, Messages and AirDrop leave a copy in Documents/Inbox that is
    /// the app's to delete; a file anywhere else is the user's.
    func testACopyLeftInTheInboxIsDeletedOnceReadAndNothingElseIs() throws {
        let inbox = directory.appending(path: "Documents/Inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let handed = inbox.appending(path: "Monthlio Backup.monthliobackup")
        try Data("{}".utf8).write(to: handed)
        let kept = directory.appending(path: "Documents/Monthlio Backup.monthliobackup")
        try Data("{}".utf8).write(to: kept)

        XCTAssertTrue(BackupRestore.isInInbox(handed))
        XCTAssertFalse(BackupRestore.isInInbox(kept))
        XCTAssertFalse(BackupRestore.isInInbox(URL(filePath: "/Inbox/x.monthliobackup")), "an Inbox at the root is not the Documents one")

        XCTAssertEqual(try BackupRestore.read(handed), Data("{}".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: handed.path), "the Inbox copy is gone")
        XCTAssertEqual(try BackupRestore.read(kept), Data("{}".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
    }
}
