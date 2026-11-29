import Foundation
import ImageIO
import Observation
import VikunjaCore
import VikuUI

/// Drives the "Default Project" row in Settings' General section: lets the
/// user change which project new tasks default into (`User.defaultProjectID`
/// on the Vikunja server), presented via `ProjectPickerSheet`.
@MainActor
@Observable
public final class DefaultProjectSettingsViewModel {
    public private(set) var projects: [Project] = []
    public private(set) var defaultProjectID: Int?
    public private(set) var loadState: ScreenLoadState<Void> = .idle
    /// The account's own IANA zone (`User.timezone`), shown read-only below
    /// the "Default Project" row — there's no editing flow for it yet. Seeded
    /// from `timezoneCache` so it shows the last known value immediately
    /// instead of disappearing while `load()` is in flight, then overwritten
    /// with whatever `load()` reports (`nil` if the user never set one).
    public private(set) var accountTimezone: String?
    /// The signed-in Vikunja user's display name (`User.name`, falling back
    /// to `User.username` when unset) — shown in the Connection section's
    /// avatar row above the settings list. Seeded from `displayNameCache` so
    /// the avatar shows its last known initials immediately instead of the
    /// "?" placeholder while `load()` is in flight, then overwritten with
    /// whatever `load()` reports. Reuses this view model's existing
    /// `fetchCurrentUser()` call rather than firing a second one just for
    /// that row.
    public private(set) var accountDisplayName: String?
    private(set) var accountUsername: String?
    private(set) var accountAvatar: CGImage?

    public var isLoading: Bool {
        loadState == .loading
    }

    /// The picker's offering: real projects only, never Favorites or a
    /// saved filter (the server's `default_project_id` write rejects both —
    /// they're pseudo-projects with no row in the real `projects` table) or
    /// archived projects. Same reasoning as `HomeSelectionSettingsViewModel`'s
    /// `pickableProjects`, minus the saved-filter allowance: a filter can be
    /// a Home destination, but it can't own newly created tasks.
    public var pickableProjects: [Project] {
        projects.filter { !$0.isArchived }.realProjectsOnly()
    }

    /// The default project's display name, or `nil` when none is known — the
    /// row falls back to a localized "None" subtitle in that case. Before
    /// `load()` resolves (including a failed load, so a transient error
    /// doesn't flash "None" over a real value), this is the last known title
    /// from `defaultProjectCache`; once it resolves, it's always the freshly
    /// fetched project's title.
    public var defaultProjectTitle: String? {
        guard loadState == .loaded else {
            return cachedDefaultProject?.title
        }
        guard let defaultProjectID else { return nil }
        return projects.first { $0.id.remoteValue == defaultProjectID }?.title
    }

    private let userRepository: UserRepositoryProtocol
    private let projectRepository: ProjectRepositoryProtocol
    private let defaultProjectCache: DefaultProjectCaching
    private let timezoneCache: AccountTimezoneCaching
    private let displayNameCache: AccountDisplayNameCaching
    private let toastPresenter: ToastPresenting
    private let avatarRepository: UserAvatarRepositoryProtocol?
    private let avatarCache: AccountAvatarCaching?
    /// Snapshotted once at init, like `QuickAddTaskViewModel.cachedDefaultProject` —
    /// only matters before `load()` resolves, and `load()` is the only thing
    /// that changes the on-device cache afterwards.
    private let cachedDefaultProject: CachedDefaultProject?

    public init(
        userRepository: UserRepositoryProtocol,
        projectRepository: ProjectRepositoryProtocol,
        defaultProjectCache: DefaultProjectCaching,
        timezoneCache: AccountTimezoneCaching,
        displayNameCache: AccountDisplayNameCaching,
        toastPresenter: ToastPresenting,
        avatarRepository: UserAvatarRepositoryProtocol? = nil,
        avatarCache: AccountAvatarCaching? = nil,
    ) {
        self.userRepository = userRepository
        self.projectRepository = projectRepository
        self.defaultProjectCache = defaultProjectCache
        self.timezoneCache = timezoneCache
        self.displayNameCache = displayNameCache
        self.toastPresenter = toastPresenter
        self.avatarRepository = avatarRepository
        self.avatarCache = avatarCache
        self.cachedDefaultProject = defaultProjectCache.cachedDefaultProject()
        self.accountTimezone = timezoneCache.cachedTimezone()
        self.accountDisplayName = displayNameCache.cachedDisplayName()
    }

    public func load() async {
        if loadState != .loaded {
            loadState = .loading
        }
        do {
            async let fetchedProjects = projectRepository.fetchProjects()
            async let currentUser = userRepository.fetchCurrentUser()
            // The avatar only needs the profile, even if the projects request fails.
            if avatarRepository != nil, let user = try? await currentUser, !Task.isCancelled {
                accountUsername = user.username
            }
            projects = try await fetchedProjects
            let user = try await currentUser
            defaultProjectID = user.defaultProjectID
            accountTimezone = user.timezone
            let trimmedName = user.name?.trimmingCharacters(in: .whitespaces)
            accountDisplayName = (trimmedName?.isEmpty == false ? trimmedName : nil) ?? user.username
            if user.timezone != timezoneCache.cachedTimezone() {
                timezoneCache.setCachedTimezone(user.timezone)
            }
            if accountDisplayName != displayNameCache.cachedDisplayName() {
                displayNameCache.setCachedDisplayName(accountDisplayName)
            }
            let freshDefaultProject = defaultProjectID.flatMap { id in
                projects.first { $0.id.remoteValue == id }
                    .map { CachedDefaultProject(id: id, title: $0.title, hexColor: $0.hexColor) }
            }
            if freshDefaultProject != defaultProjectCache.cachedDefaultProject() {
                defaultProjectCache.setCachedDefaultProject(freshDefaultProject)
            }
            loadState = .loaded
        } catch let error as VikunjaError {
            loadState = .failure(error.displayMessage)
        } catch {
            loadState = .failure(error.localizedDescription)
        }
    }

    func loadAvatar(username: String?) async {
        guard let avatarRepository, !Task.isCancelled else { return }
        if accountAvatar == nil, let data = await avatarCache?.cachedAvatar(), !Task.isCancelled {
            accountAvatar = Self.decodeAvatar(data)
        }
        guard let username, !Task.isCancelled else { return }

        do {
            let data = try await avatarRepository.fetchAvatar(username: username)
            try Task.checkCancellation()
            if let data {
                guard let image = Self.decodeAvatar(data) else { return }
                accountAvatar = image
            } else {
                accountAvatar = nil
            }
            await avatarCache?.setCachedAvatar(data)
        } catch {
            // Keep the last valid image when refreshing fails.
        }
    }

    private static func decodeAvatar(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 128,
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }

    /// Commits the picker's selection. Optimistic, with rollback on failure —
    /// matches `NotificationsViewModel`'s toast-on-failure convention. Also
    /// refreshes `defaultProjectCache` so quick-add's instant preselection
    /// doesn't show the stale default until its next once-per-launch refresh.
    public func selectDefaultProject(_ project: Project?) async {
        let previous = defaultProjectID
        // Not reachable until Projects' own offline-create path exists — a
        // project without a synced id yet can't be the server-side default.
        let projectID = project?.id.remoteValue
        defaultProjectID = projectID
        do {
            let updated = try await userRepository.updateDefaultProject(id: projectID)
            defaultProjectID = updated.defaultProjectID
            defaultProjectCache.setCachedDefaultProject(
                projectID.map { id in
                    CachedDefaultProject(id: id, title: project?.title ?? "", hexColor: project?.hexColor ?? "")
                },
            )
        } catch let error as VikunjaError {
            defaultProjectID = previous
            toastPresenter.show(error.displayMessage, style: .error)
        } catch {
            defaultProjectID = previous
            toastPresenter.show(error.localizedDescription, style: .error)
        }
    }
}
