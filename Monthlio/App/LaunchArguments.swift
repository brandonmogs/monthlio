/// The launch arguments DEBUG builds honour; README, "Launch arguments",
/// says what each does. The UI tests compile this file too (project.yml),
/// so a renamed flag fails their build instead of launching the wrong state.
enum LaunchArgument {
    /// A throwaway in-memory store and preference store; nothing on the device is touched.
    static let inMemory = "-MonthlioInMemory"
    /// A throwaway preference store with no grandfathering: the paywall as a new download sees it.
    static let freshInstall = "-MonthlioFreshInstall"
    /// With `freshInstall`: an install from before Pro existed.
    static let grandfathered = "-MonthlioGrandfathered"
    /// Start empty to see the first-run state.
    static let skipSeed = "-MonthlioSkipSeed"
    /// Open Settings on launch.
    static let settings = "-MonthlioSettings"
    /// `-MonthlioTab <name>`: open on that tab.
    static let tab = "-MonthlioTab"
    /// Start with the lock engaged.
    static let locked = "-MonthlioLocked"
    /// The lock is on but starts unlocked.
    static let lockEnabled = "-MonthlioLockEnabled"
    /// `-MonthlioLockGrace <seconds>`: the lock's grace period.
    static let lockGrace = "-MonthlioLockGrace"
}
