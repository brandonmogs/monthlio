# Monthlio

iOS app: SwiftUI, SwiftData (CloudKit-backed when iCloud sync is on), WidgetKit, StoreKit 2. Deployment target iOS 17; built with Xcode 26 or 27.

## Build and test

- The `.xcodeproj` is generated and not committed. Run `xcodegen generate` after cloning and after any change to `project.yml`. CI pins XcodeGen 2.49.0; use the same locally.
- Unit tests:

  ```sh
  xcodebuild test -project Monthlio.xcodeproj -scheme Monthlio \
    -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:MonthlioTests \
    -test-timeouts-enabled YES -default-test-execution-time-allowance 120
  ```

- UI tests: the same command with `-only-testing:MonthlioUITests`; each test takes 10 to 30 seconds. Launch flags are the constants in `Monthlio/App/LaunchArguments.swift`, compiled into the app and the UI test target.
- `StoreKitIntegrationTests` only runs for real from the Xcode IDE (Cmd+U) on iOS 26.3+ simulators. From the command line it skips itself within a two-minute allowance.
- Real-sandbox purchases: the `MonthlioSandbox` scheme (`Scripts/sandbox-check.sh`).
- `NSSQLiteErrorDomain 26` lines in the unit test log come from the store-recovery tests; they are not failures.

## Rules of the codebase

- Schema versions are frozen. Never edit `MonthlioSchemaV1` to `V4`: a model change is a new `MonthlioSchemaV5` plus a migration stage in `MonthlioMigrationPlan`, and `MonthlioSchemaTests` pins the old ones. CloudKit never drops a field, so fields are added, never removed or retyped.
- The app lock and reminders are device settings, stored through `@AppStorage(…, store: SyncPreference.standard)`. `AppSettings` keeps its legacy flags for backups only.
- Every user-facing string goes through the String Catalog. After adding strings with a command-line build, run `Scripts/sync-string-catalog.py <DerivedData> Monthlio/Resources/Localizable.xcstrings Monthlio,MonthlioWidget`.
- Never log user data (names, notes, amounts) with `privacy: .public`. `Scripts/release-lint.py` fails on it.
- `Monthlio/Widgets` is compiled into the app and the widget extension; nothing there may depend on app-only types.
- Commit messages: a lowercase type prefix (`fix:`, `chore:`, `perf:`, `docs:`, `test:`), then a body paragraph that says why.

## Releasing

Follow the Shipping checklist in `README.md`: tests on two iOS versions, the log lint, the sandbox check, the CloudKit schema deploy, the Pro copy in App Store Connect, TestFlight.
