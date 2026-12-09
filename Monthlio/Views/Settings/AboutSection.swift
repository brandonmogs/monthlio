import SwiftUI

/// The version, the policy and a way to reach the developer: until 1.4
/// none of them was reachable from inside the app.
struct AboutSection: View {
    /// Crash and hang reports kept on this device, read when the section appears.
    @State private var diagnosticReports: [URL] = []

    var body: some View {
        Section {
            LabeledContent("Version", value: SupportLinks.versionText)
            if WidgetSnapshotWriter.writeFailures > 0 {
                LabeledContent("Widget updates that failed", value: WidgetSnapshotWriter.writeFailures.formatted())
            }
            Link(destination: SupportLinks.privacyPolicy) {
                Label("Privacy Policy", systemImage: "hand.raised")
            }
            Link(destination: SupportLinks.support) {
                Label("Support", systemImage: "questionmark.circle")
            }
            if !diagnosticReports.isEmpty {
                ShareLink(items: diagnosticReports) {
                    Label("Share ^[\(diagnosticReports.count) crash report](inflect: true)", systemImage: "ladybug")
                }
                Button("Delete crash reports", role: .destructive) {
                    DiagnosticsLog.shared.clear()
                    diagnosticReports = []
                }
            }
        } header: {
            Text("About")
        } footer: {
            Text(diagnosticReports.isEmpty
                ? String(localized: "Monthlio has no accounts and no servers. Your data stays on your devices and, with sync on, in your own iCloud.")
                : String(localized: "iOS wrote crash or hang reports for Monthlio. They stay on this device until you share or delete them; sharing one with support helps fix the cause."))
        }
        .onAppear { diagnosticReports = DiagnosticsLog.shared.reports() }
    }
}
