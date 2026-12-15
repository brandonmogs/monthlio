import SwiftUI

/// Asks for the passphrase that seals a backup, twice, or the one that
/// opens one. `onSubmit` returns a message when the passphrase is
/// refused, and the sheet stays up with it; nil closes the sheet.
struct PassphraseSheet: View {
    enum Purpose {
        case seal
        case open
    }

    @Environment(\.dismiss) private var dismiss
    let purpose: Purpose
    let onSubmit: (String) -> String?
    @State private var passphrase = ""
    @State private var repeated = ""
    @State private var message: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Passphrase", text: $passphrase)
                        .textContentType(purpose == .seal ? .newPassword : .password)
                        .focused($focused)
                        .submitLabel(purpose == .seal ? .next : .go)
                        .onSubmit { if purpose == .open { submit() } }
                        .accessibilityIdentifier("passphrase")
                    if purpose == .seal {
                        SecureField("Repeat passphrase", text: $repeated)
                            .textContentType(.newPassword)
                            .submitLabel(.go)
                            .onSubmit { submit() }
                            .accessibilityIdentifier("passphrase-repeat")
                    }
                } footer: {
                    Text(footer)
                }
                if let message {
                    Section {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("passphrase-message")
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(submitTitle) { submit() }
                        .disabled(!canSubmit)
                        .accessibilityIdentifier("passphrase-submit")
                }
            }
            .onAppear { focused = true }
        }
    }

    private var title: String {
        purpose == .seal ? String(localized: "Seal the backup") : String(localized: "Open the backup")
    }

    private var submitTitle: String {
        purpose == .seal ? String(localized: "Back Up") : String(localized: "Restore")
    }

    private var footer: String {
        switch purpose {
        case .seal: String(localized: "At least \(BackupCipher.minimumPassphraseLength) characters. Keep it somewhere safe: the file can't be opened without it, and Monthlio doesn't store it.")
        case .open: String(localized: "The passphrase this backup was sealed with.")
        }
    }

    private var canSubmit: Bool {
        switch purpose {
        case .seal: passphrase.count >= BackupCipher.minimumPassphraseLength && repeated == passphrase
        case .open: !passphrase.isEmpty
        }
    }

    private func submit() {
        guard canSubmit else { return }
        if let refusal = onSubmit(passphrase) {
            message = refusal
            Haptics.warning()
        } else {
            dismiss()
        }
    }
}
