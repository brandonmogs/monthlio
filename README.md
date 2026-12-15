# Monthlio

A lightweight, offline-first monthly expense tracker for iPhone and iPad.
Enter your expenses at whatever cadence they bill and see your true monthly
cost broken down by category.

- Swift 5 / SwiftUI / iOS 17+
- SwiftData for persistence, Swift Charts for the donut, WidgetKit for the
  Home Screen and Lock Screen widgets, StoreKit 2 for the Pro unlock
- No third-party dependencies, no servers, no accounts

## Features

- Dashboard with the monthly total, category donut, budgets, income and
  month-over-month history
- Expenses list with search and sort, past one-time purchases folded
  away; a Recurring tab for everything that repeats, with cancel toggles
  and price-increase flags; a 30-day upcoming timeline with local
  reminders
- Face ID / Touch ID / passcode lock with a privacy shield in the app switcher
- Multi-currency with a base currency and manual rates
- Home Screen and Lock Screen widgets: next charge and monthly total; the
  large size lists the next 30 days; glyphs follow the tinted Home Screen
- JSON backup and restore (`.monthliobackup` files, which open in Monthlio
  from Mail, Messages, AirDrop and Files), CSV import, and CSV export
  (Monthlio Pro)
- Automatic backups: one a week while the app is used and one before every
  restore or erase, the last ten kept in Files under On My iPhone › Monthlio ›
  Backups
- Erase All Data (Settings › Data): a typed confirmation, a copy saved first,
  and with sync on it reaches every device
- iCloud sync (Monthlio Pro, a one-time purchase; free on every device
  for anyone who downloaded Monthlio before Pro existed)
- Custom expense colors (Monthlio Pro), shown on every screen and in widgets
- Categories of your own beside the sixteen built in (Settings › Categories,
  or the link under the category picker): a name, a symbol and a colour,
  with their own budgets, donut slices, list sections and widget tiles.
  Each expense keeps a built-in category underneath, which is what a
  device without the custom one shows
- A code from the developer unlocks Pro on that device: on the Pro page,
  tap the "Monthlio Pro" title five times or hold it for a second and a
  code field appears (VoiceOver: the "Enter a code" action). It is not
  advertised because App Review guideline 3.1.1 bars unlocking features
  with anything but in-app purchase. Accepted codes live as SHA-256
  digests in `ProStore.promoCodeDigests`, and a redeemed code is kept on
  the device as its digest, never in plain text. A digest only hides a
  code that can't be guessed by trying every short string against it, so
  mint new codes with at least twelve random letters and digits
  (`LC_ALL=C tr -dc A-Z0-9 </dev/urandom | head -c 12`) and retire the
  short code in the set today once its holders have redeemed it
- Weekly, biweekly, quarterly and yearly charges on the timeline, in
  reminders and in the widget once they have a next charge date
- "Back Up with Passphrase…": the same backup sealed with AES-GCM under a
  key drawn from a passphrase (PBKDF2 with a salt per file, then HKDF), as
  a `.monthliosealed` file Mail and Files open in Monthlio; restoring one
  asks for the passphrase first. Automatic backups stay plain, under the
  device's own file protection
- "Find Recurring Charges…" in Settings > Data: a bank or card statement
  export (date, description, amount, or debit and credit columns) is
  grouped by merchant, the charges that come back weekly, every two
  weeks, monthly, quarterly or yearly are listed with a tick each, and
  the ticked ones become expenses with the latest amount, the day they
  land on and a guessed category; credits and refunds fall out
- Four app icons (Classic, Mint, Graphite, Sunset) and six tints in
  Settings > Appearance, Pro perks; the icon is iOS's own setting and the
  tint stays on the device
- Siri and Shortcuts: "Add an expense in Monthlio", "What's my monthly
  total in Monthlio" and "What's coming up in Monthlio" (App Intents in
  `Monthlio/Intents`); the answers stay silent while the app lock is on
- Spotlight finds every expense ("Netflix · $15.49/mo · Subscriptions"),
  refreshed from the same pass as the widget snapshot and emptied while
  the lock is on; a result opens the expense
- A Control Center and Lock Screen button (iOS 18) that opens Monthlio on
  a new expense, through `monthlio://add`; the medium widget has the same
  add button and, once its snapshot is a day old, a Refresh button that
  rebuilds it without opening the app
- "What if…" on the Recurring tab: tick a few expenses, see what
  cancelling them would save a month and a year, and mark them cancelled
  in one tap (the Cancelled section's switches take any of it back)
- A tap on the dashboard's headline cycles per month, per year and per
  day (the choice stays on the device); Recurring shows the yearly figure
  under the monthly one
- Price history: every amount change is kept, the Recurring row draws it
  as a sparkline, "Not a price increase" takes a correction back, and each
  January the dashboard says what the subscriptions already running a year
  ago cost then and now
- A weekly digest, off by default: Sunday at 6 PM, how many charges the
  coming week holds and what they add up to, starting with the first by
  name; a tap opens Upcoming, a quiet week sends nothing, and the lock
  keeps names and amounts out of it
- Free trials: "Free trial first" in the form with the trial's last day,
  which is the first charge; nothing counts until then, the row wears a
  Trial badge, Upcoming marks the day, and a reminder fires two days
  before it without any setting
- Undo after deleting an expense; a per-device app lock with a grace
  period; a reminder time of your choosing
- A lock-screen notification per expense: toggle it in the expense form,
  pick the date and time (the next charge is offered), and a recurring
  expense repeats it with its schedule. Reminders show while the app is
  open too, a tap opens the expense, and the notification offers Remind
  Me Tomorrow and Mark Cancelled; a reminder that arrived by sync asks
  this device for permission once, and its row says Notifications off
  while the device can't deliver it
- English source strings in a String Catalog, ready for translation

## Build & run

Requires Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
2.49.0, the release CI generates the project with (the workflow downloads
that exact zip; a Homebrew install is fine locally while it produces the
same project). The `.xcodeproj` is generated and not committed.

```sh
xcodegen generate
xcodebuild -scheme Monthlio -destination 'platform=iOS Simulator,name=iPhone 17' build
xcodebuild test -scheme Monthlio -destination 'platform=iOS Simulator,name=iPhone 17' \
  -test-timeouts-enabled YES -default-test-execution-time-allowance 120
```

The two timeout flags let a test end itself: the StoreKit integration test
caps its run at two minutes, because on the iOS 27.2 simulator a
command-line purchase can wait forever (see Testing purchases). CI passes
the same flags, builds once per job, and when a step fails prints every
failed test with its message (`Scripts/xcresult-report.py failures`) and
uploads the `.xcresult` bundles as a workflow artifact, since the log tail
in the step output cuts the assertion off.

Or open `Monthlio.xcodeproj` after generating and press Run. The scheme
uses `StoreKit/Monthlio.storekit`, so the Pro purchase works in the
simulator without App Store Connect.

**Testing purchases:** on iOS 26.3 and later simulator runtimes the
StoreKit configuration only reaches the simulator when you run or test
from the Xcode IDE (Cmd+R / Cmd+U). From `xcodebuild` the paywall shows
"Try Again" instead of a price and the StoreKit integration test skips
itself. To see the purchase flow, run the app from Xcode, open Settings,
and tap the iCloud sync row. Apple tracks the command-line gap as
FB22237318.

DEBUG builds seed a realistic set of expenses, income, budgets and eight
months of history on first launch. Launch arguments (DEBUG only):

- `-MonthlioSkipSeed` — start empty to see the first-run state
- `-MonthlioTab upcoming` — open on a tab (`dashboard`, `expenses`, `subscriptions`, `upcoming`)
- `-MonthlioLocked` — start with the Face ID / passcode lock engaged
- `-MonthlioLockEnabled` — the lock is on but starts unlocked; `-MonthlioLockGrace <seconds>` sets its grace period (the lock round-trip UI tests)
- `-MonthlioSettings` — open Settings on launch
- `-MonthlioInMemory` — use a throwaway in-memory store and a throwaway preference store, and leave the widget snapshot and pending notifications alone (the UI tests do this)
- `-MonthlioFreshInstall` — a throwaway preference store with no grandfathering, so the paywall shows as it does for a new download
- `-MonthlioGrandfathered` — with `-MonthlioFreshInstall`: an install from before Pro existed (free iCloud sync, no Pro)

The app also opens `monthlio://dashboard` and `monthlio://upcoming`, which
the widgets use as deep links.

## Localization

All user-facing strings live in `Monthlio/Resources/Localizable.xcstrings`
(and `InfoPlist.xcstrings` for the Face ID usage description). Xcode syncs
the catalog when you build in the IDE; `xcodebuild` only emits the
compiler's `.stringsdata`, so after a command-line build run

```sh
Scripts/sync-string-catalog.py <DerivedData> Monthlio/Resources/Localizable.xcstrings Monthlio,MonthlioWidget
```

to add any new keys (both targets compile the catalog, so both are named).
CI runs the script with `--prune` after its build and fails when the
catalog would change, so a key added or dropped without it never reaches
`main`. Plurals use automatic grammar agreement
(`^[%lld expense](inflect: true)`), so translators add plural forms in the
catalog rather than in code.

The catalog carries English (the keys themselves) and Spanish. A new
string needs its Spanish value written into the catalog by hand, under the
key's `localizations.es.stringUnit`; the sync script lists the keys that
have none, and `LocalizationTests` fails until every key has one, with the
same `%@`, `%lld` and `${…}` placeholders as the English. A Spanish
plural is written as the catalog's own plural forms: the value carries
`%#@arg1@` and a `substitutions` entry gives `argNum`, `formatSpecifier`
and the `one` and `other` forms (`%arg gasto`, `%arg gastos`), with the
other placeholders positional (`%2$@`). Foundation's grammar engine, which
the English `^[…](inflect: true)` markup relies on, inflects Spanish only
where the language's assets are installed, which CI's simulators lack, so
the Spanish does not depend on it. The Siri phrases
live in `AppShortcuts.xcstrings` and the Face ID usage description in
`InfoPlist.xcstrings`, both with their Spanish beside the English. The
sync script adds a key as a bare entry (how Xcode stores a key whose
English is the key itself) and does not keep Xcode's `extractionState`;
`--prune` drops the keys the code no longer uses, Spanish included.

The App Store listing (name, subtitle, description, keywords, screenshots)
is localised separately in App Store Connect; the Spanish listing is not
written yet.

## Checks

`swiftlint lint` and `swiftformat Monthlio MonthlioWidget MonthlioTests
MonthlioUITests --lint` read `.swiftlint.yml` and `.swiftformat`, both deliberately
light: whitespace, redundancy and the handful of rules a reviewer would
flag, with line length, trailing commas and the size limits turned off. CI
runs them as an advisory job that never fails the build; the tests job
runs `Scripts/release-lint.py` before its build and the String Catalog sync
after it, and those two do fail it. `periphery scan`
(configuration in `.periphery.yml`) lists code nothing uses; it builds the
whole project, so it runs weekly and on demand (Actions, "Dead code"), not
on every push.

## Shipping checklist

Before every submission, in this order:

1. `xcodebuild test` on the newest iOS simulator and on an iOS 17.5 one
   (CI does both, and fails when the String Catalog is out of step with
   the code; `Scripts/sync-string-catalog.py` after a command-line build).
2. `Scripts/release-lint.py` — fails if any log line writes user data
   (names, notes, amounts) with `privacy: .public`; the unified
   log leaves the device in every sysdiagnose. CI runs it before every
   build, so a green run has passed it already.
3. `Scripts/sandbox-check.sh` — builds the `MonthlioSandbox` scheme (no
   local StoreKit configuration) and confirms Apple's sandbox serves the Pro
   product, which is what App Review sees. The 1.3 (7) rejection was exactly
   this check failing.
4. CloudKit, whenever the model changed since the last release (a new
   `MonthlioSchemaV*`): run a Debug build on a device signed in to iCloud,
   confirm the new `CD_` fields in CloudKit Console, deploy Development to
   Production, then run `Scripts/cloudkit-schema.sh` to check the two
   environments match. TestFlight and the App Store use Production; without
   the deploy every sync export fails.
5. Pro copy, whenever a benefit changed: the product description in
   `StoreKit/Monthlio.storekit` and in App Store Connect
   (`Scripts/asc.py iap --product-id com.monthlio.app.pro --name "Monthlio Pro"
   --description "…"`, 45 characters at most) must name the same benefits
   as the paywall's list in `PaywallView`.
6. Mac, once, before turning on "Make available on Mac" in App Store
   Connect (Pricing and Availability): the build is the iPad app as it is
   (`SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD` in project.yml; "My Mac
   (Designed for iPad)" in Xcode's destinations), so the pass is through
   the lock (Touch ID or the Mac password), the file pickers for backup,
   restore, CSV and statements, the date and color pickers, and the
   widgets in Notification Center. The icon picker hides itself on a Mac,
   which has no alternate icons; the tint stays.
7. Archive and upload, signed in to Xcode (Settings > Accounts) or with
   the API key (`-authenticationKeyPath`, `-authenticationKeyID` and
   `-authenticationKeyIssuerID` on both commands):

   ```sh
   xcodebuild archive -project Monthlio.xcodeproj -scheme Monthlio \
     -configuration Release -destination 'generic/platform=iOS' \
     -archivePath build/Monthlio.xcarchive -allowProvisioningUpdates
   xcodebuild -exportArchive -archivePath build/Monthlio.xcarchive \
     -exportOptionsPlist Scripts/ExportOptions.plist -exportPath build/export \
     -allowProvisioningUpdates
   ```

   The export signs for the App Store and uploads (`destination: upload` in
   the plist). Then install the build from TestFlight (internal group
   "Monthlio team", every build is available to it) on a real phone and
   walk: the paywall and Restore Purchases, the Pro code field, an expense
   notification, both widgets, the app lock.
8. `Scripts/asc.py build` and `submit --confirm`.

Things App Store Connect needs that the code can't do for you:

- **Privacy policy**: published at https://brandonmogs.github.io/monthlio-privacy/
  from the public `monthlio-privacy` repository; keep its `index.html` in
  step with `PRIVACY.md` here (the paywall link and the App Store Connect
  privacy URL both point there).
- **Privacy wording**: `PRIVACY.md` states the on-device protection class
  (data protection until first unlock, the widget summary holds nothing
  under the lock, crash reports stay on the device); the public page must
  say the same, so regenerate `index.html` from it after an edit.
- **Support**: Settings > About and `SupportLinks.support` point at the
  issues page of that public repository, so Issues must be enabled on it
  (Settings > Features on GitHub), and the App Store listing's support
  URL should point there too instead of at this private repository.

- **Monthlio Pro**: create a non-consumable in-app purchase with product ID
  `com.monthlio.app.pro`, and get the Paid Apps Agreement to **Active**
  under Business > Agreements: confirm the legal entity, have the Account
  Holder accept the agreement, and add bank and tax details. While it is
  "New" or pending, the sandbox and App Review get an empty answer from
  `Product.products(for:)`, the paywall says "Monthlio Pro isn't available
  right now", and the review fails under guideline 2.1(b). The
  `Scripts/asc.py check` command prints a reminder because the API can't
  read the agreement. To see what App Review will see, run the app on a
  simulator without the local StoreKit configuration (the `MonthlioSandbox`
  scheme, or `xcrun simctl launch <udid> com.monthlio.app` on an installed
  build): StoreKit then asks Apple's sandbox catalog, and the app logs the
  answer under subsystem `com.monthlio.app`, category `store`
  (`xcrun simctl spawn <udid> log show --info --last 5m --predicate
  'subsystem == "com.monthlio.app" AND category == "store"'`). A newly
  activated agreement takes a while to reach that catalog.
- **App Group**: automatic signing registers `group.com.monthlio.app` for
  the app and the widget; check it appears on both bundle IDs in the
  developer portal if a device build fails to sign.
- **CloudKit**: the Production schema must contain every `CD_` record
  type and field before a build ships, or every sync export fails. Core
  Data creates the Development schema automatically when a Debug build
  runs on a device or simulator signed in to iCloud; after a model change
  run such a build once, confirm the new fields (1.4: `CD_colorHex` on
  `CD_Expense`; 1.5: `CD_reminderDate` on `CD_Expense` and
  `CD_currencyCode` on `CD_MonthSnapshot`; the release after 1.6:
  `CD_updatedAt` on `CD_AppSettings`; the release after 1.7:
  `CD_trialEndsAt` and `CD_customCategoryID` on `CD_Expense` and the
  `CD_CustomCategory` and `CD_PriceChange` record types) in CloudKit
  Console, and deploy Development to Production.
  As of 2026-10-05 the container had never had a schema in either
  environment, and the 1.5 release notes still record that no shipped
  build has synced: Production has yet to be deployed, so this step is
  overdue, not routine. `Scripts/cloudkit-schema.sh` exports both
  environments with `cktool` and diffs them, so the deploy can be checked
  from the terminal.
- **Legacy settings flags**: `AppSettings.notificationsEnabled` and
  `requireAuthentication` were written by 1.3 and earlier; since 1.4 the
  lock and reminders are device settings, and the flags are read once per
  install by `DeviceSettings.migrateIfNeeded` and otherwise only carried in
  backups. One release after 1.5 has reached every active device (App
  Store Connect shows the version split), delete that adoption in
  `MonthlioApp.init`, `mergedLegacyFlags` and `migrateIfNeeded`. The fields
  stay: CloudKit never drops one, and `MonthlioSchemaTests` freezes V1.
- **iPad**: the app now targets iPad, so the listing needs iPad screenshots.

## Layout

```
Monthlio/
  App/          MonthlioApp (launch, store adoption), RootTabView, DeepLink
                (monthlio:// links), LaunchArguments + LaunchOptions (DEBUG launch flags)
  Models/       Expense, AppSettings, CategoryBudget, MonthSnapshot, ExchangeRate,
                CustomCategory, PriceChange, Cadence, ExpenseCategory, CategoryKey
                (a built-in or custom category, and the catalog that resolves one),
                MonthlioSchema (versioned schemas, migration plan)
  ViewModels/   DashboardViewModel (donut selection), ExpenseFormViewModel,
                ExpenseListViewModel (search, sort)
  Views/        Dashboard/, Expenses/, Subscriptions/ (the Recurring tab), Upcoming/,
                Shared/ (CurrencyAmountField and RateField, the text-backed fields;
                  FieldDraft, the state of a Settings field that writes when left;
                  CurrencyPicker, the searchable currency list),
                Settings/ (SettingsView plus one file per section; BackupRestore is
                  the restore flow the Data section and RootTabView share;
                  CustomCategoriesView, the user's own categories)
  Services/     figures: ExpenseCalculator, UpcomingChargeCalculator, BudgetEvaluator,
                  SnapshotService
                money: CurrencyConverter, CurrencyStore, BaseCurrencyChange,
                  BaseCurrencyConversion
                history: PriceHistory (the price changes, the sparkline series,
                  the year-on-year comparison)
                search: SpotlightIndexer (the Core Spotlight items, from the sync pass)
                statements: StatementImporter (merchants, intervals, candidates)
                files: BackupDocument (and the .monthliobackup and .monthliosealed types),
                  BackupCipher (the passphrase seal), BackupService,
                  AutomaticBackups, CSVParser, CSVImporter, CSVAliases, CSVExporter
                store: StoreOpener, StoreMaintenance, DataErasure, RowCommit, ModelContext+Save,
                  SyncPreference, SyncStatusMonitor, ICloudAccount, DeviceSettings,
                  DeletedExpenseBuffer (undo)
                device: AppLockService, PrivacyShield, NotificationScheduler,
                  NotificationRouter (the delegate: foreground delivery, taps, actions),
                  WidgetSnapshotWriter, Haptics, DiagnosticsLog
                ProStore (StoreKit 2), SampleData (DEBUG seed)
  Widgets/      WidgetSnapshot (model, timeline builder), MonthlioWidgetViews,
                CategoryTile, ColorHex, Calendar+Monthlio; compiled into the app
                and the extension
  Utilities/    CurrencyFormatting, CurrencyInput and RateInput (field text), CurrencyCatalog,
                Decimal+Extensions, MoneyLimits, SupportLinks, PreviewContainer
  Resources/    asset catalog, string catalogs, privacy manifest
MonthlioWidget/ WidgetKit extension (bundle, provider)
MonthlioTests/  unit tests, one file per service, model, view model and migration
MonthlioUITests/ UI smoke tests; launch flags come from Monthlio/App/LaunchArguments.swift
Scripts/        asc.py (App Store Connect), sandbox-check.sh, cloudkit-schema.sh,
                release-lint.py, sync-string-catalog.py, xcresult-report.py,
                make-icon-themes.swift (the three alternate icons and the four
                  picker previews from the light icon)
                make-icon-variants.swift (the dark and tinted icon appearances
                from the light 1024, after the icon is redrawn)
StoreKit/       local StoreKit configuration for testing purchases
```
