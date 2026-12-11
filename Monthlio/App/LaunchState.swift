import Observation

/// What launch found out, for the views that tell the user about it. Set
/// once in `MonthlioApp.init` and handed down through the environment, in
/// place of mutable statics on MonthlioApp: those were the first errors
/// under Swift 6, and unreadable from a test without running the app.
@MainActor
@Observable
final class LaunchState {
    /// True when the store is CloudKit-backed. Settings shows sync status from this.
    var isCloudSyncEnabled = false
    /// Why the iCloud-backed store couldn't be opened on this launch, when
    /// sync is on but the app had to fall back to the local store. Settings
    /// shows it instead of telling the user to quit and reopen forever.
    var cloudOpenFailure: String?
    /// Set when the store on disk couldn't be opened and was set aside;
    /// RootTabView tells the user once.
    var storeRecoveryNotice: StoreRecoveryNotice?
    /// Lock and reminder flags found on a merged 1.3 group store, so a
    /// setting turned on during 1.3 survives the move to device settings.
    /// Goes with the adoption in `MonthlioApp.init` and
    /// `DeviceSettings.migrateIfNeeded` one release after 1.5 has reached
    /// every active device (README, shipping checklist); the model fields stay.
    var mergedLegacyFlags: (lock: Bool, reminders: Bool) = (false, false)
    /// Why the 1.3 group store couldn't be merged into the app's store on
    /// this launch; RootTabView tells the user, and the merge is tried
    /// again next launch.
    var groupMergeFailure: String?
    /// The lock was on but this device no longer has a passcode; RootTabView
    /// tells the user once.
    var lockTurnedOffForMissingPasscode = false

    init() {}
}
