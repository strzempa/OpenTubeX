import Foundation

/// The profiles, each profile's library and feed, and who is watching now.
@MainActor
final class AppModel: ObservableObject {
    /// How long the app may stay in the background before it starts over with the default profile.
    static let profilePromptDelay: TimeInterval = 60

    let profiles: ProfileStore
    /// The profile using the app, or nil while the profile picker shows.
    @Published private(set) var current: Profile?
    /// Whether someone chose Switch profile, so the picker stays instead of the default profile opening.
    @Published private(set) var isChoosingProfile = false

    /// The guest's settings, saved only on this Apple TV.
    private(set) var guestProfile: Profile
    private static let guestSettingsKey = "guestProfile.v1"

    private var libraries: [String: LibraryStore] = [:]
    private var feeds: [String: FeedModel] = [:]
    private let defaults: UserDefaults
    private var backgroundedAt: Date?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        profiles = ProfileStore(defaults: defaults)
        let saved = defaults.data(forKey: Self.guestSettingsKey).flatMap { try? JSONDecoder().decode(GuestSettings.self, from: $0) }
        guestProfile = .guest(autoplayNext: saved?.autoplayNext, watchedLast: saved?.watchedLast)
        openDefaultProfile()
    }

    /// The profile the app opens with: the guest while there are no profiles, otherwise the child profile, so a
    /// child never lands in an adult's profile. With several child profiles it isn't clear whose it is, so the
    /// picker shows instead.
    var defaultProfile: Profile? {
        if profiles.profiles.isEmpty { return guestProfile }
        let children = profiles.profiles.filter { $0.kind == .child }
        return children.count == 1 ? children[0] : nil
    }

    /// Opens the default profile unless someone is using the app or choosing a profile.
    func openDefaultProfile() {
        guard current == nil, !isChoosingProfile, let profile = defaultProfile else { return }
        enter(profile)
    }

    /// Lets network storage follow changes of libraries opened later.
    var onLibraryCreated: ((LibraryStore) -> Void)?
    var loadedLibraries: [LibraryStore] { Array(libraries.values) }

    func library(for profileId: String) -> LibraryStore {
        if let library = libraries[profileId] { return library }
        let library = LibraryStore(profileId: profileId, defaults: defaults)
        libraries[profileId] = library
        onLibraryCreated?(library)
        return library
    }

    func feed(for profileId: String) -> FeedModel {
        if let feed = feeds[profileId] { return feed }
        let feed = FeedModel(profileId: profileId)
        feeds[profileId] = feed
        return feed
    }

    /// Opens a profile. Callers check adult PINs first.
    func enter(_ profile: Profile) {
        current = profile
        isChoosingProfile = false
        let feed = feed(for: profile.id)
        feed.loadsLive = Permissions(kind: profile.kind).seesLive
        if feed.isStale { feed.refresh(library(for: profile.id)) }
    }

    /// Shows the profile picker, for example so an adult can enter their PIN.
    func switchProfile() {
        if let current { library(for: current.id).saveHistoryNow() }
        current = nil
        isChoosingProfile = true
    }

    func didEnterBackground() {
        backgroundedAt = Date()
        for library in libraries.values { library.saveHistoryNow() }
    }

    func didBecomeActive() {
        defer { backgroundedAt = nil }
        if let backgroundedAt, Date().timeIntervalSince(backgroundedAt) >= Self.profilePromptDelay {
            // Coming back later counts as a new start: an adult who left doesn't stay signed in.
            if let current { library(for: current.id).saveHistoryNow() }
            current = nil
            isChoosingProfile = false
            openDefaultProfile()
        } else if let current {
            let feed = feed(for: current.id)
            if feed.isStale { feed.refresh(library(for: current.id)) }
        }
    }

    /// A profile by ID, including the guest.
    func profile(_ id: String) -> Profile? {
        id == Profile.guestId ? guestProfile : profiles.profile(id)
    }

    func setAutoplayNext(_ value: Bool?, for id: String) {
        if id == Profile.guestId {
            guestProfile.autoplayNext = value
            saveGuestSettings()
        } else {
            profiles.setAutoplayNext(value, for: id)
        }
    }

    func setWatchedLast(_ value: Bool?, for id: String) {
        if id == Profile.guestId {
            guestProfile.watchedLast = value
            saveGuestSettings()
        } else {
            profiles.setWatchedLast(value, for: id)
        }
    }

    private struct GuestSettings: Codable {
        var autoplayNext: Bool?
        var watchedLast: Bool?
    }

    private func saveGuestSettings() {
        let settings = GuestSettings(autoplayNext: guestProfile.autoplayNext, watchedLast: guestProfile.watchedLast)
        if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: Self.guestSettingsKey) }
    }

    /// Keeps the current profile's name up to date and leaves it when it is removed. The guest is left once
    /// profiles arrive, for example from network storage, so a child doesn't stay in a profile without limits.
    func profilesChanged() {
        if let current {
            if current.isGuest {
                if profiles.profiles.isEmpty {
                    self.current = guestProfile
                } else {
                    library(for: current.id).saveHistoryNow()
                    self.current = nil
                }
            } else {
                self.current = profiles.profile(current.id)
            }
        }
        // Profiles may arrive from network storage after launch.
        openDefaultProfile()
    }

    func removeProfile(_ id: String) {
        profiles.remove(id)
        library(for: id).erase()
        feed(for: id).erase()
        libraries[id] = nil
        feeds[id] = nil
        profilesChanged()
    }

    /// Renames a profile and moves its subscriptions and history to the new name, which is also its ID.
    func renameProfile(_ id: String, to name: String) {
        guard let newId = profiles.validName(name, replacing: id), newId != id else { return }
        profiles.rename(id, to: newId)
        library(for: newId).takeOver(library(for: id))
        libraries[id] = nil
        feed(for: id).erase()
        feeds[id] = nil
        if current?.id == id { current = profiles.profile(newId) }
        profilesChanged()
    }
}
