# Architecture

This is the design doc behind this project's structure. It predates most of the
code and is kept here as a reference for *why* things are laid out the way they
are, not just *what* is where — see `CLAUDE.md` for the current, code-derived
summary.

## Context

This app is a native iOS client (Swift/SwiftUI) for [Vikunja](https://vikunja.io),
the open-source task manager people commonly self-host. Since every user points
the app at their own instance (their own URL, their own backend version, their own
configuration), the app needs:

1. A clear module/folder structure under **MVVM**.
2. A network abstraction layer so that a change in Vikunja's API doesn't force
   changes to views/view models — only to the networking layer.
3. A way to coexist with instances on different backend versions, each with its
   own set of enabled/disabled features.

Decisions locked in from the start: **SwiftUI only**, **Swift Package Manager,
multi-module**, **no local persistence for now** (everything is re-fetched from the
server; offline support is a later phase).

**Implementation status**: `VikunjaCore`, `VikunjaNetworking`, `VikuAuth`,
`VikuNavigation`, `VikuDesignSystem` (colors — brand/priority/surface/
semantic/swatch — plus typography, spacing, radius, and the toast system),
`VikuUI` (`ScreenLoadState`, `VikuStatusView`, section-header style),
`Features/Onboarding`, the `AppContainer` composition root, and the top-level
navigation shell (onboarding → floating tab bar, one `NavigationStack` per tab)
are built (see `Packages/` and `Viku/`). `Features/Projects` is built end to
end: a collapsible parent/child project tree with a per-row task-completion
tally, project creation (title + color + parent), a project overview
(subprojects + tasks grouped by status), task completion toggle, and task
deletion. It pushes into `Features/Tasks`'s task detail screen — inline
title/description editing, completion, due date, priority, label editing
(add/remove/create), relation editing (`dependsOn`/`blocks` + other kinds, via
a kind-then-task picker), a comment thread (read + post), file attachments
(upload via file importer, QuickLook preview, delete), and tap-through to a
related task's own detail screen — built as a leaf screen with no navigation
stack of its own. `Features/Tasks` also owns the quick-add task sheet reachable
from the tab bar's FAB. `Features/Home` is a "Today" screen built end to end:
every project's tasks, merged and grouped by due date, with the same
completion toggle and tap-through into `Features/Tasks`. `Features/Settings`
is fully built as multi-account management — list, add, edit, delete, and
switch the active connection, all through `AccountStoreProtocol`. Task and
project mutation (create/update/delete), label CRUD + association, relation
add/remove, and task comment fetch/add are all wired through `VikunjaNetworking`
end to end. `Features/Search` searches the local task cache with optional Quick Add shortcut filters.

---

## 1. Module structure (Swift Package Manager)

A thin Xcode project (just the app shell / composition root) plus several local
Swift Packages. Layer boundaries are enforced by the compiler, not by discipline —
if `Features/Tasks` tries to import `VikunjaNetworking` directly, it won't build.

```
vikunja-ios/
├── Viku.xcodeproj          # shell: app entry point + composition root
├── Viku/
│   ├── VikuApp.swift       # @main, builds the AppContainer and injects it
│   ├── AppContainer.swift     # composition root: builds concrete implementations
│   │                           # and injects them as protocols into each feature
│   ├── RootView.swift         # onboarding vs. main tab bar
│   └── Navigation/
│       ├── AppTab.swift               # the tab enum (iOS-26-only Tab APIs live here,
│       ├── MainTabView.swift          # not in a package, since packages floor at iOS 17)
│       └── QuickAddButton.swift       # bare circular FAB → presents Tasks' quick-add sheet
│
└── Packages/
    ├── VikunjaCore/               # 100% pure Swift, no networking, no UI
    │   └── Sources/VikunjaCore/
    │       ├── Domain/            # domain models (Task, Project, User, Label,
    │       │                      # TaskRelation, RelationKind, TaskComment,
    │       │                      # ToastStyle, InstanceAccount, InstanceURL...)
    │       ├── Protocols/         # Task/Project/Label/TaskRelation/TaskComment
    │       │                      # RepositoryProtocol, AuthServiceProtocol,
    │       │                      # AccountStoreProtocol,
    │       │                      # InstanceClientFactoryProtocol, ToastPresenting
    │       ├── Capabilities/      # VikunjaServerInfo, CapabilityProvider
    │       └── Errors/            # VikunjaError (domain-level, not HTTP)
    │
    ├── VikunjaNetworking/         # the ONLY place that knows a REST API exists
    │   └── Sources/VikunjaNetworking/
    │       ├── Client/            # APIClient protocol + URLSessionAPIClient
    │       ├── Endpoints/         # every /api/v1 route (task/project/label CRUD,
    │       │                      # relations, comments, search) in one file
    │       ├── DTOs/              # Codable models mirroring the server's JSON
    │       ├── Mappers/           # DTO -> domain model (VikunjaCore), incl.
    │       │                      # TaskMapper.merge for safe partial updates
    │       └── Repositories/      # implement VikunjaCore's protocols
    │                              # (incl. VikunjaInstanceClientFactory)
    │
    ├── VikuAuth/               # multi-account/instance + Keychain
    │   └── Sources/VikuAuth/
    │       ├── KeychainAccountStore.swift   # implements Core's AccountStoreProtocol
    │       └── Keychain.swift               # internal Keychain Services wrapper
    │
    ├── VikuNavigation/         # pure SwiftUI/Observation, no networking, no deps
    │   └── Sources/VikuNavigation/
    │       ├── AppRouter.swift    # AppRouter (one per tab stack, in the environment) + AppRoute
    │       ├── Router.swift       # generic Router<Route: Hashable>, wraps NavigationPath (intra-feature)
    │       └── DeepLink.swift     # DeepLink enum + DeepLinkRouter (external entry points — §2c)
    │
    ├── VikuDesignSystem/       # color/typography/spacing/radius tokens; toast + haptics systems (growing set)
    │   └── Sources/VikuDesignSystem/
    │       ├── Toast/             # ToastCenter (implements Core's ToastPresenting), ToastView, toastHost(_:)
    │       └── Haptics/           # HapticFeedbackCenter (implements Core's HapticFeedbackPresenting), View.vikuHaptic(_:trigger:)
    │
    ├── VikuUI/                 # shared non-token view primitives; depends only on VikuDesignSystem
    │   └── Sources/VikuUI/
    │       ├── ViewState/        # ScreenLoadState<Value> (idle/loading/loaded(Value)/failure)
    │       └── Components/       # VikuStatusView (empty/error state), View.vikuSectionHeader()
    │
    ├── VikuRichTextEditor/     # HTML editing with a native toolbar and a bundled WebKit adapter
    │
    └── Features/
        ├── Onboarding/            # "connect to your instance" — built end to end
        ├── Home/                  # "Today" tab — built end to end (every project's tasks, by due date)
        ├── Projects/              # projects tab — built end to end (list, tree, overview, create, delete)
        ├── Search/                # search tab (iOS 26 `.search` role) — local task search
        ├── Settings/              # settings tab — built end to end (multi-account: list/add/edit/delete/switch)
        ├── Tasks/                 # task detail (presented above the tabs) + quick-add sheet
        └── ...
```

### Dependency rules

This is what protects the app when Vikunja's API changes:

- `VikunjaCore` → depends on nothing.
- `VikuNavigation` → depends only on `VikunjaCore` (its `AppRoute` cases carry
  domain values); pure SwiftUI/Observation otherwise.
- `VikunjaNetworking` and `VikuAuth` → depend on `VikunjaCore` (they implement
  its protocols), but **nothing else depends on them except the composition root**.
- `VikuDesignSystem` → depends on `VikunjaCore` too, for the same reason:
  `ToastCenter` implements Core's `ToastPresenting` protocol (and
  `HapticFeedbackCenter` implements `HapticFeedbackPresenting`), so a ViewModel
  can take a toast or haptic dependency via constructor injection without
  importing `VikuDesignSystem` or SwiftUI. Every other token in the package
  stays dependency-free.
- `VikuUI` → depends only on `VikuDesignSystem` (its `VikuStatusView` uses the
  tokens). Holds the cross-feature view primitives that aren't tokens
  (`ScreenLoadState<Value>`, `VikuStatusView`, `View.vikuSectionHeader()`), so
  they live in one place instead of being copied per feature.
- `VikuRichTextEditor` → depends only on `VikuDesignSystem`. Its SwiftUI API
  accepts an HTML snapshot and emits document-scoped readiness, edits, and
  failures. The caller owns persistence, synchronization, and recovery.
  Tiptap, WebKit, and the bridge stay internal to the package.
- `Features/*` → depend on `VikunjaCore` (protocols + models), `VikuNavigation`,
  `VikuDesignSystem`, and shared UI packages as each needs. None **ever** import
  `VikunjaNetworking` directly.
  Views use `VikuDesignSystem` tokens (`VikuColor`, `VikuFont`,
  `VikuSpacing`, `VikuRadius`) instead of hardcoding colors, fonts,
  spacing, or corner radii — that's what keeps the app visually consistent as
  `VikuDesignSystem` grows.
- The app / composition root → the only place that knows both `VikunjaCore`'s
  protocols and `VikunjaNetworking`/`VikuAuth`'s concrete implementations, and
  wires them together. It's also the only place that knows about every Feature's
  root view at once (to build the tab bar) — Features never reference each other.

If Vikunja changes its API tomorrow (renames a field, changes an endpoint, adds a
resource), the change stays contained to `VikunjaNetworking`. Features and their
view models never notice, because they only know about protocols and domain
models.

---

## 2. MVVM per feature

Each `Features/<Name>` folder follows the same internal shape:

```
Features/Tasks/Sources/Tasks/
├── Models/            # (view-specific state, if needed — not domain models)
├── ViewModels/
│   └── TaskListViewModel.swift
├── Views/
│   ├── TasksRootView.swift   # public: the tab's root content + any
│   │                         #   .navigationDestination(for: TasksRoute.self)
│   ├── TaskListView.swift    # internal: content, reads @Environment(AppRouter.self)
│   └── TaskRowView.swift
└── Navigation/
    └── TasksRoute.swift      # feature-local route enum (feature-private payload only)
```

- **Model**: comes from `VikunjaCore.Domain` (e.g. `VikunjaTask`, `Project`). No
  network models here — those are DTOs and stay locked inside `VikunjaNetworking`.
  A feature that also needs view-only state keeps *feature-specific* state in its
  own `Models/` — never a domain model. State primitives shared across features
  are not copied per feature: the request-lifecycle enum is `VikuUI`'s
  `ScreenLoadState<Value>`, and user-facing error copy is `VikunjaCore`'s
  canonical `VikunjaError.displayMessage`.
- **ViewModel**: `@Observable` (or `ObservableObject` if the iOS minimum requires
  it), receives a protocol via **constructor injection**, never a concrete
  networking class:

  ```swift
  // VikunjaCore/Protocols/TaskRepositoryProtocol.swift
  public protocol TaskRepositoryProtocol {
      func fetchTasks(projectID: Project.ID) async throws -> [VikunjaTask]
      func update(_ task: VikunjaTask) async throws -> VikunjaTask
  }

  // Features/Tasks/ViewModels/TaskListViewModel.swift
  @Observable
  final class TaskListViewModel {
      private let repository: TaskRepositoryProtocol
      init(repository: TaskRepositoryProtocol) { self.repository = repository }
      ...
  }
  ```

- **View**: pure SwiftUI, only reads state from the ViewModel and sends it
  intents. Zero business logic, zero networking knowledge.
- **Navigation**: one mechanism for anything that crosses a feature boundary,
  one for anything that doesn't (architecture audit F-12 collapsed five ad-hoc
  styles into these two).
  - **Cross-feature**: `VikuNavigation.AppRoute` — an app-wide `Hashable` enum
    (`taskDetail(VikunjaTask, Project)`, `projectOverview(Project)`; cases
    carry `VikunjaCore` domain values only) — pushed onto
    `VikuNavigation.AppRouter`, an `@Observable`/`@MainActor` wrapper around
    one tab's `NavigationPath`. The app target creates one `AppRouter` per tab,
    binds the tab's `NavigationStack(path:)` to it, and puts it in that stack's
    environment; any screen — however deep, across module boundaries — reads
    `@Environment(AppRouter.self)` and calls `push`. A single
    resolver in the app target (`Viku/Navigation/AppDestinations.swift`) maps
    each `AppRoute` to a concrete screen. Tab routers let the app shell present
    an initial task detail above the tabs with its own `NavigationStack` and
    `AppRouter`, so the task's bottom toolbar never competes with the tab bar.
    `TaskDetailPresenter` presents it from UIKit with a push-style slide and
    an interactive back swipe from anywhere on the screen to close, which `fullScreenCover` can't offer.
    The tab's path stays in place beneath it. A project route from a task dismisses the cover and opens the
    project in the Projects tab. Because `.navigationDestination(for:)` keys off
    the stable value in the path, the pushed screen and its view model survive re-renders
    — this replaced the `(T) -> AnyView` destination closures and the
    `...DestinationBox` identity workarounds.
  - **Intra-feature**: a feature-local `Route` enum carries private payloads
    (e.g. `ProjectsRoute.projectOverview(ProjectNode)` carries the loaded subtree).
    These values are pushed onto the tab's `AppRouter` path via its generic
    `push(_ route: some Hashable)` and resolved by the feature's own
    `.navigationDestination(for: Route.self)` on that stack. Settings follows
    this pattern too: its local `SettingsRoute` values share a path with the
    app-owned documentation article's `AppRoute`. `Router<Route>` remains
    available for entirely self-contained flows.

This keeps "V" and "VM" cleanly separated from "M", and the Model never knows HTTP
exists — only `VikunjaNetworking` does.

**A feature with no top-level screen of its own**: `Features/Tasks` owns the
task-detail screen (presented by the app shell above the tabs) and the
quick-add sheet (presented as a `.sheet` by
`MainTabView`'s FAB). It owns no `NavigationStack`/`Router`; `TaskDetailView`
navigates to a related task, its project pill, or a just-created duplicate by
pushing an `AppRoute` onto the hosting stack's `AppRouter` — it never imports
`Projects` or knows what screen a route resolves to. No feature ever imports
another feature's package.

---

## 2b. Top-level navigation: onboarding → floating tab bar

`Viku/RootView.swift` is the only place that switches between the two
top-level app states: no saved account (`OnboardingFlowView`, from
`Features/Onboarding`) and an active account (`MainTabView`). It holds this as
plain `@State private var connectedAccount: InstanceAccount?` — two states don't
need a dedicated enum. It re-reads the active account from
`AccountStoreProtocol` on launch (async Keychain lookup, so a `ProgressView`
covers the gap rather than flashing onboarding first) and again whenever
`MainTabView` reports `onAccountsChanged` — fired by `Features/Settings`'
connection screens after switching accounts, deleting the active one, or
editing its own address. `MainTabView` is rendered keyed by
`.id(connectedAccount)`, so any of those changes tears the whole tab shell
down and rebuilds it against the new account, since every tab's view models
were constructed against the old account's `baseURL` and don't observe
changes to it. Deleting the last saved account surfaces here too: the re-read
comes back `nil` and `RootView` slides onboarding over the shell, unmounting it
once covered.

Onboarding saves the account as soon as sign-in succeeds, but `RootView` only
re-reads it when the person leaves the confirmation screen (`prepareApp`), so
the flow isn't replaced under them. If the app is closed in between, the next
launch opens with that account.

Onboarding is a layer above the tab shell, both on the first run and when
previewed from Settings, so the hand-off is one continuous movement.
`prepareApp` mounts the shell underneath, `onLeave` starts the timeline in
`RootView.revealApp()`, and the ready card grows into the background of the
first screen before the layer fades and is removed. `RootView` publishes the
progress as an `AppArrival` in the environment (`VikuDesignSystem`): `TodayView` turns it into a
one-time `VikuCascade` of its rows, which waits for the tasks if they are still
loading, and `MainTabView` brings in the tab bar and quick-add button last.
Outside that hand-off the phase is always `.complete` and nothing animates.
With Reduce Motion the layer only fades out.

`MainTabView` (`Viku/Navigation/MainTabView.swift`) is the floating, Liquid
Glass bottom tab bar — the default rendering for `TabView` built with the modern
`Tab(value:)` API on iOS 26+, no extra styling code required. It owns one
`NavigationStack` + `AppRouter` per tab (held in `@State`, so switching tabs
never resets where you were in another one — the same pattern Apple's own
Music/App Store apps use — and rebuilt on account switch via
`.id(connectedAccount)`), each hosting a Feature's stack-less `<Name>RootView`
and the shared `.appDestinations(...)` resolver. Settings uses the same
arrangement to open app-owned documentation; `SettingsRootView` resolves only
its feature-local `SettingsRoute` values. Session-expiry navigation still uses
that tab's router to open the reconnect form.

Settings' Help section opens `AppRoute.documentationIndex`. The index and article
screens live in `Viku/Documentation`, alongside an ordered article catalog and
localized Markdown under `Content/en.lproj` and `Content/es.lproj`. The app bundles
all guide text for offline reads; `VikuUI.BundledMarkdownLoader` selects a supported
language with English fallback. Bundled help focuses on practical steps, examples,
and essential limitations. Extended guides live in `docs/guides/en/` and
`docs/guides/es/`; README links point to the extended English guides. Keep both
layers accurate when behavior changes: app help explains how to use a feature,
while extended guides cover detailed behavior, troubleshooting, and compatibility
policy.

Project notification screens share one cached `NotificationsViewModel` in Settings.
Preset selection is derived from saved events and assignment filters: no events
means Disabled, only assignment creation with the `only_me` filter means
Recommended, and other combinations mean
Customize. Preset writes reuse `WebhookSyncCoordinator`; they require the server
and have no durable offline queue. Event toggles and presets render optimistically
in memory; only successful reconciliation persists the selection. Errors and
cancellation restore the previous selection, with errors offering toast feedback
for retry, including server conflicts. The ViewModel rejects overlapping writes
because each reconciliation covers the complete configuration. Controls visibly
disable during saves, and the changed event shows delayed saving feedback.
The first notification settings load shows a spinner immediately and keeps it
visible for at least one second. Returning with an already loaded ViewModel shows
cached content immediately without restarting the spinner. Loaded content replaces
that area without animating the screen height. These presentation waits never
delay networking or persistence. Third-party webhook counts fade in when their
lookup completes; control animations respect Reduce Motion.
Project customization groups task notifications (assignments, comments,
attachments, creation and deletion) separately from project access notifications.
Assignments use one compact menu row with three exclusive choices per project:
Do Not Notify removes `task.assignee.created`; Only Me and Anyone enable that event
and PATCH the relay's project preference to `only_me` or `all`. Filters are
stored alongside notification settings per connection/project, with `all` as
the backward-compatible default. The relay filter is confirmed before enabling
the webhook; a filter-only change does not reconcile webhooks. If webhook setup
fails after the relay accepted its filter, the event selection rolls back and
the confirmed filter remains saved for retry. Writes require connectivity and
have no durable offline queue. Cached selections remain readable offline.
There is no relay preference read endpoint: local state cannot recover filters
set outside this installation.

Overdue notification grouping is saved per connection in `NotificationSettings`.
Its toggle lives below Overdue Tasks in Notifications, hidden together with the time picker
when push or the overdue event is off. Disabling either retains the grouping
choice. Changes save locally and PATCH only that connection's relay registration,
without webhook reconciliation or fanout. Relay failures remain best effort:
launch synchronization and enabling push reapply the connection's saved choice.
There is no pending-state UI or durable request queue for this preference.

Background registration verification is separate from explicit mutations;
a saved destination allows event editing while verification runs. Technical
details read the saved registration offline; other project webhooks require a server fetch and
retain their last successful list in memory across failed refreshes. Their details
screen exposes loading, empty, failure, and retry states without changing any
third-party webhook.

Documentation supports basic GitHub-style alerts through
`VikuUI.MarkdownAlertParser`: `NOTE`, `TIP`, `IMPORTANT`, `WARNING`, and `CAUTION`.
Write the exact uppercase marker on its own line, at column zero, with a blank
line before the block (or at the start of the article):

```markdown
> [!TIP]
> Long press a task and drag it onto another to create a dependency.
>
> **Markdown**, links, and lists work inside the alert.
```

Prefix every body line with `> ` and blank paragraphs with `>`. End the alert
with an unquoted blank line. Custom titles, nested alerts, and alerts inside
lists are unsupported; unknown markers and empty alerts remain ordinary quotes.
Fenced code examples are preserved. `MarkdownContentView` renders the resulting
sections using Textual, with app-localized alert labels and palette tokens.
Selection is available within each Textual section; a single selection cannot
span an alert boundary. Keep reference-style link definitions in the section
that uses them, since sections are parsed independently.

```swift
TabView(selection: $selection) {
    Tab(AppTab.home.title, systemImage: AppTab.home.systemImage, value: .home) {
        NavigationStack(path: $homeRouter.path) {
            HomeRootView(viewModel: todayViewModel)
                .appDestinations(container: container, account: account)
        }
        .environment(homeRouter)
    }
    Tab(AppTab.projects.title, systemImage: AppTab.projects.systemImage, value: .projects) {
        NavigationStack(path: $projectsRouter.path) {
            ProjectsRootView(/* view-model + make…ViewModel closures from AppContainer */)
                .appDestinations(container: container, account: account)
        }
        .environment(projectsRouter)
    }
    Tab(AppTab.settings.title, systemImage: AppTab.settings.systemImage, value: .settings) {
        SettingsRootView(/* account + make…ViewModel closures from AppContainer */)
    }
    Tab(value: AppTab.search, role: .search) {   // separated glass pill, iOS 26 search role
        NavigationStack(path: $searchRouter.path) {
            SearchRootView(viewModel: searchViewModel)
                .appDestinations(container: container, account: account)
        }
        .environment(searchRouter)
    }
}
.tabBarMinimizeBehavior(.onScrollDown)
.overlay(alignment: .bottomTrailing) {           // bare circular FAB, not a system accessory
    QuickAddOverlay(container: container, account: account)   // owns the FAB + its sheet's @State
}
```

The FAB is a plain `.overlay`, **not** `.tabViewBottomAccessory`: that API
always paints a system glass background behind its content and centres it over
the tab bar — neither suppressible nor corner-anchorable — so it can't match
the mockup's bare floating button. It presents `Features/Tasks`'
`QuickAddSheetView`.

Quick Add has one production layout in every build configuration: a title input,
project/priority/date/label/reminder chips, and an arrow button to create the task.
Picker choices edit the draft until creation is accepted by the local repository.
The draft supports one reminder; removing its linked due date requires confirmation
to remove both, while removing the reminder alone keeps the due date. Absolute
reminders remain independent. Quick Add Magic controls text interpretation and
the localized dialect examples shown only while the input is empty.
Magic is an account-scoped Vikunja setting with durable offline writes, shared
by Settings, Search, and related-task creation.

The relation picker can create the other task instead of selecting one. Task
details builds that Quick Add itself. Home and a project's List or Kanban can't
import Tasks, so they push `AppRoute.createRelatedTask(RelatedTaskDraft)` once the
picker is dismissed, and the tab shell presents the sheet. It starts in the
original task's own project, and saving queues the relation through the offline
repository, which waits until both tasks have synced.

The tab shell owns one FAB and hides it on task details, in Settings, and
during bulk selection. The sheet defaults its project from context.
`AppContainer` owns a `QuickAddContext` (an
`@Observable` conforming to `VikunjaCore`'s `QuickAddContextTracking`, injected
the same way `ToastCenter`/`ToastPresenting` is). A visible `ProjectOverview`
registers its project via `markVisible()`/`markHidden()`
(`onAppear`/`onDisappear`). The stack lets a departing overview release its
scope even if another overview has already appeared. `preselectedProjectID`
reads the most recently registered active scope. `MainTabView`'s
`QuickAddOverlay` — a child view split out so the FAB/sheet `@State` never
re-evaluates `MainTabView`'s body (which would rebuild every tab's
`NavigationStack` and view models and blank the screen behind the sheet) —
snapshots that id in the tap handler (not in `body`, so the `@Observable`
read doesn't rebuild the sheet's view model when a scope enters/leaves the
stack) and hands it to `makeQuickAddTaskViewModel`; when it's
`nil`, the quick-add sheet falls back to the account's Vikunja default project
(`settings.default_project_id` from `GET /api/v1/user`, via
`UserRepositoryProtocol`). That request is **not** made when the sheet opens —
`AppContainer.refreshDefaultProject` fetches it once per launch (and on
account switch, from `RootView`) and caches it on device in
`DefaultProjectStore` (`UserDefaults`, keyed by account id);
`makeQuickAddTaskViewModel` reads that cache synchronously and passes it as
`accountDefaultProjectID`.

`AppTab`, `MainTabView`, `QuickAddOverlay`, and `QuickAddButton` live in the app target, not a
package, because `Tab(role:)` and `.tabBarMinimizeBehavior` are iOS-26-only
APIs, while every package floors at `.iOS(.v17)` for portability (see
`CLAUDE.md` § Conventions). `AppTab` is also the one enum allowed to know about
every Feature's tab at once — Features themselves never reference each other.

The Profile tab uses the active connection's cached avatar with an initials
fallback. Holding Profile or tapping Change in Settings opens the account
switcher above the current tab. Swiping a row reveals edit and remove actions.
Adding and editing close the switcher before pushing the form onto the current
tab's stack. Returning from a form reopens the switcher.

---

## 2c. External entry points: deep links and App Intents

Today and Calendar use the deep-link router to open their tab or the Quick Add
sheet in the displayed connection. The Lock Screen accessory widget, Control
Center control, and Open Quick Add shortcut open the same sheet. Siri's Add
Task shortcut saves a task in the background.

**`DeepLink` + `DeepLinkRouter` (`VikuNavigation`).** `DeepLink` is a
dependency-free enum of external destinations for Quick Add, task notifications, and project widgets.
`DeepLinkRouter` is an `@Observable`/`@MainActor` box holding one pending
`DeepLink` — set by whoever received the external trigger, drained by the screen
that acts on it. It lives in `VikuNavigation` (next to `AppRouter`) for
two reasons: it's a navigation primitive, and `VikuWidgetKit` has to import
it so a widget-side App Intent can construct a `DeepLink` without depending on
the app target.

**Feeding the router:**

- **URL scheme.** The app registers its scheme (an `Info.plist`
  `CFBundleURLTypes` entry — the one reason the otherwise-generated Info.plist
  is checked in — set from the `$(VIKU_URL_SCHEME)` build setting, so it's
  `viku` in Release and `viku-dev` in Debug to keep a dev and a prod
  install from clashing). `RootView`'s `.onOpenURL` parses `<scheme>://quick-add`
  into a `DeepLink` (parsing stays in the app target, since the scheme string is
  `VikuWidgetKit`'s `VikuWidgetConfig.urlScheme`) and calls
  `router.open(_:)`. The Project widget sends the connection UUID with both
  its `project` and `quick-add` links. The app validates the project in that
  connection's local repository and activates the connection before opening
  the project or presenting Quick Add with the project selected.
- **App Intents.** `OpenQuickAddIntent` (`openAppWhenRun = true`) calls
  `DeepLinkRouter.shared.open(.quickAdd(...))` from its `perform()`.

**Draining the router.** `MainTabView`'s `QuickAddOverlay` — the same child view
that owns the FAB and its sheet (§2b) — observes `router.pending` via
`.onChange` (a link that lands while the shell is up) plus `.task` (a link
already parked at cold launch, before the tab shell existed), presents the
quick-add sheet, and clears the router. This stays in `QuickAddOverlay` rather
than `MainTabView` for the same reason the FAB state does: reading the router in
`MainTabView`'s body would rebuild every tab's `NavigationStack`.

**Two decisions worth recording:**

- **A process-wide singleton (`DeepLinkRouter.shared`), not an App Intents
  `@Dependency`.** `@Dependency` + `AppDependencyManager` registration races the
  intent's `perform()` when `openAppWhenRun` cold-launches the app, and failed
  in practice. `AppContainer` holds `DeepLinkRouter.shared`, so the intent
  (whose `perform()` runs in the app's process) and the UI observe one instance.
- **The app's intents live in the app target.** The Control Center control
  uses a separate `QuickAddControlIntent` in `VikuWidgetKit`.
  An App Intent type registered in *both* the app and the widget extension (via
  a shared framework) breaks Siri's App Shortcut dispatch — Siri matches the
  phrase, then can't launch the app. So the intent behind the
  `AppShortcutsProvider` (`VikuShortcuts`, which has to be in the app target
  anyway) stays app-only, and the control gets its own hidden
  (`isDiscoverable = false`) intent. The control and `OpenQuickAddIntent`
  both route through `DeepLinkRouter.shared`.

Siri phrases are localized in `AppShortcuts.xcstrings` — Siri matches phrases in
its own language, not by the words the user speaks, so an English-only phrase
list is invisible to a non-English Siri.

`VikuShortcuts` runs `CreateTaskIntent` in the background. Siri requests its
required title parameter, then the intent uses the shared app container and
holds a database execution window for the save. `DefaultProjectTaskCreator`
validates the active account's cached default project and passes the literal
title to the same offline task repository used by Quick Add. The repository
commits the task and queued mutation before the intent confirms the save.

---

## 3. Network abstraction layer (protection against API changes)

Three layers, each with a single responsibility:

**a) `APIClient` — generic transport, knows nothing about Vikunja**

```swift
public protocol APIClient: Sendable {
    func send<Response: Decodable & Sendable>(_ endpoint: Endpoint) async throws -> Response
    func send(_ endpoint: Endpoint) async throws // no response body
}
```

The concrete implementation (`URLSessionAPIClient`, an `actor`) is built with a
base URL and an optional `@Sendable () async -> String?` token provider,
attaches the bearer header per request, and maps raw HTTP status codes to
domain-level `VikunjaError`. An `Endpoint` is a plain struct (path, method,
query, body `Data`), with an `Endpoint.encoding(path:method:body:)` helper that
JSON-encodes an `Encodable` body — adding/changing a route means touching the
single `VikunjaEndpoints` file.

**b) DTOs + Mappers — the buffer against JSON changes**

DTOs (`TaskDTO`, `ProjectDTO`, ...) are a *tolerant* mirror of the real JSON
(optional fields where the server added them recently, explicit `CodingKeys`). A
`Mapper` converts a DTO into a `VikunjaCore` domain model. If Vikunja renames or
adds a field, you touch the DTO and the mapper; the domain model and everything
upstream (ViewModels, Views) stays untouched.

One quirk this layer absorbs: Vikunja's task-update endpoint is a **full
replace** — any field missing from the request body is reset server-side, not
left alone. So `VikunjaTaskRepository.update` first `GET`s the current task and
`TaskMapper.merge(_:onto:)` overlays only the fields `VikunjaTask` actually
tracks, carrying every other field (including ones the domain model doesn't
model at all — `percent_done`, `reminders`, ...) through untouched. `TaskDTO`
deliberately holds that long tail of never-mapped fields for this reason.
Relations and labels aren't in the task body at all — they have their own
endpoints (`/tasks/{id}/relations`, `/tasks/{id}/labels`) behind
`TaskRelationRepositoryProtocol` / `LabelRepositoryProtocol` — so a caller that
edits a task has to re-attach the relations/labels it already loaded onto the
update response itself (see `Features/Tasks`). Comments are the same shape
again: their own endpoint (`/tasks/{id}/comments`) behind
`TaskCommentRepositoryProtocol`, mapped by `CommentMapper`. Vikunja stores a
comment's body as its rich-text editor's HTML output — `CommentDTO.comment` is
carried through as-is; rendering it as plain text is a `Features/Tasks`
concern (`CommentTextFormatter`), not something this layer strips.

Code blocks that declare a language are colored by `CodeHighlighter` (in
`VikuDesignSystem`), an actor that runs a trimmed Highlight.js build in
JavaScriptCore. `tools/rich-text-editor` generates that build and gives the
description editor the same highlighter. The engine loads
on the first such block, results are cached in memory, and blocks with no
language or more than 500 lines stay plain.

Images embedded in a description or comment follow the web editor's storage
format: an uploaded image is an attachment of the task, stored as
`<img data-src="{instance}/api/v1/tasks/{id}/attachments/{id}" src="#">`.
`RichText.parse` turns it into a `.image` block, and `RichTextView` loads it
through an `InlineImageLoading` set with `.richTextImageLoader(_:)`.
`InlineImageSource.resolve` (in `VikunjaCore`) decides how: an attachment of
the account's own instance goes through the authenticated attachment download
(the `xl` preview inline, the original in QuickLook), any other `https` image
through `PublicImageFetcher` with no credentials, and everything else
(`http`, another instance's attachment) is not loaded, so the token never
leaves its instance. `InlineImageLoader` keeps results in memory only, one
loader per account in `AppContainer`; images are not available offline.

**c) `Repository` — implements `VikunjaCore`'s protocols**

```swift
final class VikunjaTaskRepository: TaskRepositoryProtocol {
    private let client: APIClient
    func fetchTasks(projectID: Project.ID) async throws -> [VikunjaTask] {
        let dtos: [TaskDTO] = try await client.send(.tasks(projectID: projectID))
        return dtos.map(TaskMapper.toDomain)
    }
}
```

This is the piece injected into the `AppContainer` and handed to Features **as a
protocol**. If the API changes, worst case you rewrite `APIClient`, `Endpoint`s,
DTOs, and `Mapper`s — zero changes in `VikunjaCore` or `Features`.

---

## 4. Different instances, different server versions

Solved with **runtime feature detection**, not hand-rolled `if version > X` checks
scattered everywhere. Vikunja exposes a public `GET /api/v1/info` endpoint that
returns the server version and flags like `caldav_enabled`, `totp_enabled`,
`max_file_size`, registration limits, etc. — this maps directly onto the design:

```swift
// VikunjaCore/Capabilities/VikunjaServerInfo.swift
public struct VikunjaServerInfo: Sendable {
    public let version: String
    public let caldavEnabled: Bool
    public let totpEnabled: Bool
    public let registrationEnabled: Bool
    // ... remaining flags exposed by /info
}

public protocol CapabilityProvider {
    var serverInfo: VikunjaServerInfo { get async throws }
    func supports(_ feature: VikunjaFeature) -> Bool
}
```

- When connecting to an instance (or logging in), the app hits `/info` once and
  the `CapabilityProvider` caches the result in memory for that session (a
  longer-lived per-account `SessionManager` is still future work — see §5).
- Features query `capabilityProvider.supports(.totp)` to show/hide UI, instead of
  hardcoding version comparisons spread across the codebase.
- For differences in **JSON shape** between old/new backend versions (not just
  feature on/off flags), the buffer is the tolerant DTOs from section 3b: optional
  fields plus defaults, and if needed, a mapper that branches by version
  (`if serverInfo.version < "0.24" { ... }`) — but that logic stays **locked inside
  `VikunjaNetworking`**, never leaking into a Feature.
- If Vikunja ever ships a truly incompatible change (a new API shape, not just new
  fields), the pattern scales by adding a second `Mapper` (`TaskMapperV2`) selected
  at runtime based on `serverInfo.version` — still without touching anything
  outside `VikunjaNetworking`.

---

## 5. Multi-account / multi-instance (Mastodon-app style)

Each user can have 1+ configured instances (their own self-hosted one, a work
instance, the public Vikunja instance, etc). `InstanceAccount` and
`AccountStoreProtocol` live in `VikunjaCore` — not `VikuAuth` as originally
sketched here — because `AccountStoreProtocol` needs to reference
`InstanceAccount` in its signature, and `VikunjaCore` depends on nothing:

```swift
public struct InstanceAccount: Identifiable, Codable {
    public let id: UUID
    public var displayName: String
    public var baseURL: URL
    public var createdAt: Date
    // the token itself does NOT live here — it's in the Keychain, referenced by `id`
}
```

- Only API token auth is modeled for now (`AuthServiceProtocol.loginWithAPIToken`,
  not the password/JWT flow) — no `authMethod` field on `InstanceAccount` until a
  second auth method actually needs one.
- `AccountStoreProtocol` (`VikunjaCore`) is implemented by `KeychainAccountStore`
  in `VikuAuth`: it stores the account list, each account's bearer token
  (keyed by account id, so removing one account never touches another's secret),
  and which account is active — all in the Keychain, never `UserDefaults`. The
  protocol is full CRUD, not just add-on-connect: `fetchAccounts`,
  `activeAccount`, `addAccount(_:token:)` (also makes it active),
  `updateAccount(_:token:)` (metadata in place, optionally rotating the token,
  without changing which account is active), `removeAccount(id:)`,
  `setActiveAccount(id:)`, and `token(forAccountID:)`. `Features/Settings` is
  what actually exercises all of it — list every account, add one, edit one
  (including rotating its token), delete one, and switch which is active; see
  `CLAUDE.md`'s `Features/Settings` entry for the screen-level detail.
- `InstanceClientFactoryProtocol` (`VikunjaCore`, implemented by
  `VikunjaInstanceClientFactory` in `VikunjaNetworking`) builds clients for a
  given instance URL: a `CapabilityProvider` for a URL that doesn't have an
  account yet (so onboarding — and `Settings`' "test connection" — can probe
  `GET /api/v1/info` to confirm an address is a real Vikunja instance before
  the connection is saved), and each repository (`makeTaskRepository`,
  `makeProjectRepository`, `makeLabelRepository`,
  `makeTaskRelationRepository`, `makeTaskCommentRepository`,
  `makeTaskAttachmentRepository`) for an
  already-connected account, taking a `tokenProvider` closure that resolves
  the bearer token per request. This is the seam `AppContainer` wires screen
  dependencies through.
- `InstanceURL.normalize(_:)` (`VikunjaCore`) turns whatever the user typed — a
  bare domain or a full URL, with or without a trailing path — into the
  scheme+host `URL` the networking layer expects as `baseURL`.
- A `SessionManager` that tracks the active account's live `APIClient` +
  `CapabilityProvider` for the rest of the app to use, and OIDC support, are
  still future work. Not needed yet: today every `AppContainer` factory just
  builds a fresh repository per screen call from the account's `baseURL` plus
  a token-provider closure — see §6.

---

## 6. Dependency Injection

No third-party library: a plain `AppContainer` in the `App` target, using
constructor injection. It's the only file in the project that imports both
`Core`'s protocols and `Networking`/`Auth`'s concrete implementations.

```swift
@MainActor
final class AppContainer {
    let accountStore: AccountStoreProtocol          // KeychainAccountStore
    let clientFactory: InstanceClientFactoryProtocol // VikunjaInstanceClientFactory
    let toastCenter = ToastCenter()                  // the app's single toast host
    let hapticCenter = HapticFeedbackCenter()        // the app's single Taptic Engine

    // One factory per screen. Each resolves the account's repositories from the
    // factory (baseURL + a per-request keychain token-provider closure) and
    // passes `toastCenter` wherever a `ToastPresenting` is needed (and
    // `hapticCenter` wherever a ViewModel takes `HapticFeedbackPresenting`).
    func makeTodayViewModel(account: InstanceAccount) -> TodayViewModel { ... }
    func makeProjectsListViewModel(account: InstanceAccount) -> ProjectsListViewModel { ... }
    func makeTaskDetailViewModel(task:project:account:) -> TaskDetailViewModel { ... }
    func makeQuickAddTaskViewModel(account:) -> QuickAddTaskViewModel { ... }
    // account CRUD doesn't take `account:` — it isn't scoped to one instance
    func makeConnectionsListViewModel(onActiveAccountChanged: @escaping () -> Void) -> ConnectionsListViewModel { ... }
    func makeConnectionFormViewModel(mode: ConnectionFormMode, onActiveAccountChanged: @escaping () -> Void) -> ConnectionFormViewModel { ... }
    // ...
}
```

There's no long-lived `SessionManager` yet — a screen's repositories are built
on demand from the active `InstanceAccount`. This keeps zero new external
dependencies, stays testable (tests build view models with fakes conforming to
the same `VikunjaCore` protocols), and reinforces the central idea: anything
"dirty" about networking lives behind a wall of protocols.

---

## 7. Testing

- `VikunjaCore` has no networking → trivial to test in isolation.
- `VikunjaNetworking` is tested with **real JSON fixtures** captured from Vikunja
  instances on different versions (contract tests) — this is what gives an early
  warning if a new server version broke a DTO.
- `VikuNavigation`'s `Router` is tested directly (push/pop/popToRoot against a
  private test route enum), independent of any Feature that uses it.
- `Features/*` test their ViewModels against fake implementations of `Core`'s
  protocols (no need to spin up networking or mock HTTP).
- `VikuUITests` runs local XCUITest smoke coverage through Page Objects. A
  Debug-only `-UITesting` launch builds an isolated `AppContainer` with an
  in-memory account and fake server factory, a temporary SQLite database and
  separate preferences. Features retain the real offline repositories and sync
  pipeline.
- `VikuUITests/RealServer` runs a small end-to-end suite against a disposable
  Vikunja server. Its `-UITestingRealServer` launch swaps only the fake server
  factory for the production `VikunjaInstanceClientFactory`; local data,
  preferences and credentials stay in the same isolated run directory.

### Running real-server UI tests

`scripts/real_server.sh` downloads the macOS Vikunja binary pinned for a
profile in `.github/real-server-profiles.json`, verifies its SHA-256, and
starts it on loopback with a brand-new SQLite database:

| Profile | Vikunja | API the app uses |
|---|---|---|
| `v1` | 2.3.0, the last release before API v2 | v1 fallback |
| `v2` | 2.9.1 | v2 |

```sh
eval "$(scripts/real_server.sh start v2 3456 | sed 's/^/export /')"
TEST_RUNNER_VIKU_REAL_SERVER_URL=$VIKU_REAL_SERVER_URL \
TEST_RUNNER_VIKU_REAL_SERVER_EXPECTS_API_V2=$VIKU_REAL_SERVER_EXPECTS_API_V2 \
xcodebuild test \
  -project Viku.xcodeproj -scheme VikuUITests -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.2' \
  -only-testing:VikuUITests/RealServerConnectionTests \
  -only-testing:VikuUITests/RealServerTaskTests \
  -only-testing:VikuUITests/RealServerOfflineTests \
  -only-testing:VikuUITests/RealServerCapabilityTests \
  -skipMacroValidation CODE_SIGNING_ALLOWED=NO
scripts/real_server.sh stop v2
```

Without `TEST_RUNNER_VIKU_REAL_SERVER_URL` these tests are skipped, so regular
UI test runs need no server. `TEST_RUNNER_VIKU_REAL_SERVER_EXPECTS_API_V2`
tells the capability tests which behavior the profile should produce; it comes
from the manifest, never from comparing version strings in tests. A
provisioning failure (download, checksum or startup) exits the script with
status 2, separate from test failures. Server logs are in
`DerivedData/RealServer/<profile>/server.log`.

The `Real-server UI Tests` GitHub workflow runs the same suite. It is manual
only (`workflow_dispatch`, no schedule or PR trigger); choose `v1`, `v2` or
`all`. Each profile runs as its own job, and the summary reports whether the
server started before reporting test results.

Each test registers its own user with a random password through the API, so
tests stay isolated on the shared server and no secrets live in the repository
or CI. Tests assert on the server's stored state (polled through the API until
the app has synced), not only on the UI, and check that a change was stored
exactly once. Offline tests switch the app's reachability through the same
loopback control channel as fake-server runs while the server stays up, so any
request that reaches the server before reconnecting shows up as a failure.
Conflicts come from editing the task through the API, as another device
would.

The app keeps these test sessions in the run directory's file-backed account
store rather than the Keychain: CI builds unsigned, where Keychain access
groups are unavailable. Keychain storage is covered by `VikuAuth`'s unit tests
and manual device testing instead. Typed passwords can appear in the test
result bundle; they are disposable and the server is deleted after the run.

### Updating visual baselines

Use Xcode 26.2 with the iOS 26.2 iPhone 17 simulator. This command updates
the Task Detail snapshot.

```sh
scripts/update_visual_baselines.sh TaskSnapshotTests/testTaskDetail
```

Pass a suite name to record all of its tests, or omit selectors to regenerate
the entire baseline. The script verifies the published baseline, lists the
changed images, and prepares a SHA-256-named ZIP and a candidate manifest under
`DerivedData/VisualBaselineUpdates/`. Review the recorded PNGs in the candidate
folder, upload the ZIP to the root of the R2 bucket using its generated name,
and run the printed `--activate` command. Activation checks the public download
against the expected hash before updating `.github/visual-baselines.json`. Include
that manifest in the UI change's PR.

For automatic publishing, add `--upload` before the test selectors. Configure
AWS CLI credentials for R2 and set `VIKU_R2_BUCKET` and `VIKU_R2_ENDPOINT` to the
bucket name and its S3 endpoint. The script uploads and activates the candidate
in the same invocation.

---

## 8. Localization (String Catalogs)

- **One `Localizable.xcstrings` per module**, mirroring the package boundaries
  above: `VikunjaCore`, `VikuDesignSystem`, each `Features/<Name>`,
  `VikuWidgetKit`, and the `Viku` app target each own their own catalog. No
  single app-wide strings file, same reasoning as the design tokens and the
  error enum: one owner per concern.
- **Every localized string inside an SPM package target** (`Features/*`,
  `VikuDesignSystem`, `VikuWidgetKit`) **must pass `bundle: .module`
  explicitly**: `Text("key", bundle: .module)`,
  `String(localized: "key", bundle: .module)`. Without it, the call resolves
  against the wrong bundle and silently falls back to showing the raw key
  instead of the translation. Only the `Viku` app target itself omits it,
  since its catalog already lives in the main bundle.
- **Plurals go through the catalog's plural variables** (`%lld task(s)`-style),
  never a hand-rolled `count == 1 ? ... : ...` ternary, since that only covers
  English's two-form rule and breaks for languages with different plural
  rules.
- **A shared component that accepts caller-supplied display text (`FieldLabel`,
  `ProjectField`, `ProjectPickerSheet`'s `title`, `SaveErrorBanner`) must treat
  that text as opaque and display it verbatim (`Text(verbatim:)`, or a plain
  `String` parameter with no catalog lookup), never re-localize it itself.**
  `bundle: .module` inside the component always resolves against *the
  component's own module*, not the caller's, since the bundle is fixed at the
  source location where `Text`/`String(localized:)` is written, not at the
  call site. A component that looked itself up would force every caller's
  string, across every feature that reuses it, into the component's own
  catalog, breaking the "one catalog per module, module owns its own strings"
  rule. Only strings the component itself hardcodes (e.g. `AuthMethodAccordion`'s
  card titles, `PriorityChipRow`'s "Low"/"Medium"/"High"/"Urgent") get resolved
  with `String(localized:bundle: .module)` at their point of definition inside
  that module; everything else is the caller's job, deferred to whichever
  phase migrates that caller's own package (see `docs/LOCALIZATION_PLAN.md`
  Phase 2).
- **`swift build`/`swift test` from the command line do not compile
  `.xcstrings` files.** Only Xcode's own build system runs the "Compile
  String Catalogs" step that turns a `.xcstrings` source file into the
  `.strings`/`.stringsdict` Foundation actually resolves at runtime; the
  SwiftPM CLI just copies the raw `.xcstrings` JSON into the resource bundle
  unprocessed. So `String(localized:)`/`Text(_:bundle:)` silently fall back to
  the source-language string under `swift test`, regardless of whether the
  catalog and translations are correct. Package tests can only assert against
  the catalog's JSON content directly (see
  `VikuDesignSystemTests/LocalizationTests.swift` for the pattern); verifying
  a translation actually renders requires building/running through Xcode
  (device, simulator, or an Xcode-hosted test target), which is also the only
  way to catch the `bundle: .module` mistake above in practice.

See `docs/LOCALIZATION_PLAN.md` for the full rollout plan and phased schedule.

---

## Next steps

The shell is built and wired, and the central slice of Vikunja's model is real
end to end on top of `VikunjaCore`/`VikunjaNetworking`: `Home` (every project's
tasks merged and grouped by due date), `Projects` (list → tree → overview,
plus project creation and task deletion), `Tasks` (a detail screen with
editable title/description/completion/due date/priority/labels/relations plus
a comment thread and file attachments, and a tab-bar quick-add sheet), and
`Settings` (full multi-account management). Task and project
create/update/delete, label CRUD + association, relation add/remove, task
comment fetch/add, and task attachment upload/download/delete all go through
the networking layer.

Open threads:

- **Subtasks** render read-only on the detail screen (a `TaskRelation` is too
  thin to round-trip through an update without an extra fetch per row) — making
  them togglable/creatable like the other relation kinds is unfinished.
- **Comment rich text**: descriptions and comments render through the
  read-only `RichTextView` (including embedded images), but editing a comment
  still sends plain text back, which drops its formatting and images.
- **Description editor**: in `DEBUG` builds, tapping the description opens a
  sheet backed by `VikuRichTextEditor`. TaskDetail shows the saved task
  description, with a separate status and Continue action for any draft.
  Draft revisions carry their edit time and are stored per account and local
  task UUID, so assigning a remote ID leaves the draft attached to its task.
  WebKit sends lightweight edit state immediately and emits a complete HTML
  snapshot after a 250 ms pause or 1 second of continuous editing. Local
  snapshots coalesce while a write is in progress. Save and Close capture the
  latest HTML directly from WebKit and wait for the local draft to persist.
  Closing the sheet offers to keep or discard a draft. Save checks the
  draft revision and the task description in the same
  transaction that updates the cached task, queues its edit and clears the
  draft. A newer local description requires explicit confirmation before
  replacement. Pending Sync retains failed or conflicting server updates.
  The editor uses the same account-scoped loader as TaskDetail for inline
  image previews. The preview stays in the editing view, so an unavailable
  image retains its original attachment reference when saved offline.
  Insert Image uses the native attachment picker and requires a connection
  and a synced task. A confirmed upload adds the file to the task's attachments
  immediately. The editor inserts only the reference into the local draft.
  Discard and undo remove references from the draft; the uploaded file remains
  in Attachments. Retrying an insertion that failed after confirmation reuses
  that attachment. The image goes at the end of the selection and the caret
  lands right after it. A paragraph or cell text splits at that point, while a
  code block stays whole and the image follows the entire block. The editor
  stays paused from the source menu until the picker and upload finish, then
  returns the keyboard and caret if the person was writing. An upload can stop
  until its image reaches the editor. Closing during an upload asks first.
- **`SessionManager`** (a single source of truth for the active account's live
  `APIClient` + `CapabilityProvider`) and **OIDC** are still unbuilt — today
  each `AppContainer` factory builds its own repository per screen from the
  account's `baseURL` + a keychain token-provider closure.
- **Offline / local persistence** remains a later phase — everything is still
  re-fetched from the server.


## Utility sheet appearance

Editing, creation, selection, and consent sheets use native presentation materials
and neutral system surfaces/text, with the selected theme expressed through its
accent. Apply `vikuNativeSheetAppearance()` to the content returned by `.sheet`,
outside the presented view itself. This placement scopes `vikuPalette` for the
sheet root's own environment reads as well as its descendants. Apply it outside
any additional content modifiers, such as a caller-provided `safeAreaInset`.

The design-system modifier injects `VikuPalette.nativeSheet` and sets the accent
tint. The derived palette preserves `brand` and `brandForeground`, uses native
surface/label providers, and uses neutral-surface status and date-highlight
colors. It is idempotent for nested sheets and does not change the inherited
light/dark scheme, the global theme, or sibling views. Project, label, and priority
colors still belong to the content. Custom accent-filled controls must use
`brandForeground` rather than assuming white text.

Keep the native presentation background uncovered: do not add a full-page palette
background, replace `presentationBackground`, or simulate glass with extra effects
in utility sheets. Native `List`/`Form` surfaces and localized field/card fills
remain appropriate. The What's New sheet, including its guide/history pages,
and the description editor are full-screen content views that retain the full
theme palette. The editor uses the palette's page background for its
presentation. System-owned file import and QuickLook presentations retain
system styling.

The utility sheet inventory is: Quick Add; create/edit project; rename filter;
create/edit label; duplicate task; edit comment; due date; reminder; label picker;
project picker (including move, parent, and default project); home selection;
relation kind; relation task; notification consent; and app-icon badge consent.
Reusable sheet views are styled at every presentation boundary, including nested
pickers. Test palette derivation and environment scoping in VikuDesignSystem;
validate materials on device with the keyboard, all detents, and accessibility
appearance settings because package tests do not verify Liquid Glass compositing.

## Project Kanban views

Project and saved-filter screens remember List or a Kanban view ID in on-device
preferences keyed by account and entity. A first visit defaults to List. The
first available board is the fallback for a removed view. A saved filter opened
offline stays in List for that visit and retains its Kanban preference.

Project Kanban keeps a local catalog in server display order, separate from each
board's downloaded columns, assignments, and positions. Opening Kanban refreshes
the catalog and downloads the selected view on demand. A view without a
downloaded snapshot remains selectable offline. Account reload refreshes the
catalog and rebuilds snapshots only for previously downloaded views that still
exist. An authoritative catalog can remove a board snapshot while preserving
queued task intent. Rejected creations can be redirected to a cached manual board.

Kanban refreshes are keyed by project and view within the account worker.
Assignments are per view and completion belongs to the shared task. A drag that
completes a task projects the change onto other cached manual boards where the
task already appears. The sync engine then reads their authoritative placements
after the move is resolved. A move in a different view from a pending creation
keeps its own queue entry and waits for the server task ID.

## Kanban task ordering

Project board downloads carry task positions scoped to the downloaded view in
`KanbanDownload.taskPositions`; canonical tasks do not carry board order. Cached
assignments retain those positions across bucket movements, completion changes,
and generic task acknowledgements. New local tasks receive provisional positions
above the view's existing tasks. After sync, a complete board download adopts
server positions and may visibly reorder those tasks. Existing caches remain
readable with provisional ordering until refresh; missing positions preserve
cached values, with response order as the fallback for previously uncached tasks.
The existing pending-action and atomic-download safeguards still apply.

## Kanban edge ordering commands

`KanbanTaskOrderingProtocol` exposes `reorderTask` with `.top` / `.bottom`, plus
`moveTaskToTop` and `moveTaskToBottom` conveniences. The expected bucket and view
are explicit. Commands never change bucket membership, completion, or task fields.
This contract is separate from `KanbanBoardRepositoryProtocol`; `AppContainer`
injects both protocols for the same concrete repository into `KanbanBoardViewModel`.
Only Kanban menus offer the edge actions, hiding an action when the task is already
at that edge of the complete bucket. Search does not redefine the bucket's edges.
Each menu captures its task, view, and bucket so an intervening movement cannot
redirect a stale action. Concurrent ordering commands are suppressed until local
acceptance or online confirmation; failures retain the visible order and report
through the existing toast presenter. Accepted changes reload the repository
snapshot and animate by task identity unless Reduce Motion is enabled. The native
menu adapter stays unchanged and List menus do not gain ordering actions.

`OfflineKanbanBoardRepository` changes the cached assignment and inserts a
`setTaskPosition` queue row in one transaction. Relative intent is durable; a new
command supersedes older non-in-flight intent for the same task/view at the end of
the FIFO queue, preserving chronology across tasks. Pending orders are reapplied
after downloads change the numeric position scale. Archived, automatic, filtered,
deleted, and foreign-account targets are rejected. Reordering within a full bucket
is allowed because it does not consume capacity. Local task creation drains first
so position requests always use a resolved server identity.

The drain reads the complete current board, computes the bucket's edge, and uses
`PUT /api/v2/tasks/{task}/position` with `project_view_id` and `position`. The
transport disables automatic retries and validates the response's task/view IDs.
Position writes are serialized per view. A successful write is confirmed durably
before downloading the authoritative ordering; download retries never repeat the
write. After an interrupted request, synchronization first reconciles its submitted
position or the already-satisfied edge. An ambiguous competing order or changed
bucket becomes a visible, discardable conflict rather than an automatic overwrite.
A new explicit command can replace a conflict. Conflicts retain known server
placement for discard recovery. Successful acknowledgements adopt the complete
server position scale and reapply newer pending relative intent.

For concurrent remote reorderings within the same bucket, unsubmitted commands
use the freshest server order and apply the user's explicit edge intent. The
server remains responsible for concurrent-write ordering and renormalization;
there is no compare-and-swap API. New tasks arriving remotely after a successful
command can subsequently occupy an edge.

Saved-filter boards implement the same ordering protocol online only. They refresh
before resolving an edge, reject tasks with queued canonical changes, write the
position, and refresh again. Failures retain the last snapshot; offline commands
are not queued. The existing Pending Sync reader presents durable order commands
as task updates, with its existing retry/conflict recovery behavior.

## Kanban card sort

Vikunja views have no sort field; the only server order for cards is the per-view
position. Sorting a board is therefore a local display preference,
`KanbanCardOrder` (`.manual` or `.sorted(TaskSort)`), stored per account and view
by the app's `KanbanCardOrderStore` behind `KanbanCardOrderStoring`. It never
writes positions, so other clients and collaborators keep the board as arranged.
`.manual`, the default, shows the server order. `KanbanBoardViewModel` keeps the
latest snapshot in server order and publishes `buckets` arranged by the active
order, so changing it needs no reload. A sorted board rejects the edge ordering
commands, since the sort would undo them; its menus still list them disabled, with a
`ContextMenuItem` subtitle explaining why. Moving a card to another bucket still
sends only the bucket change. The board shows the active sort as plain text. The project overview's Sort menu edits the
board's order while Kanban is showing and the List's global `TaskSort` otherwise.

## Task actions in List and Kanban

List and Kanban share the project overview's task menu and sheet presentations.
`KanbanBoardView` accepts resolved `ContextMenuItem` values from its host; it does not own a
second set of task-editing repositories. Board write capabilities gate the menu,
and completion uses the board's explicit completion command. Other actions use
the overview's existing protocol-backed repositories and offline queue. Task edits
resolve canonical records even when the board contains a task absent from the
local List query, without inserting it into that list. The label sheet reads live
board labels while local changes are observed. Upload failures and conflicts use
the existing Pending Sync recovery flow.

On iOS, `VikuUI.StableContextMenuCard` owns the painted card's native context-menu
and drag interactions together. Each presentation builds an immutable `UIMenu`
from the latest actions; local observations continue and update the source card
without replacing the visible menu. UIKit manages its lifted preview. A request
for drag items does not start a presentation hold: only `sessionWillBegin` marks
an actual drag as active. Menu dismissal and actual drag completion jointly
release the action snapshot, so dragging out of a menu retains the same task identity.
After lift completes, the controller hides its source card with outer-view alpha,
preserving layout and live content updates until drop or cancellation animations
finish. Accepted drops also retain that hold through item-provider decoding and
the destination's awaited move and snapshot reload. `CardDragPresentation` shares
this presentation-only handoff. Invalid payloads, failed writes and drops into
the source column restore the source. A snapshot that removes the source retires
that controller's painted content permanently, so a late native drag-end callback
cannot reveal it during SwiftUI's outgoing removal transition. A new controller
for the same task starts visible. Source identity
includes its column, so the destination card is visible immediately. Menu dismissal
cannot reveal the source during an active drag.
The next presentation uses the newest values. Completion menu commands carry an
explicit target state to avoid reversing a change already applied by sync. List
uses the SwiftUI renderer for the same action descriptions. No storage or sync
work is paused for a menu.

## Online saved-filter Kanban

Project boards use `OfflineKanbanBoardRepository`. Saved-filter boards use
`OnlineSavedFilterKanbanRepository`, selected only by `AppContainer`; both implement
`KanbanBoardRepositoryProtocol`. Feature views consume board capabilities for
writes, creation, and connection requirements instead of choosing a transport.
Snapshot queries do not perform networking. The online adapter implements
`SyncTriggering` for explicit downloads and awaits the server for movements.

The saved-filter catalog and selected board's bucket membership are kept in
memory. Task fields are merged into the same account-scoped canonical records
used by List and detail. Pending local changes and deletions remain protected.
Creation from a filter column is disabled because it requires selecting a real
owning project. Automatic bucket rules remain read-only. Saved filters hide the
switcher and show List while offline.
A failed online refresh retains the last visible snapshot;
reopening the app requires downloading the board again.

Future offline support should replace this adapter at composition with durable
cross-project board storage and queued commands. It must separate the owner of
the board from each task's owning project, preserve per-view assignments, and
reconcile server filter membership without duplicating canonical task records.

## Discarding unsynced changes

Settings' Pending Sync screen offers account recovery when the queue contains
failures or conflicts. `AccountReloading`, implemented by `AccountSync`, asks the
coordinator to cancel and await that account's worker, then download into a
private temporary `LocalStore`. This path only pulls: it never drains the queue.
It reloads projects, filter queries, labels, tasks, previously cached boards and
comment threads affected by cached comments or queued comment changes.

The live account remains readable while its writes are rejected at the store's
transaction boundary. Other accounts can keep syncing and editing. Only a
complete download replaces the account's cache and clears all its queued changes
in one transaction. Download failure, cancellation before commit, or a failed
replacement preserves the live cache and queue. Online-only resources remain
on demand. This recovery does not issue any server mutations.

## Label picker identity

Label pickers read `LabelCatalog` through `LabelRepositoryProtocol`. The local
adapter returns labels and their local-to-current ID aliases from one database
snapshot. Features retain that catalog alongside live task selection, and the
shared picker uses its aliases for deduplication, selection, ordering, and stable
row identity when sync assigns a server ID. Server-only repositories use the
default catalog implementation without aliases. A label's title is never its identity.
The picker fixes section membership at opening; live selection only changes the
checkbox. Successful creation inserts the new label into the first section.
Search filters those fixed sections without reassigning membership. Creation
keeps its search draft visible while pending, then dismisses search and inserts
the new row into the first section without animation on success; failure preserves the draft.

## Pending sync diagnostics

Queue recovery eligibility is explicit (`canDiscardConflict` and
`canRecoverKanbanCreation`) and never inferred from the presence of a display
message. The store enforces the same conflict cleanup rule as Settings.

`mutationQueueItem.failureDetails` stores the last failure as structured JSON:
error kind, original detail, HTTP status when carried by the error, and failure
time. `lastError` retains existing diagnostic text and Kanban recovery codes.
The reader resolves localized explanations and preserves legacy errors when no
structured detail is available. Kanban explanations retain their recovery copy
and the underlying error remains stored locally. An edit that
resets a mutation to pending, or explicit recovery, clears both representations.
Standard queue retries preserve an earlier failure when connectivity is lost,
without counting another failed attempt. Kanban submissions retain their
uncertainty-specific handling.

Settings displays the failure reason directly in the operation row. Structured
diagnostics stay local and disappear with the queued operation, rather than
forming a sync history. The original server response can contain submitted
content.

## Replayed writes that already hold

A queued write can reach a server that already has its outcome: another device
made the same change, or an earlier attempt landed but its response was lost.
`VikunjaNetworking` reports those as success, so the queue finishes them like
any other push. Each endpoint names the one Vikunja error code that means its
outcome holds (`Endpoint.succeeding(on:)`): the label is already on the task,
the relation already exists, or the relation, comment, label or saved filter to
delete is already gone. The HTTP status alone never counts, since a 404 can also
mean the task is gone or a proxy answered.

Removing a label from a task has no code of its own. The server answers 403 both
when the label is already off the task and when the person can't edit it, so the
label repository reads the task back and keeps the error only if the label is
still there. Every other rejection stays visible in Pending Sync.

## Task edit conflicts

A queued task edit carries `baseFields`, the server's editable fields when the
edit started. Before pushing, the drain fetches the server task and
`TaskEditMerge` compares base, local and server per field (title, description,
completion, due date, priority, project, reminders). A field changed on one side
takes that side's value, so the push carries the merged task and never
overwrites an unrelated server edit. Only a field both sides changed to
different values is a conflict, and the merge reports which fields. A server
task whose project is not cached cannot be compared and counts as a project
conflict. Legacy queue rows without `baseFields` keep the timestamp check.
Bulk intents use the same merge for their single field.

The server is the source of truth. When a conflict is flagged, the drain writes
the server task it compared against to the cached row in the same transaction,
so the row never depends on the follow-up pull. The person's unresolved values
stay only in the conflicted queue row, which no longer protects the row from
pulls. A newer edit of that task is made against the server version and queues
as a separate row, so it never overwrites the conflict. No snapshot column is
needed: `TaskConflictResolving.conflict(operationID:)` rebuilds a `TaskConflict` on demand from the queue row (base and local) and the
server version (the base of a newer queued edit, otherwise the cached row). It
carries typed values only; features build the wording.

A conflict holds back only the fields that collide. When it is detected, the
drain pushes the fields only the edit changed, keeping the server's value for
every other field, and then flags the conflict. A newer local edit or bulk
change is the person's latest choice for each field it sets, so it replaces
that field's unresolved value in the conflicted edit. Before and after each task
drain, `TaskConflictLifecycle.reevaluate` merges every conflicted edit again
against the latest known server version and clears the flag of those that no
longer conflict; they then drain normally. An unresolved task edit never blocks
bulk intents for its task. Kanban conflicts still do, because they keep owning
the task's placement.

A person settles the remaining fields in the resolution sheet. Pending Sync
pushes `AppRoute.taskConflict(operationID:)`, and the tab shell intercepts it
and presents the Tasks feature's `TaskConflictResolutionView` as a sheet, so
Settings never depends on Tasks. The sheet shows the cached conflict at once,
then syncs the account to compare against the server's latest version; offline,
it says it shows the last known version. `OfflineTaskConflictResolver` applies
one choice per conflicting field by rewriting the queued edit so the normal
merge agrees with it: keeping the server value sets the local value to it, and
keeping the local value rebases that field's base onto the server value, which
leaves a local-only change. The cached row shows each kept local value until
the push lands. Then `reevaluate` clears the flag and the regular drain sends
or drops the edit. A conflict that changed since the person read it is not
touched; the sheet shows the new version and asks again for the changed fields.

When a project list omits a task with queued work, the sync engine checks the
task by its server ID before treating it as unavailable. An inaccessible or
deleted task with confirmed absence leaves the active cache. A queued delete
completes, while edits and comment payloads are grouped in a single durable
recovery entry. The recovery entry is excluded from upload and field-conflict
resolution. Pending Sync can show and copy the saved text or discard that entry.
This flow works with servers that do not have a task trash.

## Project edit merging

A queued project edit carries `baseFields`, the project's fields when the edit
started. Later local edits and pulls keep that base. Before pushing, the drain
fetches the server project and `ProjectEditableFields.applyingChanges` applies
only the fields the person changed on top of it, so renaming a project never
reverts a color changed elsewhere. If the server already holds the result,
nothing is uploaded. The merged fields are written to the cached row, except
those edited again while the request was in flight.

Projects never raise a conflict for a person to resolve. When both sides change
the same field, the queued local value wins: these fields are visible and quick
to correct. `updated` is not used to detect project edits because the server
also bumps it when one of the project's tasks changes. Only payloads queued
before `baseFields` existed keep the timestamp check.

The edit form follows the same rule: a field left untouched is saved with its
current cached value, not the one shown when the form opened.

## Label edit merging

Label edits follow the project rules, with title and color as the only fields:
the queued edit keeps `baseFields`, only what the person changed is applied on
top of the server's label, the local value wins when both sides changed the same
field, and nothing is uploaded when the server already holds the result. The
drain reads the server's labels once from the label list, and only when an
update is queued. Payloads queued before `baseFields` existed push both fields.

The app doesn't show or cache a label's description, but the update endpoint
clears it when it's missing. The drain edits the label it just read, so the
description goes back unchanged.

## Comment edit conflicts

A comment has a single editable field, so two different edits can't be merged.
The queued edit keeps `baseText`, the server text the person was editing, and
the drain reads the task's thread before sending it. The edit is sent when the
server still holds that text and acknowledged without a request when the server
already holds the new one. Otherwise it waits for a decision. Edits queued before
`baseText` existed are sent as before, unless the comment is gone.

`TaskCommentConflictStore` owns that comparison, for the drain and for thread
downloads. While a conflict is open the cached row shows and follows the server's
text, and the queue item holds the person's. When the server deleted the comment,
the row stays with the person's text, marked by `isDeletedOnServer`, until they
discard it.

`TaskCommentConflictResolving` settles a conflict from Pending Sync or from the
comment itself (`AppRoute.commentConflict`): keep the local text, which is queued
again on top of the server text the person compared it with, or keep the
server's. A deleted comment only offers copying or discarding the text. If the
task is gone too, the edit moves to the unavailable-task recovery.

The server has no conditional comment update, so a change that lands between the
check and the write is still overwritten.

## Bulk task updates

`TaskBulkUpdateRepositoryProtocol` is separate from full task replacement. Its
`apply(_:toTaskIDs:)` operation applies one explicit `TaskBulkChange` to every
selected task and returns the server's updated tasks for reconciliation by ID.
There are exactly two changes: `.completion(isDone:)` and `.dueDate(_:)`, with
`setCompletion` and `setDueDate` conveniences. This is a closed set, not a
generic field-update mechanism. Empty inputs are no-ops and duplicate IDs
represent one task. The transport rejects unsynced IDs before sending the batch
and rejects incomplete or mismatched response task IDs.

`VikunjaTaskBulkUpdateRepository` selects `POST /api/v1/tasks/bulk` or
`PUT /api/v2/tasks/bulk` through `CapabilityProvider.supports(.apiV2)`. Both use
`task_ids`, a one-entry `fields` list, and a `values` object carrying only that
field: `done` for completion, `due_date` for due dates. Response decoding uses
the actual BulkTask object's `tasks` array; v1's Swagger annotation instead
claims a bare array. The implementation follows the server handlers, not that
annotation. Server errors propagate without legacy payload or per-task fallbacks.
The server recomputes relative reminders when the due date changes.

`OfflineTaskRepository` also implements this contract. It changes only the named
field (plus cached board placement for completion), then writes one queue row per
task in one transaction: `setCompletion` with `TaskCompletionPayload`, or
`setDueDate` with `TaskDueDatePayload`. `TaskBulkIntent` decodes either row into
one shape for the drain, and each kind keeps its own payload so existing queues
stay readable. A shared batch ID defines a single atomic bulk request; duplicate
local/remote aliases select one task. A later intent of the same kind replaces a
pending one for that task, while in-flight intent remains until acknowledged.
Completion and due-date intents never replace each other. A full task edit that
changes completion or the due date drops the pending intent of that kind, since
the edit carries the newer value. Cached relative reminders keep their previous
time until the server's response replaces them.

`SyncCoordinator` obtains the bulk transport through `InstanceClientFactoryProtocol`.
The task drain resolves offline creations first, preserves ordering with earlier
edits and earlier bulk intents of either kind, and claims each batch before
sending it. All response tasks and queue acknowledgements commit in one
transaction. New edits and deletions arriving during the request remain
protected; known successful writes rebase subsequent local intent, and an
acknowledged full edit supersedes older bulk intents for that task. The baseline
in each bulk payload stays frozen across pulls so a server change to the same
field still blocks that task and uses the existing recovery flow. Completion
cannot conflict, since both sides changing a boolean agree.

Failures remain visible per task in Pending Sync as updates. Rejections retain the
batch for retry. Offline/cancelled requests release claims without counting a
failed attempt, and a new engine recovers durable claims left by a stopped process.
The Overdue sections of Today (digest and pinned project or filter) and the
project overview show a "Reschedule" menu in their header. It moves every overdue
task the section currently shows to the end of today or tomorrow
(`DueDateShortcut`, 11:59:59 PM) in one `setDueDate` write. `OverdueRescheduler`
in `VikuUI` owns its busy state and feedback, like `TaskBulkSelection`. The menu
is hidden while selecting tasks and disabled while a reschedule or an individual
completion write is pending. Local acceptance is immediate, so there is no
spinner; the moved rows animate out of Overdue unless Reduce Motion is on.
Home and project lists inject the local bulk-completion protocol separately from
full task editing. Their shared selection bar offers Complete or Reopen for a
uniform selection and an explicit choice for mixed selections. One target state
is submitted for every selected task currently shown by the list; hidden tasks
are excluded. The existing confirmation remains exclusive to deletion.

Kanban cards submit explicit completion intent through their board source. Durable
boards use `OfflineTaskRepository`, sharing the same transaction and capacity checks
as task detail and bulk completion. `KanbanCompletion` resolves placement: completing
uses the configured done bucket; reopening moves from Done to the configured default
(or leftmost fallback), and otherwise preserves the current bucket. Cached manual
views are checked together, including local-only tasks and excluding pending deletions.
A full destination rejects the entire local write or batch without changing tasks,
placements, or existing queue entries. Selection remains available with one error toast.
Local capacity errors include the column and project names. Completion feedback
identifies the rejected action and destination, including outside Kanban. Bulk
feedback states that no tasks changed. Server errors without destination metadata
use a Kanban-specific fallback; stored failures retain optional destination context
and remain compatible with existing queue diagnostics.
List checkboxes and context-menu completion actions share `TaskListMutator`, which
restores the original task and shows the capacity error once when local acceptance
fails. Success haptics follow acceptance. Calendar uses the same injected toast
presenter as the other lists.
Accepted server responses reconcile placement without repeating local capacity checks.
Saved-filter boards retain their online-only commands and pending-intent safeguards.

Completion actions stay disabled during local acceptance, without blocking the
main thread or showing a spinner. Accepted writes clear selection; local failures
retain it for retry, while later upload failures use Pending Sync. Observation can
refresh unrelated fields or remove rows during acceptance; completion responses
update only the state of identities still present in the view model.

## Comment download coverage

Cached comment ordering compares creation times at whole-second precision:
Vikunja can return fractional seconds on creation and whole seconds on subsequent
reads. Synced comments within the same second use ascending server IDs, rather
than random local UUIDs, as their deterministic tie-break. Pending local comments
follow synced comments within that second and retain local creation-time order,
with UUIDs resolving exact local ties. The original timestamps remain stored;
edits and pulls can change their precision without changing this ordering rule.

Comments remain demand-loaded when opening task details. `TaskCommentSnapshot`
returns cached comments and the last successful complete download date in one
local read. `taskCommentSync` stores that coverage per account and task, including
empty conversations. Both API adapters read every comment page before returning;
a later-page failure leaves the previous cache and coverage untouched. Unsynced local tasks explicitly report that they have no
remote conversation yet, so their details never ask to download one. Pull reconciliation and coverage commit atomically; failed
or cancelled pulls and local writes never establish coverage. Existing caches
start with unknown coverage until the next successful download.

Task details distinguish unknown coverage, confirmed empty conversations, loading,
and failed refreshes. Offline reads preserve local comments and explain whether
the conversation has been downloaded. Retry uses the existing scoped refresh;
there is no automatic comment prefetch. Account recovery downloads previously
covered conversations, including empty ones, and replaces their metadata with the
rest of the account snapshot. Deleting a task cascades its coverage record.

## Database execution and app suspension

The app's `AppExecutionController` owns UIKit background assertions and scheduled
background-sync callbacks. `DatabaseExecutionLifecycle` tracks foreground access
and independent background execution windows for the process. On the normal
background transition, the app closes admission to database writes and cancels
sync workers unless an independently authorized background operation is still
running. The transition assertion gives admitted writes time to commit or roll
back and lets the badge and widget refresh read the committed cache. Scheduled
sync, notification actions, and App Intents have their own execution windows.
Closing the final window suspends managed databases synchronously. Normal
completion waits asynchronously until admitted writes release the writer.
If iOS expires the assertion, the handler interrupts the writer and returns
execution immediately, so the normal transition starts draining before expiry.

`LocalStore` opts into GRDB 7.11.1's suspension notifications when constructed with
the shared lifecycle. Suspension interrupts SQLite work and prevents new writer
locks; resumed execution permits database access again. Each write also checks
its execution generation before commit, so a fast suspend/resume cannot commit
an interrupted transaction. WAL reads remain available. Staging stores used by
account reload share the lifecycle, while the reload's authorized atomic
replacement retains its exception to the account-reload write guard.

The lifecycle cancels the coordinator's actual account and reload workers, not
just callers awaiting them. New sync triggers are suppressed while suspended,
and cancelled workers settle before replacement. A disappearing screen still
does not cancel shared work. Suspension-related database interruptions and request
cancellation propagate as cancellation rather than persisted server failures.
Bulk claims that cannot be released while suspended are recovered by the existing
replay recovery on the next pass. Kanban's existing safeguards for unconfirmed
non-idempotent requests remain in force; cancellation does not authorize blindly
repeating them.

Screen-bound local reads treat cancellation separately from operational errors.
They preserve loaded content, reset interrupted initial loads to idle for retry,
and check cancellation and load identity before publishing snapshots. A cancelled
older load cannot reset a newer load's state. Account task reads and project
summary groups propagate cancellation instead of interpreting it as an empty
result; unrelated per-project failures remain best effort. `LocalScreenSync`
stops before starting server work if its initial local reload was cancelled.

Local-store observation streams recreate their GRDB iterators after a suspension
interruption and await resumed execution without polling. Cancellation of the
consumer still ends observation. No feature imports GRDB or handles UIKit
execution windows. GRDB documents this suspension API as experimental; tests cover
transaction rollback, queued-intent preservation, overlapping execution windows,
worker cancellation and observation continuity. Physical-device validation
without a debugger remains necessary for the iOS suspension boundary. Transaction
performance investigation is separate (VIKU-193).

## Structured task search

Search uses `TaskSearchRepositoryProtocol` with `TaskSearchQuery`, separately from
`TaskRepositoryProtocol.searchTasks(query:)`, whose literal semantics remain for
relation pickers. `QuickAddParser.searchQuery` shares the creation tokenizer and
escape handling, but never interprets dates or creates labels. Search reads the
existing Quick Add syntax preference; off means literal title search.

`OfflineTaskRepository` resolves names and reads effective task state in one
account-scoped database snapshot. Known labels combine with OR, while title,
project and priority combine with AND. Duplicate names include all matching IDs,
including local identities. Unknown names are stripped and ignored; no resolved
filters and no remaining text matches all visible local tasks. Only the first
project and priority token applies. Label matching includes queued additions and
removals after failures/conflicts and through local-to-remote identity changes.
Queries do not trigger sync, and results do not observe ongoing local changes.
There is no new remote-search capability or database migration. Search's row
project lookup uses EntityID so offline-created projects can render.

## Relations when deleting tasks

`OfflineTaskRepository` hides relations to either identity of a task with a queued
local deletion, including failed or in-flight deletions. Confirmed relation rows
and incoming queued relation commands remain available until deletion is confirmed,
so recovery can restore them. New relation commands reject either endpoint while
it is pending deletion, and the drain defers existing commands involving it.

Once a local deletion succeeds (including an already-absent server task),
`TaskRelationDeletion` removes incoming cached references and queued relation
commands involving either endpoint in the same transaction as the task removal.
Never-synced task deletion performs the same queue cleanup immediately. Late
relation responses cannot rebuild references after a task or command is removed.
The incoming-reference lookup uses an account/remote-target composite index.

Remote downloads continue to replace each fetched task's complete relation set.
A missing local target alone is not proof of deletion: a partial download can
omit an uncached task or a task moved to an unavailable project. Such relations
retain their server-provided summary until an authoritative refresh replaces them.

## Attachment metadata cache

`CachedTaskAttachmentRepository`, composed by `AppContainer`, wraps the existing
API adapter and persists metadata in `VikunjaPersistence`. Features access it
through `TaskAttachmentRepositoryProtocol`: `cachedAttachmentSnapshot` is a local
read, while `fetchAttachments` explicitly downloads the complete remote catalog.
File bytes are never stored in this cache; opening, uploading and deleting files
continue to require the server. Existing temporary QuickLook files are unchanged.

`taskAttachment` preserves the server's ordering and the displayed file metadata.
`taskAttachmentCatalog` tracks complete-download coverage, including confirmed
empty lists. Upload responses can establish individual entries without claiming
complete coverage. Tables are scoped to account and canonical task identity and
cascade when tasks/projects are removed. Account snapshots include these records
for reload guards and replacement; account recovery clears this cache, and the
replacement download's task pull fills it again.

Task listings (`/projects/{id}/tasks`, v1 and v2) report each task's attachment
metadata, with `null` for a task without attachments. `TaskDTO.attachments` maps
to `VikunjaTask.attachments`, which is `nil` when a source did not report the list,
and is never sent back in create or update bodies. `pullTasks()` stores each
listed task's catalog with full coverage, so a task opened offline after a sync
shows its attachments without extra requests. The pull reads every catalog
revision before sending its requests and skips a catalog whose revision changed
meanwhile: a detail refresh, upload or deletion started later holds newer data.
Kanban and single-task responses do not change the cache.

Task details display saved rows or a confirmed empty list before requesting the
server, without showing a refresh spinner or clearing the section. Failed updates
retain the saved information and offer an inline notice and retry; cancellation
does not show an error. Without cached metadata, the initial request uses the
half-second spinner delay and minimum one-second visibility. Downloads finishing
before that delay never show a spinner. Presentation respects Reduce Motion and
does not delay networking or persistence. Reopening details, explicit retry and
refresh request a fresh catalog; there is no per-task attachment prefetch or
attachment mutation queue.

A full catalog and its coverage commit in one transaction only after every API
page succeeds. Persisted request revisions prevent late reads, including reads
from another repository instance, from overwriting a newer request or a successful
upload/deletion. Writes invalidate reads at their start and again when confirmed.
A removed task or replaced account cache cannot be recreated by a late response.

After server confirmation, metadata reconciliation is awaited independently of
caller cancellation and still respects database suspension/reload guards. A local
cache rejection cannot turn a confirmed remote mutation into a reported failure;
the next complete refresh repairs any stale metadata.

Cached attachment content uses an identity transition and bypasses the initial
presentation wait unless a spinner was actually shown. Only subsequent catalog
changes animate. Attachment notices use the catalog request's own outcome, never
the historical offline state of comment synchronization. Unknown catalogs render
one failure message; saved catalogs render one secondary note. Connection notes
in both attachment and comment sections use caption typography. Explicit retry
shows immediate text feedback and clears its own stale error on success.

The attachment adapter consults the injected reachability monitor before remote
operations and rejects a confirmed disconnected path immediately. Startup unknown
status does not reject an explicit request, and every retry reads the current
path again. A reachable path does not guarantee that the server responds; opening
a file immediately marks its row as opening, prevents duplicate taps and clears
that feedback on success, error or cancellation. File failures use action-specific
feedback rather than the generic automatic-sync promise.

Task details check the same connection before opening the attachment source picker.
Files, Photos, and Camera feed the existing single-file upload. Photos requests
the selected image's current representation, and the native camera capture is
encoded as full-resolution JPEG. A rejected upload creates no queued write.
The networking adapters map Vikunja's per-file size error and HTTP 413 to the
same localized error, and only a confirmed attachment is shown as uploaded.

## Session recovery synchronization

Saving credentials for an existing connection registers a fresh account pass
with `SyncCoordinator` before Settings reports the account change. Recovery is
scheduled without awaiting networking. While it is pending, `prepare()` must
synchronize even if project/task download markers already exist. The last local
snapshot and pending writes remain available; failure leaves recovery pending
for explicit retry, connectivity restoration, or the next foreground sync.

Recovery shares the normal worker and does not cancel submitted mutations.
Each pass resolves the current account again. An authentication revision can only
be acknowledged by a successful pass started with that revision, so an older
pass cannot suppress the new login's refresh. No recovery path clears the queue
or bypasses conflict handling. The app tracks a session-only credential revision
per connection to rebuild the active tab shell even when account metadata is
unchanged; editing an inactive account does not reset the active shell.

`AccountStoreProtocol.updateSession` compares the expected account and credential
before committing automatic renewal or an expired-session flag. The Keychain
store serializes that comparison and write with other operations on its actor.
Late renewal responses cannot overwrite a login already saved through that store;
token resolution re-reads account state and retries a superseded renewal against
the new credential. This is not a cross-process Keychain transaction: app/widget
renewal coordination across separate processes remains outside this guarantee.

Today keeps cached content during recovery and displays an actionable failure
when the empty cache cannot be refreshed. Its spinner presentation waits one
second, then remains visible for at least one second without delaying the sync.
New connections and onboarding keep their initial-download lifecycle. Changing
server/user identity remains separate work (VIKU-234).

## OAuth sign-in

Vikunja 2.3.0 and later can act as an OAuth 2.0 authorization server for
native apps (authorization code + PKCE). `VikunjaFeature.oauthServer` reports
it from the server version. `OAuthLoginCoordinator` (`VikunjaCore`) runs the
flow: `AuthServiceProtocol.makeOAuthAuthorizationRequest` builds the
authorization page URL under the instance's `frontend_url` (falling back to
the account base URL), `OAuthAuthorizing` (`OAuthWebAuthenticator` in
`VikuAuth`, an `ASWebAuthenticationSession`) opens it, and
`AuthServiceProtocol.loginWithOAuth` redeems the code at `/oauth/token`.

The person signs in on the instance's own page with whatever it offers
(password, LDAP, an OpenID Connect provider, two-factor), so the app needs no
per-provider setup and admins register no redirect URI. Vikunja has no client
registration: the client ID is a fixed `viku-ios`, and the redirect URI must
use a `vikunja-` prefixed scheme (`vikunja-viku://oauth-callback`).

The server backs an OAuth sign-in with an ordinary session, and its refresh
token is accepted by `/user/token/refresh`. The result is therefore stored as
the same `PasswordSessionCredential` and renewed by `PasswordSessionRefresher`
unchanged, under its own `InstanceAccount.AuthMethod.oauth`; existing
password and OIDC sessions keep working as they are and move to `.oauth` the
next time they sign in again through the instance. Sign-in needs a
connection; older servers keep the password, OIDC and API token options.

Which options a connection form offers is decided by `ConnectionEditorCore`,
not by the views: when the instance has its own sign-in page (`offersOAuth`),
it replaces username & password and OIDC (`offersPassword`,
`offeredOIDCProviders`), since that page already offers them, and an API token
stays available. `AppContainer` hands both forms an `OAuthClientConfiguration`
(authorizer, client ID, redirect URI), from which the core builds the
coordinator for whichever address is typed. A form redesign only renders those
properties and calls `signInWithOAuth()`.

`ConnectionEditorCore.returnedFromOAuth` marks the point where the person is
back from the instance's page with a valid code. Connection forms use the shared
`ConnectionErrorMessage` to explain failures based on their typed cause and
whether the browser returned a code. HTTP failures can show their status without
displaying response bodies. A dismissed browser returns the form to idle.
Credential replacement and sync recovery begin only after successful
authentication and identity verification.

## Fixed connection identity

An existing connection keeps its normalized base URL and server-local user ID.
Using another server/user requires explicitly adding another connection. New
password, OIDC and API-token authentication resolves the actual current user
before persisting credentials; `AuthSession.user` is no longer a placeholder.
The candidate bearer is used only for that validation request and is never
installed in the shared account token provider before acceptance.

`InstanceAccount.userID` and `username` are optional for compatibility with older
beta accounts. The first successful user lookup (or successful reauthentication
when the old session is unusable) establishes a legacy binding once. Account user resolution completes any automatic renewal before capturing the
credential snapshot, pins the user request to that bearer, and conditionally
binds against that same stored session. A different explicit login invalidates
the response; normal token rotation must not prevent the first binding. This is an
explicit beta trust-on-first-success policy, not reconstruction of historical
cache ownership. A changed server behind the same URL and repair of previously
mixed/stranded data remain outside this guarantee. The server-local ID, not a
mutable username or email, identifies the user.

`KeychainAccountStore` restricts ordinary metadata updates to the connection
name. Verified explicit logins use `replaceSession`, comparing the expected
account and credential on its actor before committing. The same path establishes
legacy identity from credential-matched user reads. Established identities cannot
change or be cleared, and adding an existing account ID cannot bypass the guard.
Automatic refresh retains `updateSession`'s conditional replacement. Session writes
restore the previous secret if writing the account index fails. These are
serialized in-process operations, not a cross-process Keychain transaction.

Settings separates local name changes from reauthentication. Name-only saves
preserve credentials and pending work and do not schedule recovery. Reauthentication
registers shared recovery before publishing completion. The view delays only its
navigation/account-change notification until spinner presentation has completed;
networking and persistence are never held for that presentation wait.
`RootView` keys the tab shell by account ID and credential revision. Renames keep
navigation intact and do not refresh remote account settings; account switches
and accepted credential revisions rebuild the shell as before.

Package regressions cover rejected identity changes, unchanged remote
destinations and preserved intent that can subsequently drain on the source.

## Widgets and shared synchronization

Today, Calendar, and Project timelines render `LocalTaskSnapshotReader`'s shared database
state, including pending completion changes, rather than rendering independent
API responses. Gallery snapshots only read locally. Recent downloaded snapshots
repaint immediately from the database, without starting another network pass for
every interaction reload. Stale timeline refreshes may run the existing account
sync engine first, with an eight-second cancellation budget;
cancellation reaches the actual coordinator worker and the extension's shared
credential renewal. Confirmed credential rotations are still persisted. Interactive completion saves
an explicit target through `OfflineTaskRepository`'s field-specific completion
queue and updates the badge after local acceptance. An upload-only scope sends
that task's changes without downloading the account or comments. AppIntent-backed
checkbox Toggles draw from the toggle configuration's optimistic state, so the
checkbox responds while the intent is still uploading. Upload failure preserves local acceptance. The pending
indicator remains until queued work is resolved; failure/conflict recovery stays
in the app's Pending Sync screen. Existing widget task identities remain remote
IDs, so never-synced tasks remain excluded. Each action carries its connection ID
from the timeline to prevent account switches from redirecting it.

Each Project widget instance stores its selection with WidgetKit as a connection
UUID and a positive remote project ID. The configuration picker reads the
offline project repository for each saved account, which also hides projects
with pending deletions. The widget displays pending items assigned directly to
the selected project, by due date first and then by task ID, with undated items
last. Removed connections and unavailable projects have their own widget states.

Today and Calendar store an optional connection UUID per instance. Their shared
connection picker reads saved accounts from the Keychain. New and upgraded
instances follow the active connection until a connection is chosen in Edit Widget.
Pinned timelines, completion, widget links, and Quick Add use the UUID
from that instance. The app icon badge still follows the active connection.

Widget reloads are requests, not a guarantee that every configured widget will
redraw immediately. WidgetKit guarantees a timeline reload for the widget that
performs an interaction; other configured widgets may be scheduled under their
own refresh budgets. Opening the containing app changes the scheduling context.
See [Keeping a widget up to date](https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date).
An interaction batches local acceptance and sync callbacks until its bounded work
finishes. When data changed, it requests reloads for all task-widget kinds,
including the originating kind because another configured instance can show the
same task. These requests skip Quick Add widgets and Control Center controls.
Overlapping interactions flush together, and cancellation flushes accepted
changes without leaving batching active. This reduces redundant requests; it does
not bypass WidgetKit's scheduling or prove that an observed delay is budget-related.

All production queue drains and account replacements go through `SyncCoordinator`.
A `syncOwnership` row serializes each account across app and extension processes.
Acquisition and release use short SQLite transactions; there is no file lock or
SQLite transaction held during network awaits. Ownership does not expire while
its process is alive, so a slow or suspended worker cannot be displaced while its
request might still be executing. A process-local registry distinguishes completed
workers from active workers in the same process. Confirmed process death permits
recovery; a process start timestamp distinguishes PID reuse when available.
Process-status access failures are treated as busy, never as permission to send
concurrently. Every new synchronization entry point must honor this ownership.

Ownership cleanup is attempted from an uncancelled task, but still obeys
`DatabaseExecutionLifecycle`. If execution has already expired, cleanup does not
reopen the suspended database: the owning process reclaims its completed worker's
record on its next execution. Another process conservatively defers until that
happens or it can establish the owner's death. This favors preventing duplicate
submissions over immediate availability. Ownership does not provide server-side
exactly-once delivery after a lost response; existing mutation-specific replay
and conflict safeguards still apply.

Darwin notifications invalidate GRDB observations after committed local writes,
without carrying account data or making the receiver synchronize recursively.
Foreground activation explicitly invalidates again to cover notifications missed
while suspended. A replacement snapshot checks its original account snapshot in
the replacement transaction, rejecting edits committed by the other process during
its download. Sync requests widget reloads only when visible local tasks, projects
or pending-work presence changed. App badge reads also use local data. The small
Today summary and badge count unfinished overdue and due-today tasks, before
capping widget rows; completed tasks remain in today's list for reopening.
Upcoming summary counts also exclude completed tasks. The app mirrors its badge
preference into the App Group on launch and setting changes; widget local
acceptance and sync changes update the badge directly, including offline
acceptance. Disabled badges are cleared, unavailable snapshots preserve the last
count, and late reads cannot overwrite newer refresh requests. UI testing uses
an isolated preference suite.

Package tests cover independent database connections, competing coordinators,
owner process termination, worker cancellation, expired execution cleanup,
external-change observation, pending completion reads, replacement races and
widget deadlines. Before release, validate on a physical device without a debugger:
app/extension process-status permissions and death recovery; expiration during
networking; fast background/foreground transitions; offline taps and reconnection;
and multiple visible widgets. Simulator builds and host package tests do not
establish those iOS lifecycle and sandbox guarantees.
