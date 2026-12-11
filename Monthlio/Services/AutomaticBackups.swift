import Foundation
import os
import SwiftData

private let log = Logger(subsystem: "com.monthlio.app", category: "backups")

/// Backups the app writes by itself, to Documents/Backups, where the Files
/// app shows them (Info.plist: UIFileSharingEnabled): once a week while
/// the app is used, and before a restore or an erase replaces what is
/// here. The last ten are kept. Backups were manual and sync is paid, so a
/// lost phone without either was a total loss; the format already existed
/// and is small.
@MainActor
enum AutomaticBackups {
    nonisolated static let keepCount = 10
    /// The time between weekly backups.
    nonisolated static let interval: TimeInterval = 7 * 24 * 60 * 60
    /// When the last weekly backup was written; a device setting.
    nonisolated static let lastWeeklyKey = "backups.lastWeekly"

    /// Why a backup is being written. Logged; the file name does not say.
    enum Reason: String, Equatable {
        case weekly, beforeRestore, beforeErase
    }

    /// Documents/Backups. A UI test run (-MonthlioInMemory) points it at a
    /// temporary folder in `MonthlioApp.init`, so the device's backups are
    /// left alone; `nonisolated(unsafe)` as the other launch-time constants.
    nonisolated(unsafe) static var directory: URL = URL.documentsDirectory.appending(path: "Backups")

    struct File: Identifiable, Equatable {
        let url: URL
        let modified: Date
        let bytes: Int64
        var id: String { url.path }
    }

    /// The backups in `directory`, newest first.
    static func files(in directory: URL = directory) -> [File] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) else { return [] }
        return urls
            .filter { $0.pathExtension == BackupDocument.fileExtension }
            .compactMap { url -> File? in
                guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
                return File(url: url, modified: values.contentModificationDate ?? .distantPast, bytes: Int64(values.fileSize ?? 0))
            }
            .sorted { $0.modified > $1.modified }
    }

    /// A week has passed since the last weekly backup, there has never been
    /// one, or the clock has gone backwards past it.
    static func isDue(now: Date = .now, defaults: UserDefaults = SyncPreference.standard) -> Bool {
        guard let last = defaults.object(forKey: lastWeeklyKey) as? Date else { return true }
        return !(0..<interval).contains(now.timeIntervalSince(last))
    }

    /// Writes the weekly backup when one is due and the store holds
    /// something. A failure is logged and tried again next time; nothing
    /// is put in the user's way for a copy they did not ask for.
    @discardableResult
    static func writeIfDue(from context: ModelContext, now: Date = .now, defaults: UserDefaults = SyncPreference.standard, directory: URL = directory) -> File? {
        guard isDue(now: now, defaults: defaults) else { return nil }
        do {
            guard let file = try write(from: context, reason: .weekly, now: now, directory: directory) else { return nil }
            defaults.set(now, forKey: lastWeeklyKey)
            return file
        } catch {
            log.error("The weekly backup failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Writes a backup now, named for the moment, and drops the oldest
    /// beyond `keepCount`. Nothing is written for an empty store.
    @discardableResult
    static func write(from context: ModelContext, reason: Reason, now: Date = .now, directory: URL = directory) throws -> File? {
        guard !BackupService.isEmpty(context) else { return nil }
        let data = try BackupService.data(from: context)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: BackupDocument.fileName(for: now, withTime: true))
        try data.write(to: url, options: .atomic)
        // The listing sorts by this; it is the moment in the name.
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
        prune(in: directory)
        log.notice("Wrote a \(reason.rawValue, privacy: .public) backup of \(data.count, privacy: .public) bytes")
        return File(url: url, modified: now, bytes: Int64(data.count))
    }

    /// Removes the oldest beyond `count`.
    static func prune(in directory: URL = directory, keeping count: Int = keepCount) {
        for file in files(in: directory).dropFirst(count) {
            try? FileManager.default.removeItem(at: file.url)
        }
    }

    static func delete(_ file: File) throws {
        try FileManager.default.removeItem(at: file.url)
    }
}
