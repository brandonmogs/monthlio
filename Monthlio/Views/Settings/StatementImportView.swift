import SwiftUI

/// The recurring charges a statement showed, each with a tick, and one
/// button that adds the ticked ones.
struct StatementImportView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.monthlioTint) private var tint
    @State var preview: StatementImporter.Preview
    let onAdd: ([StatementImporter.Candidate]) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if preview.candidates.isEmpty {
                    ContentUnavailableView(
                        "No repeating charges",
                        systemImage: "arrow.triangle.2.circlepath",
                        description: Text("Nothing in this statement comes back weekly, monthly, quarterly or yearly. A longer statement may show more.")
                    )
                } else {
                    Section("Repeating charges") {
                        ForEach($preview.candidates) { $candidate in
                            CandidateRow(candidate: $candidate)
                        }
                    }
                }
            }
            .navigationTitle("Find Recurring Charges")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add ^[\(preview.selected.count) expense](inflect: true)") {
                        onAdd(preview.selected)
                        dismiss()
                    }
                    .disabled(preview.selected.isEmpty)
                    .accessibilityIdentifier("statement-add")
                }
            }
        }
    }

    private var summary: String {
        var parts = [String(localized: "^[\(preview.transactions) charge](inflect: true) across ^[\(preview.merchants) merchant](inflect: true).")]
        if preview.skipped > 0 {
            parts.append(String(localized: "^[\(preview.skipped) row](inflect: true) skipped: credits, refunds or no usable date or amount."))
        }
        parts.append(String(localized: "Untick anything that isn't yours to keep."))
        return parts.joined(separator: " ")
    }
}

private struct CandidateRow: View {
    @Environment(\.monthlioTint) private var tint
    @Binding var candidate: StatementImporter.Candidate

    var body: some View {
        Button {
            candidate.isSelected.toggle()
            Haptics.selection()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: candidate.isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(candidate.isSelected ? tint : Color.secondary)
                    .accessibilityHidden(true)
                CategoryTile(color: candidate.category.color, symbol: candidate.category.symbol)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(candidate.name)
                        if candidate.alreadyTracked {
                            Text("Already in Monthlio")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.secondary.opacity(0.15), in: Capsule())
                        }
                    }
                    Text(verbatim: candidate.amount.currencyString(in: candidate.currencyCode) + candidate.cadence.shortSuffix)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(candidate.isSelected ? .isSelected : [])
        .accessibilityIdentifier("statement-row-\(candidate.id)")
    }

    private var detail: String {
        let last = candidate.lastDate.formatted(date: .abbreviated, time: .omitted)
        let base = String(localized: "^[\(candidate.count) charge](inflect: true), the last on \(last)")
        return candidate.amountVaries ? base + " · " + String(localized: "the amount varies") : base
    }
}
