import SwiftData
import SwiftUI

/// The backups Monthlio wrote by itself (`AutomaticBackups`), newest
/// first: tap one to restore it, swipe to delete it.
struct AutomaticBackupsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(LaunchState.self) private var launch
    @State private var files: [AutomaticBackups.File] = []
    @State private var pendingRestore: BackupDocument?
    @State private var lockedRestore: Data?
    @State private var notice: DataNotice?

    var body: some View {
        List {
            Section {
                if files.isEmpty {
                    Text("No backups yet. Monthlio saves the first one the next time it opens with something to save.")
                        .foregroundStyle(.secondary)
                }
                ForEach(files) { file in
                    Button {
                        apply(BackupRestore.offer(file.url, in: modelContext, syncing: launch.isCloudSyncEnabled), pending: $pendingRestore, locked: $lockedRestore, notice: $notice)
                    } label: {
                        LabeledContent {
                            Text(file.bytes.formatted(.byteCount(style: .file)))
                        } label: {
                            Text(file.modified.formatted(date: .abbreviated, time: .shortened))
                        }
                        .foregroundStyle(.primary)
                    }
                    .accessibilityHint("Restore this backup")
                }
                .onDelete(perform: delete)
            } footer: {
                Text("Monthlio saves a backup here once a week while it's used, and before a restore or erase, keeping the last \(AutomaticBackups.keepCount). They're also in the Files app under On My iPhone (or iPad) › Monthlio › Backups, so they can be copied somewhere safe. Tap one to restore it.")
            }
        }
        .navigationTitle("Automatic Backups")
        .navigationBarTitleDisplayMode(.inline)
        .restoreBackupFlow(pending: $pendingRestore, locked: $lockedRestore, notice: $notice)
        .dataNoticeAlert($notice)
        .onAppear(perform: refresh)
        // A restore writes a copy of what was there first; show it.
        .onChange(of: pendingRestore) { if pendingRestore == nil { refresh() } }
    }

    private func refresh() {
        files = AutomaticBackups.files()
    }

    private func delete(_ offsets: IndexSet) {
        for file in offsets.map({ files[$0] }) {
            do {
                try AutomaticBackups.delete(file)
            } catch {
                notice = DataNotice(title: String(localized: "Couldn't delete"), message: Text(error.localizedDescription))
            }
        }
        refresh()
    }
}

#if DEBUG
#Preview {
    NavigationStack {
        AutomaticBackupsView()
    }
    .modelContainer(PreviewContainer.shared)
    .environment(LaunchState())
}
#endif
