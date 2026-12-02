import Combine
import UIKit

/// Keeps every profile in its own folder on network storage, with this Apple TV's copy as a fallback
/// when the storage can't be reached.
///
/// Each folder in the storage folder is a profile named after the folder:
///
///     Name/profile.json   kind ("child" or "adult"), emoji and the adult's PIN hash; optional
///     Name/library.json   subscriptions, watch history, favorite channels and favorite videos
///     Name/avatar.jpg     a picture that replaces the emoji (also .png, .heic, .webp)
///
/// A folder without `profile.json` is a child profile, the safer default for a folder someone just created.
@MainActor
final class StorageSync: ObservableObject {
    enum Status: Equatable {
        case off
        case syncing
        case synced(Date)
        case failed(String)
    }

    static let locationKey = "storage.location"
    static let removedFolder = ".removed"
    private static let dirtyKey = "storage.dirty"
    /// Playback records progress every few seconds, so changes are batched before they are sent.
    private static let pushDelay: TimeInterval = 20
    private static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "webp"]

    @Published private(set) var status: Status = .off
    @Published private(set) var location: StorageLocation?
    /// Pictures from the profile folders, by profile ID.
    @Published private(set) var avatars: [String: UIImage] = [:]

    var isOn: Bool { folder != nil }

    private weak var app: AppModel?
    private var folder: RemoteFolder?
    private let defaults: UserDefaults
    private let makeFolder: (StorageLocation) -> RemoteFolder
    private var observers: [AnyCancellable] = []
    private var pendingPush: Task<Void, Never>?
    private var applyingRemote = false
    private var running: Task<Void, Never>?

    /// Changes made here that the storage doesn't have yet, which a pull must not overwrite.
    private var dirty: Bool {
        get { defaults.bool(forKey: Self.dirtyKey) }
        set { defaults.set(newValue, forKey: Self.dirtyKey) }
    }

    init(defaults: UserDefaults = .standard, makeFolder: @escaping (StorageLocation) -> RemoteFolder = { SMBFolder($0) }) {
        self.defaults = defaults
        self.makeFolder = makeFolder
        location = defaults.string(forKey: Self.locationKey).flatMap(StorageLocation.init)
        folder = location.map(makeFolder)
    }

    func attach(_ app: AppModel) {
        guard self.app !== app else { return }
        self.app = app
        observers = [app.profiles.objectWillChange.sink { [weak self] in self?.localChange() }]
        app.onLibraryCreated = { [weak self] library in self?.observe(library) }
        for library in app.loadedLibraries { observe(library) }
    }

    private func observe(_ library: LibraryStore) {
        observers.append(library.objectWillChange.sink { [weak self] in self?.localChange() })
    }

    /// Sets the storage folder, or turns network storage off with nil. Returns false for an invalid location.
    @discardableResult
    func setLocation(_ text: String?) -> Bool {
        guard let text, !text.trimmingCharacters(in: .whitespaces).isEmpty else {
            defaults.removeObject(forKey: Self.locationKey)
            location = nil
            folder = nil
            status = .off
            avatars = [:]
            return true
        }
        guard let location = StorageLocation(text) else { return false }
        defaults.set(location.description, forKey: Self.locationKey)
        self.location = location
        folder = makeFolder(location)
        // Profiles already in the folder win, so a second Apple TV or a reinstall doesn't overwrite them.
        // An empty folder receives this Apple TV's profiles in `pull`.
        dirty = false
        sync()
        return true
    }

    // MARK: Sync

    /// Sends unsaved changes, then takes over what the storage has.
    func sync() {
        guard folder != nil, running == nil else { return }
        running = Task {
            await runSync()
            running = nil
        }
    }

    /// Waits for a running sync, for tests and the management page.
    func waitForSync() async {
        await running?.value
    }

    private func runSync() async {
        guard let folder, let app else { return }
        status = .syncing
        do {
            if dirty { try await push(to: folder, app: app) }
            try await pull(from: folder, app: app)
            status = .synced(Date())
        } catch {
            DiagnosticLog.shared.log("Network storage sync failed: \(error)")
            status = .failed(error.localizedDescription)
        }
        await uploadLog()
    }

    /// Copies the diagnostic log to network storage when it changed.
    func uploadLog() async {
        guard let folder, let data = await DiagnosticLog.shared.pendingUpload() else { return }
        do {
            try await folder.write(data, to: DiagnosticLog.remoteName)
            DiagnosticLog.shared.uploaded(data)
        } catch {
            DiagnosticLog.shared.log("Copying this log to network storage failed: \(error)")
        }
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private func pull(from folder: RemoteFolder, app: AppModel) async throws {
        let names = try await folder.entries("").filter(\.isFolder).map(\.name).filter { $0 != Self.removedFolder }
        if names.isEmpty {
            // An empty folder: this Apple TV's profiles become the shared copy.
            if !app.profiles.profiles.isEmpty { try await push(to: folder, app: app) }
            return
        }
        let decoder = Self.decoder()
        var profiles: [Profile] = []
        var pins: [String: ProfileStore.StoredPin] = [:]
        var libraries: [String: LibraryFile] = [:]
        var pictures: [String: UIImage] = [:]
        for name in names {
            let settings = try await folder.read("\(name)/profile.json").flatMap { try? decoder.decode(ProfileFile.self, from: $0) }
            profiles.append(Profile(id: name, name: name, kind: settings?.kind ?? .child, avatar: settings?.avatar,
                                    autoplayNext: settings?.autoplayNext, watchedLast: settings?.watchedLast))
            if let pin = settings?.pin { pins[name] = pin }
            if let data = try await folder.read("\(name)/library.json"), let library = try? decoder.decode(LibraryFile.self, from: data) {
                libraries[name] = library
            }
            let files = try await folder.entries(name).filter { !$0.isFolder }.map(\.name)
            if let picture = Self.avatarFile(in: files), let data = try await folder.read("\(name)/\(picture)"), let image = UIImage(data: data) {
                pictures[name] = image.preparingThumbnail(of: CGSize(width: 440, height: 440)) ?? image
            }
        }
        applyingRemote = true
        defer { applyingRemote = false }
        app.profiles.replaceAll(profiles: profiles.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }, pins: pins)
        var newBases: [String: SyncBase] = [:]
        for profile in profiles {
            let library = libraries[profile.id]
            if let library {
                app.library(for: profile.id).applyRemote(subscriptions: library.subscriptions, history: library.history,
                                                         favorites: library.favorites ?? [],
                                                         favoriteVideos: library.favoriteVideos ?? [])
            }
            newBases[profile.id] = SyncBase(subscriptionIds: library?.subscriptions.map(\.id) ?? [],
                                            settings: Self.settings(of: profile, pin: pins[profile.id]),
                                            favoriteIds: library?.favorites ?? [],
                                            favoriteVideoIds: library?.favoriteVideos?.map(\.id) ?? [])
        }
        bases = newBases
        avatars = pictures
        app.profilesChanged()
    }

    /// Sends this Apple TV's changes without undoing changes made elsewhere since the last sync.
    ///
    /// Each profile is merged three ways against the state of the last sync: subscriptions added or removed
    /// here are applied to the storage's list, history keeps each video's latest entry, and settings changed
    /// here replace the storage's. Files without changes here aren't written.
    private func push(to folder: RemoteFolder, app: AppModel) async throws {
        let encoder = Self.encoder()
        let decoder = Self.decoder()
        var bases = self.bases
        for profile in app.profiles.profiles {
            let base = bases[profile.id]
            let settingsData = try await folder.read("\(profile.id)/profile.json")
            let libraryData = try await folder.read("\(profile.id)/library.json")
            // Synced before but gone from the storage: someone removed the folder, so don't bring it back.
            if base != nil, settingsData == nil, libraryData == nil { continue }

            let local = Self.settings(of: profile, pin: app.profiles.storedPins[profile.id])
            let remoteSettings = settingsData.flatMap { try? decoder.decode(ProfileFile.self, from: $0) }
            var settings = remoteSettings ?? local
            if remoteSettings == nil || base == nil || local != base?.settings {
                settings = local
                if settings != remoteSettings {
                    try await folder.write(try encoder.encode(settings), to: "\(profile.id)/profile.json")
                }
            }

            let library = app.library(for: profile.id)
            let remote = libraryData.flatMap { try? decoder.decode(LibraryFile.self, from: $0) }
            let merged = Self.merge(local: library.subscriptions, base: base?.subscriptionIds, remote: remote?.subscriptions)
            let history = LibraryStore.mergedHistory(library.history, remote?.history ?? [])
            let mergedIds = Set(merged.map(\.id))
            let favorites = Self.mergeIds(local: library.favorites, base: base?.favoriteIds, remote: remote?.favorites)
                .filter { mergedIds.contains($0) }
            let favoriteVideos = Self.mergeVideos(local: library.favoriteVideos, base: base?.favoriteVideoIds,
                                                  remote: remote?.favoriteVideos)
            if remote == nil || merged != remote?.subscriptions || history != remote?.history || favorites != (remote?.favorites ?? [])
                || favoriteVideos != (remote?.favoriteVideos ?? []) {
                let file = LibraryFile(subscriptions: merged, history: history, favorites: favorites,
                                       favoriteVideos: favoriteVideos.isEmpty ? nil : favoriteVideos)
                try await folder.write(try encoder.encode(file), to: "\(profile.id)/library.json")
            }
            applyingRemote = true
            library.applyRemote(subscriptions: merged, history: history, favorites: favorites, favoriteVideos: favoriteVideos)
            applyingRemote = false
            bases[profile.id] = SyncBase(subscriptionIds: merged.map(\.id), settings: settings, favoriteIds: favorites,
                                         favoriteVideoIds: favoriteVideos.map(\.id))
        }
        self.bases = bases
        dirty = false
    }

    /// Applies the subscriptions added and removed here since `base` to the storage's list. Without a base
    /// (never synced), nothing is known to be removed, so both lists are combined.
    nonisolated static func merge(local: [Channel], base: [String]?, remote: [Channel]?) -> [Channel] {
        guard let remote else { return local }
        let localIds = Set(local.map(\.id))
        let baseIds = Set(base ?? [])
        let removed = base == nil ? Set<String>() : baseIds.subtracting(localIds)
        let remoteIds = Set(remote.map(\.id))
        let added = local.filter { (base == nil || !baseIds.contains($0.id)) && !remoteIds.contains($0.id) }
        return remote.filter { !removed.contains($0.id) } + added
    }

    /// The same three-way merge for lists of IDs, such as favorites.
    nonisolated static func mergeIds(local: [String], base: [String]?, remote: [String]?) -> [String] {
        guard let remote else { return local }
        let baseIds = Set(base ?? [])
        let localIds = Set(local)
        let removed = base == nil ? Set<String>() : baseIds.subtracting(localIds)
        let remoteIds = Set(remote)
        let added = local.filter { (base == nil || !baseIds.contains($0)) && !remoteIds.contains($0) }
        return remote.filter { !removed.contains($0) } + added
    }

    /// The three-way merge of `mergeIds` for favorite videos. A video on the storage keeps the storage's details,
    /// so an unchanged list compares equal and isn't written again.
    nonisolated static func mergeVideos(local: [Video], base: [String]?, remote: [Video]?) -> [Video] {
        guard let remote else { return local }
        var byId = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for video in remote { byId[video.id] = video }
        return mergeIds(local: local.map(\.id), base: base, remote: remote.map(\.id)).compactMap { byId[$0] }
    }

    private static func settings(of profile: Profile, pin: ProfileStore.StoredPin?) -> ProfileFile {
        ProfileFile(kind: profile.kind, avatar: profile.avatar, pin: pin, autoplayNext: profile.autoplayNext,
                    watchedLast: profile.watchedLast)
    }

    // MARK: State of the last sync

    private static let basesKey = "storage.bases.v1"

    /// What each profile looked like after the last sync, so a push can tell changes made here from changes
    /// made on the storage.
    struct SyncBase: Codable, Equatable {
        var subscriptionIds: [String]
        var settings: ProfileFile
        /// Optional so a state saved before favorites existed still reads.
        var favoriteIds: [String]?
        /// Optional so a state saved before favorite videos existed still reads.
        var favoriteVideoIds: [String]?
    }

    private var bases: [String: SyncBase] {
        get { defaults.data(forKey: Self.basesKey).flatMap { try? JSONDecoder().decode([String: SyncBase].self, from: $0) } ?? [:] }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.basesKey) }
    }

    /// The profile picture among a profile folder's files: `avatar.*`, or else the only picture.
    nonisolated static func avatarFile(in files: [String]) -> String? {
        let pictures = files.filter { imageExtensions.contains(($0 as NSString).pathExtension.lowercased()) }.sorted()
        return pictures.first { ($0 as NSString).deletingPathExtension.lowercased() == "avatar" }
            ?? (pictures.count == 1 ? pictures[0] : nil)
    }

    // MARK: Profile folders

    /// Renames a profile's folder before the app renames the profile.
    func renameFolder(_ name: String, to newName: String) async throws {
        guard let folder else { return }
        try await folder.move(name, to: newName)
        if let picture = avatars.removeValue(forKey: name) { avatars[newName] = picture }
    }

    /// Moves a removed profile's folder aside instead of deleting it, so it can be restored.
    func removeFolder(_ name: String) async throws {
        guard let folder else { return }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        try await folder.move(name, to: "\(Self.removedFolder)/\(name) \(stamp)")
        avatars[name] = nil
    }

    // MARK: Local changes

    private func localChange() {
        guard !applyingRemote, folder != nil else { return }
        dirty = true
        pendingPush?.cancel()
        pendingPush = Task {
            // objectWillChange fires before the change, so wait for it and for more changes.
            try? await Task.sleep(for: .seconds(Self.pushDelay))
            guard !Task.isCancelled else { return }
            await pushNow()
        }
    }

    /// Saves unsaved changes right away, for example before the app goes to the background.
    func pushNow() async {
        pendingPush?.cancel()
        guard dirty, let folder, let app else { return }
        do {
            try await push(to: folder, app: app)
            status = .synced(Date())
        } catch {
            DiagnosticLog.shared.log("Sending changes to network storage failed: \(error)")
            status = .failed(error.localizedDescription)
        }
    }
}

/// `Name/profile.json` on network storage.
struct ProfileFile: Codable, Equatable {
    // Optional, so a hand-written file with only some keys still reads.
    var version: Int? = 1
    var kind: Profile.Kind?
    var avatar: String?
    var pin: ProfileStore.StoredPin?
    var autoplayNext: Bool?
    var watchedLast: Bool?

    static func == (lhs: ProfileFile, rhs: ProfileFile) -> Bool {
        // The version doesn't change what the file means.
        (lhs.kind ?? .child) == (rhs.kind ?? .child) && lhs.avatar == rhs.avatar && lhs.pin == rhs.pin
            && lhs.autoplayNext == rhs.autoplayNext && lhs.watchedLast == rhs.watchedLast
    }
}

/// `Name/library.json` on network storage.
struct LibraryFile: Codable {
    var version: Int? = 1
    var subscriptions: [Channel]
    var history: [HistoryEntry]
    /// IDs of favorite channels, shown first on the Channels tab.
    var favorites: [String]?
    /// Videos on the Favorites tab, in the order they were added.
    var favoriteVideos: [Video]?
}
