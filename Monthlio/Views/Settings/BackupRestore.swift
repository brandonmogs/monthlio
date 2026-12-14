import SwiftData
import SwiftUI

/// The restore flow shared by the Data section (a picked file) and the root
/// view (a backup file opened from Mail, Messages, AirDrop or Files): read
/// the file, decide whether to ask, confirm replace or merge, restore and
/// report. One path, so a file arriving either way is treated the same.
@MainActor
enum BackupRestore {
    /// What to do with a backup that was just read.
    enum Offer {
        /// Nothing was here and nothing is arriving, so it was loaded.
        case restored(DataNotice)
        /// Replace or merge is the user's call; the flow asks.
        case ask(BackupDocument)
        case failed(DataNotice)
        /// Sealed with a passphrase: the flow asks for it, then
        /// `offer(_:in:syncing:)` goes on with what it opened.
        case locked(Data)
    }

    /// Reads and decodes the file. The question is skipped only for a store
    /// that is empty and not syncing: with sync on, the first iCloud import
    /// may still be arriving and would duplicate a silent replace.
    static func offer(_ url: URL, in context: ModelContext, syncing: Bool) -> Offer {
        let data: Data
        do {
            data = try read(url)
        } catch {
            return .failed(DataNotice(title: String(localized: "Couldn't open the file"), message: Text(error.localizedDescription)))
        }
        if BackupCipher.isSealed(data) { return .locked(data) }
        return offer(data, in: context, syncing: syncing)
    }

    /// A backup's bytes, plain or just opened.
    static func offer(_ data: Data, in context: ModelContext, syncing: Bool) -> Offer {
        do {
            let document = try BackupService.decode(data)
            if BackupService.isEmpty(context), !syncing {
                return .restored(perform(document, mode: .replace, in: context))
            }
            return .ask(document)
        } catch {
            return .failed(DataNotice(title: String(localized: "Couldn't restore"), message: Text(error.localizedDescription)))
        }
    }

    /// Reads a file the system handed over: one picked in the Files browser
    /// (security scoped), one opened in place, or a copy Mail, Messages or
    /// AirDrop left in Documents/Inbox, which is the app's to delete once
    /// read; nothing else is deleted.
    static func read(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        if isInInbox(url) { try? FileManager.default.removeItem(at: url) }
        return data
    }

    nonisolated static func isInInbox(_ url: URL) -> Bool {
        let parts = url.standardizedFileURL.pathComponents
        guard let index = parts.lastIndex(of: "Inbox"), index > 0 else { return false }
        return parts[index - 1] == "Documents"
    }

    /// Restores and says what happened; the context is rolled back on failure.
    /// What is here now goes to the automatic backups first, in case this
    /// was the wrong file; if that copy can't be written, nothing changes.
    static func perform(_ document: BackupDocument, mode: RestoreMode, in context: ModelContext) -> DataNotice {
        do {
            try AutomaticBackups.write(from: context, reason: .beforeRestore)
        } catch {
            Haptics.warning()
            return DataNotice(title: String(localized: "Couldn't restore"), message: Text("A copy of the current data couldn't be saved first (\(error.localizedDescription)), so nothing was changed."))
        }
        do {
            let summary = try BackupService.restore(document, into: context, mode: mode)
            Haptics.success()
            return DataNotice(title: String(localized: "Restore complete"), message: summaryText(summary))
        } catch {
            context.rollback()
            Haptics.warning()
            return DataNotice(title: String(localized: "Couldn't restore"), message: Text(error.localizedDescription))
        }
    }

    /// Replacing on a synced store deletes on every device; two devices
    /// each restoring the same backup would double every expense.
    static func warning(for document: BackupDocument, syncing: Bool) -> Text {
        let date = document.exportedAt.formatted(date: .abbreviated, time: .shortened)
        let count = document.expenses.count
        // The app version is in every backup since 1.4; a file from an
        // older build, or one somebody edited, has none.
        let summary: Text = if let version = document.appVersion {
            Text("Backup from Monthlio \(version) on \(date) with ^[\(count) expense](inflect: true). Replacing deletes everything currently in Monthlio first.")
        } else {
            Text("Backup from \(date) with ^[\(count) expense](inflect: true). Replacing deletes everything currently in Monthlio first.")
        }
        guard syncing else { return summary }
        return summary + Text(verbatim: " ") + Text("With iCloud sync on, that happens on every device signed in to your iCloud. Restore on one device only and let the others sync.")
    }

    static func summaryText(_ summary: RestoreSummary) -> Text {
        var message = summary.ratesAdded > 0
            ? Text("Added ^[\(summary.expensesAdded) expense](inflect: true), ^[\(summary.budgetsAdded) budget](inflect: true), ^[\(summary.ratesAdded) exchange rate](inflect: true) and ^[\(summary.snapshotsAdded) month](inflect: true) of history.")
            : Text("Added ^[\(summary.expensesAdded) expense](inflect: true), ^[\(summary.budgetsAdded) budget](inflect: true) and ^[\(summary.snapshotsAdded) month](inflect: true) of history.")
        if summary.expensesSkipped > 0 {
            message = message + Text(verbatim: " ") + Text("^[\(summary.expensesSkipped) expense](inflect: true) already existed or couldn't be read.")
        }
        return message
    }
}

/// Asks the passphrase for `locked`, then replace or merge for `pending`,
/// and reports the outcome in `notice`.
struct RestoreBackupFlow: ViewModifier {
    @Environment(\.modelContext) private var modelContext
    @Environment(LaunchState.self) private var launch
    @Binding var pending: BackupDocument?
    @Binding var locked: Data?
    @Binding var notice: DataNotice?

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(get: { locked != nil }, set: { if !$0 { locked = nil } })) {
                PassphraseSheet(purpose: .open) { passphrase in unlock(with: passphrase) }
            }
            .confirmationDialog(
                "Restore this backup?",
                isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                titleVisibility: .visible,
                presenting: pending
            ) { document in
                Button("Replace everything", role: .destructive) { restore(document, mode: .replace) }
                Button("Merge with current data") { restore(document, mode: .merge) }
                Button("Cancel", role: .cancel) { pending = nil }
            } message: { document in
                BackupRestore.warning(for: document, syncing: launch.isCloudSyncEnabled)
            }
    }

    /// A wrong passphrase keeps the sheet up with the message; anything
    /// else goes on as a picked file does. The question, when there is
    /// one, waits for the sheet to go away.
    private func unlock(with passphrase: String) -> String? {
        guard let data = locked else { return nil }
        let plain: Data
        do {
            plain = try BackupCipher.open(data, passphrase: passphrase)
        } catch BackupCipher.Error.wrongPassphrase {
            return BackupCipher.Error.wrongPassphrase.localizedDescription
        } catch {
            locked = nil
            notice = DataNotice(title: String(localized: "Couldn't restore"), message: Text(error.localizedDescription))
            return nil
        }
        locked = nil
        let offer = BackupRestore.offer(plain, in: modelContext, syncing: launch.isCloudSyncEnabled)
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            switch offer {
            case .restored(let result), .failed(let result): notice = result
            case .ask(let document): pending = document
            case .locked(let data): locked = data
            }
        }
        return nil
    }

    private func restore(_ document: BackupDocument, mode: RestoreMode) {
        pending = nil
        notice = BackupRestore.perform(document, mode: mode, in: modelContext)
    }
}

extension View {
    func restoreBackupFlow(pending: Binding<BackupDocument?>, locked: Binding<Data?>, notice: Binding<DataNotice?>) -> some View {
        modifier(RestoreBackupFlow(pending: pending, locked: locked, notice: notice))
    }

    /// Applies a backup offer to a view's pending-restore, locked-file and
    /// notice state.
    func apply(_ offer: BackupRestore.Offer, pending: Binding<BackupDocument?>, locked: Binding<Data?>, notice: Binding<DataNotice?>) {
        switch offer {
        case .restored(let result), .failed(let result): notice.wrappedValue = result
        case .ask(let document): pending.wrappedValue = document
        case .locked(let data): locked.wrappedValue = data
        }
    }
}
