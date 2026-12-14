import Foundation
import SwiftData
import SwiftUI

/// A category of the user's own, beside the sixteen built in: a name, an
/// SF Symbol, a colour and a place in the pickers. Sixteen fixed categories
/// cover most lives but not all (church, alimony, a side business, a second
/// home). An expense points at one through `Expense.customCategoryID` and
/// keeps a built-in category underneath for when the row can't be found.
/// Added in schema version 6. Nothing is `.unique`: the store is
/// CloudKit-backed, and `StoreMaintenance` collapses duplicate ids.
extension MonthlioSchemaV6 {
    @Model
    final class CustomCategory {
        var id: UUID = UUID()
        var name: String = ""
        /// An SF Symbol name, one of `CustomCategory.symbols`.
        var symbol: String = "tag.fill"
        /// "#RRGGBB".
        var colorHex: String = "#636366"
        /// The order in pickers and the budget editor, after the built-in ones.
        var sortOrder: Int = 0
        var createdAt: Date = Date.now

        init(id: UUID = UUID(), name: String, symbol: String = CustomCategory.defaultSymbol, colorHex: String = CustomCategory.defaultColorHex, sortOrder: Int = 0, createdAt: Date = .now) {
            self.id = id
            self.name = name
            self.symbol = symbol
            self.colorHex = colorHex
            self.sortOrder = sortOrder
            self.createdAt = createdAt
        }
    }
}

typealias CustomCategory = MonthlioSchemaV6.CustomCategory

extension CustomCategory {
    static let defaultSymbol = "tag.fill"
    static let defaultColorHex = "#636366"

    var color: Color { Color(hex: colorHex) ?? .gray }

    /// The symbols the editor offers, each checked to exist on iOS 17 by
    /// `CustomCategoryTests`. A symbol not in this list (an edited backup)
    /// is read as `defaultSymbol`.
    static let symbols: [String] = [
        "tag.fill", "star.fill", "heart.fill", "sparkles", "flag.fill", "bookmark.fill",
        "house.fill", "building.2.fill", "building.columns.fill", "bed.double.fill", "key.fill", "wrench.and.screwdriver.fill",
        "car.fill", "bus.fill", "tram.fill", "bicycle", "airplane", "fuelpump.fill",
        "cart.fill", "bag.fill", "gift.fill", "tshirt.fill", "scissors", "sparkle",
        "creditcard.fill", "banknote.fill", "dollarsign.circle.fill", "chart.line.uptrend.xyaxis", "briefcase.fill", "building.fill",
        "laptopcomputer", "desktopcomputer", "iphone", "tv.fill", "gamecontroller.fill", "wifi",
        "music.note", "headphones", "book.fill", "graduationcap.fill", "pencil", "paintbrush.fill",
        "camera.fill", "film.fill", "theatermasks.fill", "sportscourt.fill", "figure.run", "dumbbell.fill",
        "cross.case.fill", "pills.fill", "stethoscope", "pawprint.fill", "leaf.fill", "drop.fill",
        "flame.fill", "bolt.fill", "phone.fill", "envelope.fill", "shield.fill", "lock.fill",
        "fork.knife", "cup.and.saucer.fill", "wineglass.fill", "birthday.cake.fill", "figure.and.child.holdinghands", "person.2.fill",
        "globe", "map.fill", "hammer.fill", "ellipsis.circle.fill",
    ]

    /// Every custom category in the user's order, then by name. Two rows
    /// with one id (a sync merge, before the launch clean-up runs) read as
    /// the oldest.
    static func all(in context: ModelContext) -> [CustomCategory] {
        let rows = (try? context.fetch(FetchDescriptor<CustomCategory>())) ?? []
        var byID: [UUID: CustomCategory] = [:]
        for row in rows where byID[row.id].map({ row.createdAt < $0.createdAt }) ?? true { byID[row.id] = row }
        return byID.values.sorted {
            if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }
}
