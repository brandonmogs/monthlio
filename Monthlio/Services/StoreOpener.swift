import CoreData
import Foundation
import SwiftData
import os

private let log = Logger(subsystem: "com.monthlio.app", category: "store")

/// Opens the app's store, falling back step by step so the app always
/// launches: the iCloud-backed container when sync is on and CloudKit
/// agrees, the local one otherwise; with the migration plan, then without
/// it for a store whose version matches none in the plan (a 1.0 build 1
/// file never opened since, which relies on the automatic lightweight
/// migration every build before 1.4 used). A file that can't be opened at
/// all is looked at before anything is done to it (`StoreFileCondition`).
/// One that is not a database, or holds a model no version of this build
/// knows, is set aside, never deleted, so a fresh store replaces it and a
/// backup, iCloud or Settings' Recover Old Data can refill it. One that is
/// merely unreadable right now (protected until the first unlock after a
/// reboot, a full disk, an I/O error) is left where it is and the app runs
/// in memory for this launch: setting it aside turned every such failure
/// into an empty app for good, with the data sitting in a file the app
/// never offered to read again. Kept apart from `MonthlioApp` so the
/// decision tree can run against a temporary directory in tests.
@MainActor
enum StoreOpener {
    struct Result {
        let container: ModelContainer
        /// The container is CloudKit-backed.
        let isCloud: Bool
        /// Why the CloudKit-backed store couldn't be opened, when it couldn't.
        let cloudFailure: String?
        /// Set when the store on disk couldn't be opened: it was set aside,
        /// or left alone with the app running in memory.
        let recoveryNotice: StoreRecoveryNotice?
    }

    /// Opens (or creates) the store at `storeURL`. The app passes
    /// `MonthlioApp.schema`, which is main-actor bound and so can't be a
    /// default argument here.
    static func open(at storeURL: URL, cloud wantsCloud: Bool, schema: Schema) -> Result {
        let directory = storeURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var attempt = openStore(at: storeURL, cloud: wantsCloud, schema: schema)
        if let container = attempt.container {
            return Result(container: container, isCloud: attempt.isCloud, cloudFailure: attempt.cloudFailure, recoveryNotice: nil)
        }
        let condition = StoreFileCondition.inspect(storeURL, versions: MonthlioMigrationPlan.schemas)
        log.error("The store wouldn't open; the file is \(condition.logName, privacy: .public)")
        guard condition.callsForSettingAside else {
            // Healthy, or unreadable only for now. Leave it alone and run in
            // memory for this launch; the notice says that nothing entered
            // now is kept.
            return inMemory(schema: schema, cloudFailure: attempt.cloudFailure, notice: .temporary(reason: condition.reason ?? attempt.error?.localizedDescription))
        }
        // Not a database, or a model this build can't open. Keep the file
        // for recovery and start fresh: a backup, iCloud sync or Recover
        // Old Data brings the data back, a crash loop brings nothing back.
        let notice = MonthlioApp.setAsideStore(in: directory)
        attempt = openStore(at: storeURL, cloud: wantsCloud, schema: schema)
        if let container = attempt.container {
            return Result(container: container, isCloud: attempt.isCloud, cloudFailure: attempt.cloudFailure, recoveryNotice: notice)
        }
        return inMemory(schema: schema, cloudFailure: attempt.cloudFailure, notice: StoreRecoveryNotice(keptFileName: notice?.keptFileName, isTemporary: true, reason: attempt.error?.localizedDescription))
    }

    private static func inMemory(schema: Schema, cloudFailure: String?, notice: StoreRecoveryNotice) -> Result {
        let memory = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        do {
            return Result(container: try ModelContainer(for: schema, configurations: memory), isCloud: false, cloudFailure: cloudFailure, recoveryNotice: notice)
        } catch {
            fatalError("Failed to create even an in-memory ModelContainer: \(error)")
        }
    }

    /// One pass through the ladder: CloudKit with the plan, CloudKit without,
    /// local with, local without. `error` is the last rung's, when none held.
    static func openStore(at storeURL: URL, cloud wantsCloud: Bool, schema: Schema) -> (container: ModelContainer?, isCloud: Bool, cloudFailure: String?, error: Error?) {
        var cloudFailure: String?
        var lastError: Error?
        func attempt(_ configuration: ModelConfiguration, label: String, plan: Bool) -> ModelContainer? {
            do {
                return plan
                    ? try ModelContainer(for: schema, migrationPlan: MonthlioMigrationPlan.self, configurations: [configuration])
                    : try ModelContainer(for: schema, configurations: [configuration])
            } catch {
                log.error("Couldn't open the \(label, privacy: .public) store (plan \(plan)): \(error.localizedDescription, privacy: .public)")
                if label == "iCloud" { cloudFailure = error.localizedDescription }
                lastError = error
                return nil
            }
        }
        if wantsCloud {
            let cloud = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .automatic)
            if let container = attempt(cloud, label: "iCloud", plan: true) ?? attempt(cloud, label: "iCloud", plan: false) {
                return (container, true, nil, nil)
            }
        }
        let local = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)
        if let container = attempt(local, label: "local", plan: true) ?? attempt(local, label: "local", plan: false) {
            return (container, false, cloudFailure, nil)
        }
        return (nil, false, cloudFailure, lastError)
    }
}

/// What a store file that wouldn't open is like. SwiftData's error says
/// nothing about the file (it is the same `loadIssueModelContainer` for a
/// corrupt file and a locked one), so the file is read through Core Data's
/// metadata call, which fails with SQLite's own code for a file that is
/// not a database, with a Cocoa file error for one that can't be read, and
/// succeeds for a database, whose model is then compared with the versions
/// this build knows.
enum StoreFileCondition: Equatable {
    /// No file there: the folder can't be written, or the disk is full.
    case missing
    /// Not a database, or a damaged one.
    case corrupt
    /// Can't be read right now: protected until the first unlock, an I/O
    /// error, a lock held elsewhere. The system's words come along.
    case unreadable(String)
    /// A database with a model this build knows (`knownVersion`), or one
    /// written by another build.
    case readable(knownVersion: Bool)

    /// SQLite's "database disk image is malformed" and "file is not a database".
    nonisolated static let corruptSQLiteCodes: Set<Int> = [11, 26]

    static func inspect(_ url: URL, versions: [any VersionedSchema.Type]) -> StoreFileCondition {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        let metadata: [String: Any]
        do {
            metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(type: .sqlite, at: url)
        } catch {
            let nsError = error as NSError
            if nsError.domain == NSSQLiteErrorDomain, corruptSQLiteCodes.contains(nsError.code) { return .corrupt }
            if nsError.domain == NSCocoaErrorDomain, nsError.code == CocoaError.Code.fileReadCorruptFile.rawValue || nsError.code == NSPersistentStoreInvalidTypeError { return .corrupt }
            return .unreadable(nsError.localizedDescription)
        }
        let known = versions.contains { version in
            NSManagedObjectModel.makeManagedObjectModel(for: version.models)?.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata) ?? false
        }
        return .readable(knownVersion: known)
    }

    /// Only a file that is not a database, or holds a model this build
    /// does not know, is set aside. Everything else is left where it is.
    var callsForSettingAside: Bool {
        switch self {
        case .corrupt: true
        case .readable(let known): !known
        case .missing, .unreadable: false
        }
    }

    var reason: String? {
        if case .unreadable(let reason) = self { return reason }
        return nil
    }

    /// For the log: the case, never the system's message, which names the path.
    var logName: String {
        switch self {
        case .missing: "missing"
        case .corrupt: "corrupt"
        case .unreadable: "unreadable"
        case .readable(let known): known ? "readable, a known version" : "readable, an unknown version"
        }
    }
}
