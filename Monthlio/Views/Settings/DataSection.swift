import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The "Data" rows of Settings: CSV export (Monthlio Pro), backup and
/// restore, the automatic backups, CSV import, and Erase All Data. Backups
/// are built when tapped, not on every render.
struct DataSection: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(CurrencyStore.self) private var currencyStore
    @Environment(\.categoryCatalog) private var catalog
    @Environment(ProStore.self) private var pro
    @Environment(LaunchState.self) private var launch
    @Environment(DeletedExpenseBuffer.self) private var deleted
    @Query(sort: \Expense.createdAt) private var expenses: [Expense]
    /// Owned by the Form so the alert isn't tied to a list row.
    @Binding var notice: DataNotice?
    /// Opens the Pro page. The Form presents it: a sheet hung off the
    /// locked row would lose its presenter the moment Pro unlocks and the
    /// row is replaced by the share link.
    var onUnlockPro: () -> Void = {}

    @State private var backupFile: BackupFileDocument?
    @State private var showingRestorePicker = false
    @State private var showingImportPicker = false
    @State private var pendingRestore: BackupDocument?
    @State private var lockedRestore: Data?
    @State private var showingSealSheet = false
    @State private var pendingImport: CSVImportPreview?
    @State private var showingStatementPicker = false
    @State private var pendingStatement: StatementImporter.Preview?
    /// How many backups the app has written by itself, read when the section appears.
    @State private var backupCount = 0
    /// Data files the app kept instead of deleting, read when the section appears.
    @State private var keptFiles: [StoreRecovery.KeptFile] = []
    @State private var showingRecoverDialog = false
    @State private var showingDeleteKeptDialog = false
    @State private var showingEraseDialog = false
    @State private var showingEraseConfirmation = false
    /// What the user has typed into the erase confirmation.
    @State private var eraseConfirmation = ""
    /// How many skipped rows the import dialog names before counting the rest.
    static let skippedRowsShown = 3
    /// How many kept files the recover dialog offers, newest first.
    static let keptFilesOffered = 5

    var body: some View {
        Section {
            if pro.isEntitled {
                ShareLink(
                    item: CSVExport(
                        fileName: "monthlio-expenses.csv",
                        container: modelContext.container,
                        ids: expenses.map(\.persistentModelID),
                        converter: currencyStore.converter,
                        catalog: catalog
                    ),
                    preview: SharePreview("Monthlio expenses", image: Image(systemName: "tablecells"))
                ) {
                    Label("Export CSV", systemImage: "square.and.arrow.up")
                }
                .disabled(expenses.isEmpty)
                .accessibilityIdentifier("data-export")
            } else {
                // Backups and import stay free, so the data is never locked in.
                ProLockedRow(title: "Export CSV", systemImage: "square.and.arrow.up", action: onUnlockPro)
                    .accessibilityIdentifier("data-export")
            }

            Button {
                backUp()
            } label: {
                Label("Back Up to File…", systemImage: "arrow.down.doc")
            }
            .accessibilityIdentifier("data-backup")
            .fileExporter(
                isPresented: Binding(get: { backupFile != nil }, set: { if !$0 { backupFile = nil } }),
                document: backupFile,
                contentType: backupFile?.contentType ?? .monthlioBackup,
                defaultFilename: BackupDocument.fileName(sealed: backupFile?.contentType == .monthlioSealedBackup)
            ) { result in
                if case .failure(let error) = result {
                    notice = DataNotice(title: String(localized: "Backup failed"), message: Text(error.localizedDescription))
                }
            }

            Button {
                showingSealSheet = true
            } label: {
                Label("Back Up with Passphrase…", systemImage: "lock.doc")
            }
            .accessibilityIdentifier("data-backup-sealed")
            .sheet(isPresented: $showingSealSheet) {
                PassphraseSheet(purpose: .seal) { passphrase in sealBackup(with: passphrase) }
            }

            Button {
                showingRestorePicker = true
            } label: {
                Label("Restore from Backup…", systemImage: "arrow.up.doc")
            }
            .accessibilityIdentifier("data-restore")
            // Backups made before the type was declared end in .json.
            .fileImporter(isPresented: $showingRestorePicker, allowedContentTypes: [.monthlioBackup, .monthlioSealedBackup, .json]) { result in
                handleRestorePick(result)
            }
            .restoreBackupFlow(pending: $pendingRestore, locked: $lockedRestore, notice: $notice)

            NavigationLink(value: SettingsDestination.backups) {
                LabeledContent {
                    Text(backupCount, format: .number)
                } label: {
                    Label("Automatic Backups", systemImage: "clock.arrow.2.circlepath")
                }
            }
            .accessibilityIdentifier("data-automatic-backups")

            Button {
                showingImportPicker = true
            } label: {
                Label("Import CSV…", systemImage: "tablecells.badge.ellipsis")
            }
            .accessibilityIdentifier("data-import")
            // The parser sniffs tabs, so .tsv is allowed in as well.
            .fileImporter(isPresented: $showingImportPicker, allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .utf8TabSeparatedText, .plainText, .text]) { result in
                handleImportPick(result)
            }
            .confirmationDialog(
                "Import expenses?",
                isPresented: Binding(get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } }),
                titleVisibility: .visible,
                presenting: pendingImport
            ) { preview in
                Button("Import ^[\(preview.expenses.count) expense](inflect: true)") { commit(preview) }
                    .disabled(preview.expenses.isEmpty)
                Button("Cancel", role: .cancel) { pendingImport = nil }
            } message: { preview in
                importSummary(preview)
            }

            Button {
                showingStatementPicker = true
            } label: {
                Label("Find Recurring Charges…", systemImage: "doc.text.magnifyingglass")
            }
            .accessibilityIdentifier("data-statement")
            .fileImporter(isPresented: $showingStatementPicker, allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .utf8TabSeparatedText, .plainText, .text]) { result in
                handleStatementPick(result)
            }
            .sheet(item: $pendingStatement) { preview in
                StatementImportView(preview: preview) { commitStatement($0) }
            }

            if keptFiles.contains(where: \.isRecoverable) {
                Button {
                    showingRecoverDialog = true
                } label: {
                    Label("Recover Old Data…", systemImage: "clock.arrow.circlepath")
                }
                .accessibilityIdentifier("data-recover")
                // Running in memory, there is nothing to recover into.
                .disabled(launch.storeRecoveryNotice?.isTemporary ?? false)
                .confirmationDialog("Recover old data?", isPresented: $showingRecoverDialog, titleVisibility: .visible) {
                    ForEach(Array(keptFiles.filter(\.isRecoverable).prefix(Self.keptFilesOffered))) { file in
                        Button("Add what was saved \(file.modified.formatted(date: .abbreviated, time: .shortened))") { recover(file) }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Monthlio kept these data files when they couldn't be opened. Recovering one adds the expenses, budgets, rates and history it holds that aren't here already; nothing is removed.")
                }
            }

            if !keptFiles.isEmpty {
                // Kept files rode along in every device backup for years;
                // the footer says they are here and this lets them go.
                Button(role: .destructive) {
                    showingDeleteKeptDialog = true
                } label: {
                    Label("Delete Old Data Files…", systemImage: "trash")
                }
                .accessibilityIdentifier("data-delete-old-files")
                .confirmationDialog("Delete ^[\(keptFiles.count) old data file](inflect: true)?", isPresented: $showingDeleteKeptDialog, titleVisibility: .visible) {
                    Button("Delete \(keptSize)", role: .destructive) { deleteKeptFiles() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Monthlio kept these files when they couldn't be opened, or after their rows were merged in. They take up \(keptSize) here and in your device backups. Deleting them can't be undone.")
                }
            }

            // Starting over, or taking the iCloud copy down before handing a
            // device on; typed, because nothing else here is this final.
            Button(role: .destructive) {
                showingEraseDialog = true
            } label: {
                Label("Erase All Data…", systemImage: "trash.slash")
            }
            .accessibilityIdentifier("data-erase")
            // Running in memory, an erase would not outlast the launch.
            .disabled(launch.storeRecoveryNotice?.isTemporary ?? false)
            .confirmationDialog("Erase all data?", isPresented: $showingEraseDialog, titleVisibility: .visible) {
                Button("Back Up to File First…") { backUp() }
                Button("Continue to Erase", role: .destructive) {
                    eraseConfirmation = ""
                    showingEraseConfirmation = true
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                eraseWarning
            }
            .alert("Type \(DataErasure.confirmationWord) to confirm", isPresented: $showingEraseConfirmation) {
                TextField(DataErasure.confirmationWord, text: $eraseConfirmation)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("data-erase-confirmation")
                Button("Erase Everything", role: .destructive) { eraseAll() }
                    .disabled(!DataErasure.confirms(eraseConfirmation))
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Monthlio saves a copy to Automatic Backups first. Erasing can't be undone.")
            }
        } header: {
            Text("Data")
        } footer: {
            footer
        }
        .onAppear {
            keptFiles = StoreRecovery.keptFiles()
            backupCount = AutomaticBackups.files().count
        }
    }

    private var footer: Text {
        var parts = [Text("Backups include expenses, budgets, exchange rates, history and income. Reminders and the app lock are device settings and aren't restored.")]
        if launch.isCloudSyncEnabled {
            parts.append(Text("Erase All Data removes it from every device signed in to your iCloud."))
        }
        if !keptFiles.isEmpty {
            parts.append(Text("Monthlio also keeps ^[\(keptFiles.count) old data file](inflect: true) (\(keptSize)) on this device."))
        }
        return parts.dropFirst().reduce(parts[0]) { $0 + Text(verbatim: " ") + $1 }
    }

    private var eraseWarning: Text {
        let what = Text("Every expense, budget, exchange rate and month of history is deleted, and income and base currency are reset. Reminders and the app lock stay as they are.")
        guard launch.isCloudSyncEnabled else { return what }
        return what + Text(verbatim: " ") + Text("With iCloud sync on, the erase reaches every device signed in to your iCloud.")
    }

    private var keptSize: String {
        StoreRecovery.totalBytes(keptFiles).formatted(.byteCount(style: .file))
    }

    // MARK: Backup

    private func backUp() {
        do {
            backupFile = BackupFileDocument(data: try BackupService.data(from: modelContext))
        } catch {
            notice = DataNotice(title: String(localized: "Backup failed"), message: Text(error.localizedDescription))
        }
    }

    /// The backup under the passphrase. The key takes a moment to draw
    /// from it, so that happens off the main thread, and the exporter
    /// opens once the sheet has gone.
    private func sealBackup(with passphrase: String) -> String? {
        let plain: Data
        do {
            plain = try BackupService.data(from: modelContext)
        } catch {
            return error.localizedDescription
        }
        Task.detached(priority: .userInitiated) {
            let result = Result { try BackupCipher.seal(plain, passphrase: passphrase) }
            try? await Task.sleep(for: .milliseconds(600))
            await MainActor.run {
                switch result {
                case .success(let sealed): backupFile = BackupFileDocument(data: sealed, contentType: .monthlioSealedBackup)
                case .failure(let error): notice = DataNotice(title: String(localized: "Backup failed"), message: Text(error.localizedDescription))
                }
            }
        }
        return nil
    }

    private func handleRestorePick(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            notice = DataNotice(title: String(localized: "Couldn't open the file"), message: Text(error.localizedDescription))
        case .success(let url):
            apply(BackupRestore.offer(url, in: modelContext, syncing: launch.isCloudSyncEnabled), pending: $pendingRestore, locked: $lockedRestore, notice: $notice)
        }
    }

    // MARK: Erase

    private func eraseAll() {
        guard DataErasure.confirms(eraseConfirmation) else { return }
        let copy: AutomaticBackups.File?
        do {
            // What is here now, in case the erase was a mistake.
            copy = try AutomaticBackups.write(from: modelContext, reason: .beforeErase)
        } catch {
            Haptics.warning()
            notice = DataNotice(title: String(localized: "Couldn't erase"), message: Text("A copy of the current data couldn't be saved first (\(error.localizedDescription)), so nothing was erased."))
            return
        }
        do {
            let summary = try DataErasure.erase(in: modelContext)
            // An undo offer still up would put one expense back.
            deleted.dismiss()
            Haptics.success()
            var message = Text("Removed ^[\(summary.expenses) expense](inflect: true), ^[\(summary.budgets) budget](inflect: true), ^[\(summary.rates) exchange rate](inflect: true) and ^[\(summary.snapshots) month](inflect: true) of history.")
            if copy != nil {
                message = message + Text(verbatim: " ") + Text("A copy from just before is in Automatic Backups.")
            }
            notice = DataNotice(title: String(localized: "Everything was erased"), message: message)
        } catch {
            Haptics.warning()
            notice = DataNotice(title: String(localized: "Couldn't erase"), message: Text(error.localizedDescription))
        }
        backupCount = AutomaticBackups.files().count
    }

    // MARK: Kept data files

    /// Merges a kept store's rows into the current data, the way a 1.3
    /// group store is merged at launch.
    private func recover(_ file: StoreRecovery.KeptFile) {
        do {
            let summary = try StoreRecovery.recover(file, into: modelContext)
            Haptics.success()
            notice = DataNotice(title: String(localized: "Recovery complete"), message: BackupRestore.summaryText(summary))
        } catch {
            modelContext.rollback()
            Haptics.warning()
            notice = DataNotice(title: String(localized: "Couldn't recover"), message: Text(error.localizedDescription))
        }
        keptFiles = StoreRecovery.keptFiles()
    }

    private func deleteKeptFiles() {
        do {
            try StoreRecovery.delete(keptFiles)
            Haptics.impact()
        } catch {
            Haptics.warning()
            notice = DataNotice(title: String(localized: "Couldn't delete"), message: Text(error.localizedDescription))
        }
        keptFiles = StoreRecovery.keptFiles()
    }

    // MARK: Import

    private func handleImportPick(_ result: Result<URL, Error>) {
        guard let data = readPickedFile(result) else { return }
        guard let text = CSVImporter.text(from: data) else {
            notice = DataNotice(title: String(localized: "Couldn't import"), message: Text("The file isn't text."))
            return
        }
        do {
            pendingImport = try CSVImporter.preview(text, baseCurrency: currencyStore.baseCode, existing: expenses, categories: catalog.ordered)
        } catch {
            notice = DataNotice(title: String(localized: "Couldn't import"), message: Text(error.localizedDescription))
        }
    }

    private func commit(_ preview: CSVImportPreview) {
        pendingImport = nil
        do {
            let count = try CSVImporter.commit(preview, into: modelContext)
            Haptics.success()
            notice = DataNotice(title: String(localized: "Import complete"), message: Text("Added ^[\(count) expense](inflect: true). Check their categories and due days in the Expenses tab."))
        } catch {
            modelContext.rollback()
            Haptics.warning()
            notice = DataNotice(title: String(localized: "Couldn't import"), message: Text(error.localizedDescription))
        }
    }

    /// A bank or card statement: the charges that repeat, each offered
    /// with a tick in a sheet of its own.
    private func handleStatementPick(_ result: Result<URL, Error>) {
        guard let data = readPickedFile(result) else { return }
        guard let text = CSVImporter.text(from: data) else {
            notice = DataNotice(title: String(localized: "Couldn't read the statement"), message: Text("The file isn't text."))
            return
        }
        do {
            pendingStatement = try StatementImporter.preview(text, baseCurrency: currencyStore.baseCode, existing: expenses)
        } catch {
            notice = DataNotice(title: String(localized: "Couldn't read the statement"), message: Text(error.localizedDescription))
        }
    }

    private func commitStatement(_ candidates: [StatementImporter.Candidate]) {
        pendingStatement = nil
        do {
            let count = try StatementImporter.commit(candidates, into: modelContext)
            Haptics.success()
            notice = DataNotice(title: String(localized: "Import complete"), message: Text("Added ^[\(count) recurring expense](inflect: true). Check their categories and due days in the Expenses tab."))
        } catch {
            modelContext.rollback()
            Haptics.warning()
            notice = DataNotice(title: String(localized: "Couldn't import"), message: Text(error.localizedDescription))
        }
    }

    private func importSummary(_ preview: CSVImportPreview) -> Text {
        var parts = [Text("^[\(preview.expenses.count) expense](inflect: true) will be added.")]
        if preview.duplicates > 0 {
            parts.append(Text("^[\(preview.duplicates) duplicate row](inflect: true) will be skipped."))
        }
        if !preview.skipped.isEmpty {
            parts.append(Text("^[\(preview.skipped.count) row](inflect: true) couldn't be read:"))
            // The first few, with the importer's reason, so the file can be
            // fixed; the rest are only counted.
            for row in preview.skipped.prefix(Self.skippedRowsShown) {
                parts.append(Text("line \(row.line), \(row.reason.lowercased());"))
            }
            if preview.skipped.count > Self.skippedRowsShown {
                parts.append(Text("and ^[\(preview.skipped.count - Self.skippedRowsShown) more row](inflect: true)."))
            }
        }
        if !preview.hadHeader {
            parts.append(Text("No header row was found, so every row was read as an expense."))
        }
        return parts.dropFirst().reduce(parts[0]) { $0 + Text(verbatim: " ") + $1 }
    }

    // MARK: Files

    private func readPickedFile(_ result: Result<URL, Error>) -> Data? {
        switch result {
        case .failure(let error):
            notice = DataNotice(title: String(localized: "Couldn't open the file"), message: Text(error.localizedDescription))
            return nil
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                return try Data(contentsOf: url)
            } catch {
                notice = DataNotice(title: String(localized: "Couldn't open the file"), message: Text(error.localizedDescription))
                return nil
            }
        }
    }
}

struct DataNotice: Identifiable {
    let id = UUID()
    let title: String
    let message: Text
}

extension View {
    /// Presents a `DataNotice` as an alert; applied by the Settings form.
    func dataNoticeAlert(_ notice: Binding<DataNotice?>) -> some View {
        alert(
            Text(notice.wrappedValue?.title ?? ""),
            isPresented: Binding(get: { notice.wrappedValue != nil }, set: { if !$0 { notice.wrappedValue = nil } }),
            presenting: notice.wrappedValue
        ) { _ in
            Button("OK") { notice.wrappedValue = nil }
        } message: { current in
            current.message
        }
    }
}

/// Wraps backup JSON for `fileExporter`, which saves through the Files picker.
struct BackupFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.monthlioBackup, .monthlioSealedBackup, .json] }
    static var writableContentTypes: [UTType] { [.monthlioBackup, .monthlioSealedBackup] }

    let data: Data
    /// Plain, or sealed with a passphrase.
    var contentType: UTType = .monthlioBackup

    init(data: Data, contentType: UTType = .monthlioBackup) {
        self.data = data
        self.contentType = contentType
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
        contentType = BackupCipher.isSealed(data) ? .monthlioSealedBackup : .monthlioBackup
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

#if DEBUG
#Preview {
    Form {
        DataSection(notice: .constant(nil))
    }
    .modelContainer(PreviewContainer.shared)
    .environment(CurrencyStore())
    .environment(DeletedExpenseBuffer())
    .environment(ProStore(defaults: UserDefaults(suiteName: "preview")!))
    .environment(LaunchState())
}
#endif
