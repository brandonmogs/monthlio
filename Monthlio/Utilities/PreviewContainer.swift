#if DEBUG
import Foundation
import SwiftData

/// In-memory container pre-loaded with sample data for SwiftUI previews.
/// DEBUG only, like the previews that use it: none of this ships.
@MainActor
enum PreviewContainer {
    static let shared: ModelContainer = {
        let container = makeContainer()
        for expense in SampleData.starterExpenses() {
            container.mainContext.insert(expense)
        }
        SampleData.seedSupportingData(in: container.mainContext)
        return container
    }()

    static let empty: ModelContainer = makeContainer()

    private static func makeContainer() -> ModelContainer {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: MonthlioApp.schema, configurations: config)
        } catch {
            fatalError("Couldn't create the in-memory preview container: \(error)")
        }
    }
}
#endif
