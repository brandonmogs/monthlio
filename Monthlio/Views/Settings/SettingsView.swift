import SwiftUI

/// Screens inside Settings that other views can open directly.
enum SettingsDestination: Hashable {
    case categories
    case budgets
    case currency
    case backups
}

/// The Settings sheet: one section per file (ProSection, IncomeSection,
/// SecuritySection, RemindersSection, SyncSection, DataSection,
/// AboutSection), with the paywall and the navigation owned here.
struct SettingsView: View {
    /// Pushed once when the sheet opens, e.g. the dashboard's rates banner
    /// opens the Currency screen. Seeded in `init`: an `onAppear` on the
    /// root fires again after every pop and would push it back.
    let opening: SettingsDestination?
    @State private var path: [SettingsDestination]

    init(opening: SettingsDestination? = nil) {
        self.opening = opening
        _path = State(initialValue: opening.map { [$0] } ?? [])
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(CurrencyStore.self) private var currencyStore
    @Environment(ProStore.self) private var pro

    /// Mirrors the sync preference, which the paywall and a grandfathering
    /// check can also turn on.
    @State private var syncEnabled = SyncPreference.isEnabled()
    @State private var showingPaywall = false
    @State private var paywallPurpose: PaywallPurpose = .pro
    @State private var dataNotice: DataNotice?

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                ProSection { openPaywall(for: .pro) }
                IncomeSection()
                Section("Categories, budgets & currency") {
                    NavigationLink(value: SettingsDestination.categories) {
                        Label("Categories", systemImage: "tag")
                    }
                    NavigationLink(value: SettingsDestination.budgets) {
                        Label("Category budgets", systemImage: "gauge.with.dots.needle.33percent")
                    }
                    NavigationLink(value: SettingsDestination.currency) {
                        LabeledContent {
                            Text(currencyStore.baseCode)
                        } label: {
                            Label("Base currency & rates", systemImage: "coloncurrencysign.circle")
                        }
                    }
                }
                AppearanceSection { openPaywall(for: .pro) }
                SecuritySection()
                RemindersSection()
                SyncSection(syncEnabled: $syncEnabled) { openPaywall(for: .sync) }
                DataSection(notice: $dataNotice) { openPaywall(for: .pro) }
                AboutSection()
            }
            .navigationDestination(for: SettingsDestination.self) { destination in
                switch destination {
                case .categories: CustomCategoriesView()
                case .budgets: BudgetEditorView()
                case .currency: CurrencySettingsView()
                case .backups: AutomaticBackupsView()
                }
            }
            .dataNoticeAlert($dataNotice)
            .keyboardDoneButton()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showingPaywall) {
                PaywallView(purpose: paywallPurpose) {
                    // The paywall turned sync on where it should; mirror it.
                    syncEnabled = SyncPreference.isEnabled()
                }
            }
            .onChange(of: pro.isGrandfathered) { _, grandfathered in
                // The paywall's check can free sync; mirror the toggle.
                if grandfathered { syncEnabled = SyncPreference.isEnabled() }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func openPaywall(for purpose: PaywallPurpose) {
        paywallPurpose = purpose
        showingPaywall = true
    }
}

#if DEBUG
#Preview {
    SettingsView()
        .modelContainer(PreviewContainer.shared)
        .environment(CurrencyStore())
        .environment(DeletedExpenseBuffer())
        .environment(AppLockService(isEnabled: false))
        .environment(ProStore(defaults: UserDefaults(suiteName: "preview")!))
        .environment(LaunchState())
}
#endif
