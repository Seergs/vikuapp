# Agent guidance

Shared instructions for coding agents working in this repository.

## Product philosophy

Viku should help people get tasks out of their heads, see what needs their
attention, and get on with their day. Judge every user-facing change by how
easily someone can reach their goal and how confidently they can use the app.

- **Start with what the person came to do.** Before changing a flow, identify
  the goal, the context in which someone will use it, and what success looks like
  on screen. Let those answers guide what to build and what belongs in the UI.
  An available server capability is a reason to explore a feature. A clear
  benefit in everyday use is the reason to surface it.
- **Make common actions easy to find and quick to finish.** Give the next likely
  action a clear place, use sensible defaults, and group advanced controls where
  people can find them when needed. Prefer familiar iOS patterns so navigation,
  gestures, and controls behave as people expect.
- **Speak in terms of tasks, projects, and outcomes.** Use everyday language
  and keep server and sync details in context. When a change is waiting to sync
  or something fails, explain what happened, whether the person's work is safe,
  and what they can do next.
- **Review the whole experience.** Walk through the flow from the first tap to
  the result. Check that actions give timely feedback, input survives
  interruptions where possible, and mistakes are easy to recover from. Check
  how the flow works with Dynamic Type, VoiceOver, and Reduce Motion.

## Solve the root cause

- Investigate the real root cause before changing code. Compare viable solutions instead of defaulting to a patch or workaround.
- Prefer a sound, maintainable fix. Do not dismiss the best solution just because it requires more work or an architecture change.
- When a broader change is the better solution, explain why, outline its scope, effort, and tradeoffs, and recommend it. Present it as an option for the user to decide before making a substantial architecture change.
- If proposing a temporary workaround, clearly state its limitations and what remains to fix the root cause.
- Keep solutions proportional to the problem; avoid unnecessary complexity.

## Working practices

- Read the relevant code and `ARCHITECTURE.md` before changing behavior or module boundaries. Follow existing patterns unless the root-cause analysis justifies changing them.
- Keep changes focused on the task. Preserve unrelated work and never revert user changes to simplify your implementation.
- Add or update tests for behavior changes and regressions. Test observable behavior, including relevant failure cases, rather than mirroring the implementation.
- Run the affected package's tests and relevant repository checks. Build the app when changes affect app integration. For documentation-only edits, review the diff and check formatting.
- Report what changed, why, what was validated, and any remaining limitations. Explicitly state when a check could not be run; never claim an unverified result.
- Work on a branch; repository hooks prohibit direct commits to `main`. Stage only files belonging to the requested change and keep hooks enabled.

## UI/UX quality and polish

- UI/UX polish is a core requirement. Keep animations, transitions, loading states, and layouts fluid and consistent with the design system. Avoid jank, abrupt jumps, and visual flashes; respect Reduce Motion.
- Prevent spinner flicker: show it only after 1 second of loading, then keep it visible for at least 1 full second and until completion. An operation finishing at 1.5 seconds therefore shows the spinner from 1 to 2 seconds. Apply this to presentation without delaying the underlying operation or blocking the main thread.
- Check fast, slow, failed, and cancelled interactions. Functional correctness alone is not enough: the app must feel responsive and carefully designed.

## Project

Native iOS SwiftUI client for [Vikunja](https://vikunja.io), the open-source
self-hosted task manager. Each user points the app at their own Vikunja instance
(their own URL, their own server version, their own enabled features), so the
architecture is built around isolating "talking to Vikunja's API" from everything
else, and around detecting server capabilities at runtime rather than assuming one
fixed API shape.

## Commands

Fastest iteration loop is building/testing the Swift packages directly (no
simulator boot required):

```sh
cd Packages/VikunjaCore && swift build && swift test
cd Packages/VikunjaNetworking && swift build && swift test
cd Packages/VikuAuth && swift build && swift test
cd Packages/VikuNavigation && swift build && swift test
cd Packages/VikuDesignSystem && swift build && swift test
cd Packages/Features/Onboarding && swift build && swift test
cd Packages/Features/Home && swift build && swift test
cd Packages/Features/Projects && swift build && swift test
cd Packages/Features/Tasks && swift build && swift test
cd Packages/Features/Settings && swift build && swift test
cd Packages/Features/WhatsNew && swift build && swift test
cd Packages/VikuWidgetKit && swift build && swift test
```

Run a single test (packages use swift-testing, not XCTest):

```sh
swift test --filter <SuiteName>          # whole suite
swift test --filter <SuiteName>/<testName>
```

Build the full app target (compiles both local packages and links them in):

```sh
xcodebuild -project Viku.xcodeproj -scheme Viku -destination 'generic/platform=iOS Simulator' build
```

List targets/schemes:

```sh
xcodebuild -list -project Viku.xcodeproj
```

## Architecture

For comprehensive architecture details, design rationale, and implementation patterns, see `ARCHITECTURE.md`.

The app uses MVVM with protocol-oriented layering, split across Swift Packages under `Packages/`. Key modules:
- `VikunjaCore`: domain models and protocol contracts, no networking or UI
- `VikunjaNetworking`: HTTP/JSON transport layer
- `VikuAuth`: account storage and OIDC authentication
- `VikuNavigation`: cross-feature routing via `AppRoute` and `AppRouter`
- `VikuDesignSystem`: shared design tokens and reusable views
- `VikuUI`: shared view primitives and state patterns
- `Features/*`: feature packages (Onboarding, Home, Projects, Tasks, Settings, Calendar, Search, WhatsNew)
- `VikuWidgetKit`: home-screen widget extension

The dependency graph is enforced by the compiler: Features depend only on `VikunjaCore`, `VikuNavigation`, and `VikuDesignSystem` (never on `VikunjaNetworking` or `VikuAuth`). Only `AppContainer` knows about concrete networking/auth types and wires them into protocol-typed dependencies.

## Rules for new code

These are binding for anything added under `Features/`, `VikuAuth`, or
`AppContainer` — not just aspirational. See `ARCHITECTURE.md` for the "why"
behind each one.

- **Design new features offline first.** Define how reads, writes, and UI states
  behave without connectivity before implementation. Reuse the existing local
  persistence and sync abstractions through `VikunjaCore` protocols; keep storage
  and synchronization logic out of views and feature ViewModels. Where supported,
  show cached data and persist pending changes for synchronization when connectivity
  returns. Make pending, failed, and conflicting changes visible and recoverable.
  If an operation requires the server, document that limitation and provide a clear
  offline state without losing user input. Cover offline use, reconnection, sync
  failures, and conflicts in the relevant tests.
- **Never import `VikunjaNetworking` from a Feature.** Features depend only on
  `VikunjaCore` protocols and models. Only the composition root (`AppContainer`)
  is allowed to know about concrete `VikunjaNetworking`/`VikuAuth` types and
  wire them in.
- **Views use `VikuDesignSystem` tokens, not hardcoded values.** Colors go
  through `VikuColor`, fonts through `VikuFont`, spacing through
  `VikuSpacing`, corner radii through `VikuRadius` — no raw
  `Color(...)`/`Font(...)` literals or magic-number padding in `Features/*`
  views. Add a new token there first if the one you need doesn't exist yet,
  rather than inlining a one-off value.
- **New user-facing strings go through the module's String Catalog, never a
  literal.** Add the key (English source + Spanish translation) to that
  target's `Resources/Localizable.xcstrings`, then reference it via
  `Text("key", bundle: .module)` or `String(localized: "key", bundle: .module)`
  — `bundle: .module` is required in every `Features/*`/`VikuDesignSystem`/
  `VikuWidgetKit` target; SwiftUI's default resolves against the main app
  bundle, not the package's, so omitting it silently shows the raw key or the
  wrong bundle's copy. The app target itself (`Viku/`) is the one exception —
  it has no `.module` bundle, so a literal there resolves correctly with no
  `bundle:` argument, as long as the key exists in `Viku/Localizable.xcstrings`.
  Caller-supplied or already-resolved text (dynamic data, a value handed in
  from another module) renders with `Text(verbatim:)` instead, never through
  the catalog. `scripts/audit_hardcoded_strings.sh --ci` enforces this as a
  `lint`-job CI check: a literal passed to a SwiftUI title (`Text(`, `Button(`,
  `Toggle(`, `.navigationTitle(`...) or `String(localized:)` without
  `bundle: .module`, or whose key is missing from the module's catalog, fails the
  build. So does any literal passed to a toast's `.show(`, which takes a plain
  `String`: wrap it in `String(localized:bundle:)`.
- **ViewModels take their dependency as a protocol via constructor injection**
  (e.g. `init(repository: TaskRepositoryProtocol)`), never a concrete networking
  class. A screen that needs several takes one protocol parameter each (e.g.
  `TaskDetailViewModel`'s six repositories), plus `ToastPresenting` for
  user-facing feedback. Views contain no business logic and no networking
  knowledge.
- **Each `Features/<Name>` module follows the same internal shape**:
  `Models/` (view-specific state only), `ViewModels/`, `Views/`, and
  `Navigation/` only when the feature has a route with feature-private payload
  or a self-contained stack (`ProjectsRoute`, `SettingsRoute`).
- **Navigation is exactly two mechanisms, never a third (architecture audit
  F-12).** Anything crossing a feature boundary is an `AppRoute` case pushed
  via `@Environment(AppRouter.self)` and resolved only by the app target's
  `.appDestinations(...)`. Anything staying inside one feature is a
  `Router<Route>` / `.navigationDestination(for: Route.self)` on that feature's
  stack. **No `(T) -> AnyView` destination closures, no `AnyView`-keyed
  `.navigationDestination(item:)`, no per-feature `NavigationLink(destination:)`
  into another feature.** A new cross-feature destination means a new `AppRoute`
  case + a new branch in `AppDestinations.swift` — nowhere else. `MainTabView`
  owns the per-tab `NavigationStack` + `AppRouter` (`Settings` is the one
  feature that still owns its own stack).
- **No third-party DI framework.** Dependency wiring is a plain `AppContainer`
  with constructor injection.
- **Credentials (JWT, API tokens) live in the Keychain, never `UserDefaults`.**
- **Branch on `CapabilityProvider.supports(_:)`, never on ad-hoc version
  comparisons scattered through feature code.** Version-specific logic, if
  needed, stays inside `VikunjaNetworking` (e.g. a second `Mapper` selected by
  `serverInfo.version`).
- **Tests**: `VikunjaCore` tests need no networking. `VikunjaNetworking` tests use
  real JSON fixtures (contract tests) rather than hand-written minimal payloads.
  `Features/*` tests use fake implementations of `VikunjaCore` protocols, not HTTP
  mocks.

## Conventions

- Use English for code, comments, documentation, test fixtures, and source
  localization strings. Translations in String Catalogs use the target language,
  including the required Spanish translations.
- **Commit messages: Conventional Commits format** `type(scope): description`
  (e.g., `feat(projects): add edit functionality`). Single line, no body or blank lines.
  Keep under 72 characters. Types: `feat`, `fix`, `refactor`, `docs`, `test`, `chore`, `perf`.
  Atomic commits, one logical change per commit. One type/file-group per commit roughly.
- **Pull request descriptions** consist of one line or a single paragraph that
  explains the change. Omit test results, test counts, pending simulator
  validation, and other verification status.
- **Pull request merges** use squash merging unless the user explicitly requests
  another method.
- Swift 6 language mode / strict concurrency in both packages
  (`swift-tools-version: 6.0`). Types crossing the `APIClient` boundary as a
  `Response` generic must be `Sendable`.
- Packages declare `iOS(.v17)` as their platform floor (for portability); the app
  target itself currently deploys at `IPHONEOS_DEPLOYMENT_TARGET = 26.2`, well
  above that floor.
- **Tests that build a `now` fixture and then add hours to stay "later today" must
  anchor `now` to noon, never use `Date()` directly.** Otherwise the suite flakes
  when it happens to run late at night: `now + a few hours` crosses midnight,
  flips the expected due-date bucket, and the assertion fails in CI without any
  code change. Pattern (see `TodayDigestTests.swift`,
  `TodaySnapshotLoaderTests.swift`, `CalendarSnapshotLoaderTests.swift`):
  ```swift
  private static let calendar = Calendar.current
  private static let now = calendar.date(
      bySettingHour: 12, minute: 0, second: 0, of: Date(),
  ) ?? Date()
  ```
