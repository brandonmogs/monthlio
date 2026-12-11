import Foundation
import SwiftData
import os

private let log = Logger(subsystem: "com.monthlio.app", category: "store")

/// The data files the app kept instead of deleting: a store set aside when
/// it couldn't be opened (`default.store.broken-…`), a 1.3 group store
/// after its merge (`.merged-…`), and one whose rows were recovered
/// (`.recovered-…`). Until now they sat in the container with nothing to
/// be done about them: the app never offered to read a kept file again,
/// so rows set aside by a passing failure were lost to the user though
/// still on the device.
@MainActor
enum StoreRecovery {
    struct KeptFile: Identifiable, Equatable {
        /// The database; its `-wal` and `-shm` journals sit beside it.
        let url: URL
        /// "broken", "merged" or "recovered".
        let label: String
        /// When the database was last written: its rows are as of then.
        let modified: Date
        /// The database and its journals together.
        let bytes: Int64

        var id: String { url.path }
        /// Set aside because it wouldn't open, so it may hold rows no other
        /// file has. A merged or recovered file has given its rows up already.
        var isRecoverable: Bool { label == "broken" }
    }

    enum Failure: LocalizedError, Equatable {
        case cannotOpen(String?)

        var errorDescription: String? {
            switch self {
            case .cannotOpen(let reason):
                let lead = String(localized: "That file can't be read, so nothing could be recovered from it. It stays on this device.")
                return reason.map { "\(lead) (\($0))" } ?? lead
            }
        }
    }

    /// Where kept files can be: beside the app's store, and in the group
    /// container a 1.3 build wrote to.
    static var directories: [URL] {
        [MonthlioApp.storeURL.deletingLastPathComponent(), MonthlioApp.groupStoreURL?.deletingLastPathComponent()].compactMap { $0 }
    }

    /// Every kept database, newest first.
    static func keptFiles(in directories: [URL] = directories) -> [KeptFile] {
        let files = FileManager.default
        var kept: [KeptFile] = []
        for directory in directories {
            guard let names = try? files.contentsOfDirectory(atPath: directory.path) else { continue }
            for name in names where name.hasPrefix("default.store.") && !name.hasSuffix("-wal") && !name.hasSuffix("-shm") {
                // default.store.<label>-<stamp>
                let rest = name.dropFirst("default.store.".count)
                guard let dash = rest.firstIndex(of: "-"), dash > rest.startIndex else { continue }
                let url = directory.appending(path: name)
                let attributes = try? files.attributesOfItem(atPath: url.path)
                var bytes = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
                for suffix in ["-wal", "-shm"] {
                    bytes += ((try? files.attributesOfItem(atPath: url.path + suffix))?[.size] as? NSNumber)?.int64Value ?? 0
                }
                kept.append(KeptFile(url: url, label: String(rest[..<dash]), modified: attributes?[.modificationDate] as? Date ?? .distantPast, bytes: bytes))
            }
        }
        return kept.sorted { $0.modified > $1.modified }
    }

    /// Removes kept files and their journals. Only what `keptFiles` listed
    /// is ever removed: the live `default.store` has no dotted suffix.
    static func delete(_ files: [KeptFile]) throws {
        let manager = FileManager.default
        for file in files {
            for suffix in ["-wal", "-shm", ""] {
                let url = URL(fileURLWithPath: file.url.path + suffix)
                guard manager.fileExists(atPath: url.path) else { continue }
                try manager.removeItem(at: url)
            }
        }
    }

    static func totalBytes(_ files: [KeptFile]) -> Int64 {
        files.reduce(0) { $0 + $1.bytes }
    }

    /// Adds every row the kept file has and the store lacks (same UUID,
    /// category, rate or month), the way a 1.3 group store is merged, then
    /// renames the file `.recovered-…` so it isn't offered again. Nothing
    /// in the current store is changed or removed. The file is opened
    /// through the opener's ladder, never through CloudKit; a file that
    /// still won't open is left as it is and the error says so.
    @discardableResult
    static func recover(_ file: KeptFile, into context: ModelContext, now: Date = .now) throws -> RestoreSummary {
        let attempt = StoreOpener.openStore(at: file.url, cloud: false, schema: MonthlioApp.schema)
        guard let source = attempt.container else { throw Failure.cannotOpen(attempt.error?.localizedDescription) }
        let document = try BackupService.document(from: source.mainContext)
        let summary = try BackupService.restore(document, into: context, mode: .merge)
        log.notice("Recovered a kept store: \(summary.expensesAdded) expenses, \(summary.budgetsAdded) budgets, \(summary.ratesAdded) rates, \(summary.snapshotsAdded) months")
        let target = file.url.deletingLastPathComponent().appending(path: "default.store.recovered-\(MonthlioApp.fileStamp(now))")
        do {
            try MonthlioApp.moveStoreFiles(from: file.url, to: target)
        } catch {
            log.fault("Couldn't rename the recovered store: \(error.localizedDescription, privacy: .public)")
        }
        return summary
    }
}
