import Foundation

/// The state of a Settings field that starts from a stored value and writes
/// when it is left (`RowCommit`): a currency's rate, a category's budget
/// cap, the income. Only what the user typed is written back. The fields
/// used to write their seed on disappear whenever it differed from the row:
/// after a base switch the EUR row kept its 1.08 USD rate in state while
/// its rows were the new base's, and Back wrote 1 EUR = 1.08 GBP; a budget
/// another device changed while the editor was open was overwritten with
/// the stale seed, and the overwrite synced back. A store change that lands
/// while the field is not being edited replaces what the field shows.
struct FieldDraft<Value: Equatable>: Equatable {
    /// What the field shows.
    private(set) var value: Value
    /// The user typed into the field since it was seeded, reset or committed.
    private(set) var isEdited = false

    init(stored: Value) {
        value = stored
    }

    /// The user typed this.
    mutating func typed(_ newValue: Value) {
        value = newValue
        isEdited = true
    }

    /// The row changed underneath the field: an import landed, a base
    /// switch replaced the rows, or the store refused a write. Shown when
    /// the field is not being edited; a value being typed stays, and is
    /// written when the field is left.
    mutating func storeChanged(to newValue: Value, editing: Bool) {
        guard !editing else { return }
        value = newValue
        isEdited = false
    }

    /// Back to the stored value, forgetting any edit: after a write the
    /// store refused, or when seeding late.
    mutating func reset(to stored: Value) {
        value = stored
        isEdited = false
    }

    /// The edit was written; what the field shows is now what is stored.
    mutating func committed() {
        isEdited = false
    }
}
