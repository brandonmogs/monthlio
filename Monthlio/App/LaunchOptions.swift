import Foundation

/// What this launch asked for, parsed once from the process arguments
/// instead of at each of the seven places that used to search them.
/// Release builds ignore the arguments: every option is off.
struct LaunchOptions: Equatable {
    static let current: LaunchOptions = {
        #if DEBUG
        LaunchOptions(arguments: ProcessInfo.processInfo.arguments)
        #else
        LaunchOptions()
        #endif
    }()

    var inMemory = false
    var freshInstall = false
    var grandfathered = false
    var skipSeed = false
    var openSettings = false
    /// The raw value of the tab to open on.
    var startTab: String?
    var locked = false
    var lockEnabled = false
    var lockGrace: TimeInterval?

    init() {}

    init(arguments: [String]) {
        inMemory = arguments.contains(LaunchArgument.inMemory)
        freshInstall = arguments.contains(LaunchArgument.freshInstall)
        grandfathered = arguments.contains(LaunchArgument.grandfathered)
        skipSeed = arguments.contains(LaunchArgument.skipSeed)
        openSettings = arguments.contains(LaunchArgument.settings)
        startTab = Self.value(after: LaunchArgument.tab, in: arguments)
        locked = arguments.contains(LaunchArgument.locked)
        lockEnabled = arguments.contains(LaunchArgument.lockEnabled)
        lockGrace = Self.value(after: LaunchArgument.lockGrace, in: arguments).flatMap(TimeInterval.init)
    }

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }
}
