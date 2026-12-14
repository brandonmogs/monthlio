import AppIntents
import Foundation
import WidgetKit

/// The links the widgets open the app with. Compiled into the app and the
/// extension; `DeepLink` parses them on the app side.
enum WidgetLinks {
    static let add = URL(string: "monthlio://add")!
}

/// What the widget's refresh button does once it reaches the app: rebuild
/// the snapshot from the store. Set by the app at launch; nil in the
/// extension, where only the timelines can be reloaded.
@MainActor
enum WidgetIntents {
    static var refresh: (@MainActor () async -> Void)?
}

/// The medium widget's refresh button: a snapshot older than a day says
/// "Open to refresh", and this does it without the opening. The intent is
/// in both targets, as a widget's intent must be; its work is done by the
/// app's hook when the system runs it there, and the timelines are
/// reloaded either way.
struct RefreshWidgetIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh Monthlio Widget"
    static let description = IntentDescription("Rebuilds the widget from your expenses.")
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        await WidgetIntents.refresh?()
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
