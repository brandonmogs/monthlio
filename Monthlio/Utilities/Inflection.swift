import Foundation

/// A localized string with its `^[…](inflect: true)` markup applied. A
/// `Text` inflects on its own; a `String(localized:)` keeps the markup as
/// text, so every string that inflects and is shown as a String comes
/// through here.
func inflected(_ key: String.LocalizationValue) -> String {
    String(AttributedString(localized: key).characters)
}
