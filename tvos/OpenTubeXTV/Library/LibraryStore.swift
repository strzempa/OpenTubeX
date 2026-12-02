import Foundation

/// One profile's subscriptions and watch history, saved on the device.
///
/// tvOS gives apps no guaranteed file storage outside the caches directory, which the system can
/// clear, so the library lives in user defaults. Both lists are small: history is capped.
@MainActor
final class LibraryStore: ObservableObject {
    static let historyLimit = 500

    @Published private(set) var subscriptions: [Channel] = []
    @Published private(set) var history: [HistoryEntry] = []
    /// IDs of subscribed channels shown first on the Channels tab, in the order they were added.
    @Published private(set) var favorites: [String] = []
    /// Videos saved to the Favorites tab, in the order they were added.
    @Published private(set) var favoriteVideos: [Video] = []

    let profileId: String
    private let defaults: UserDefaults
    private let subscriptionsKey: String
    private let historyKey: String
    private let favoritesKey: String
    private let favoriteVideosKey: String
    private var historyIndex: [String: Int] = [:]
    private var pendingHistorySave: DispatchWorkItem?

    init(profileId: String, defaults: UserDefaults = .standard) {
        self.profileId = profileId
        self.defaults = defaults
        subscriptionsKey = "subscriptions.\(profileId).v1"
        historyKey = "history.\(profileId).v1"
        favoritesKey = "favorites.\(profileId).v1"
        favoriteVideosKey = "favoriteVideos.\(profileId).v1"
        subscriptions = Self.load([Channel].self, defaults, subscriptionsKey) ?? []
        history = Self.load([HistoryEntry].self, defaults, historyKey) ?? []
        favorites = Self.load([String].self, defaults, favoritesKey) ?? []
        favoriteVideos = Self.load([Video].self, defaults, favoriteVideosKey) ?? []
        rebuildHistoryIndex()
    }

    // MARK: Subscriptions

    func isSubscribed(_ channelId: String) -> Bool {
        subscriptions.contains { $0.id == channelId }
    }

    var subscribedIds: Set<String> { Set(subscriptions.map(\.id)) }

    /// Deletes everything stored for the profile, when the profile is removed.
    func erase() {
        pendingHistorySave?.cancel()
        subscriptions = []
        history = []
        favorites = []
        favoriteVideos = []
        rebuildHistoryIndex()
        defaults.removeObject(forKey: subscriptionsKey)
        defaults.removeObject(forKey: historyKey)
        defaults.removeObject(forKey: favoritesKey)
        defaults.removeObject(forKey: favoriteVideosKey)
    }

    func subscribe(_ channel: Channel) {
        guard !isSubscribed(channel.id) else { return }
        subscriptions.append(channel)
        sortAndSaveSubscriptions()
    }

    func unsubscribe(_ channelId: String) {
        subscriptions.removeAll { $0.id == channelId }
        sortAndSaveSubscriptions()
        if favorites.contains(channelId) { setFavorites(favorites.filter { $0 != channelId }) }
    }

    // MARK: Favorites

    /// Favorite channels that are still subscribed, in the order they were added.
    var favoriteChannels: [Channel] {
        let byId = Dictionary(subscriptions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return favorites.compactMap { byId[$0] }
    }

    func isFavorite(_ channelId: String) -> Bool {
        favorites.contains(channelId)
    }

    /// Adds a subscribed channel to Favorites, or removes it.
    func toggleFavorite(_ channelId: String) {
        if isFavorite(channelId) {
            setFavorites(favorites.filter { $0 != channelId })
        } else if isSubscribed(channelId) {
            setFavorites(favorites + [channelId])
        }
    }

    private func setFavorites(_ ids: [String]) {
        var seen = Set<String>()
        favorites = ids.filter { seen.insert($0).inserted }
        Self.save(favorites, defaults, favoritesKey)
    }

    // MARK: Favorite videos

    func isFavoriteVideo(_ videoId: String) -> Bool {
        favoriteVideos.contains { $0.id == videoId }
    }

    /// Adds a video to the Favorites tab, or removes it.
    func toggleFavoriteVideo(_ video: Video) {
        if isFavoriteVideo(video.id) {
            setFavoriteVideos(favoriteVideos.filter { $0.id != video.id })
        } else {
            setFavoriteVideos(favoriteVideos + [video])
        }
    }

    private func setFavoriteVideos(_ videos: [Video]) {
        var seen = Set<String>()
        favoriteVideos = videos.filter { seen.insert($0.id).inserted }
        Self.save(favoriteVideos, defaults, favoriteVideosKey)
    }

    /// Adds channels that aren't subscribed yet and fills in missing names and avatars of existing ones.
    /// Returns how many channels were added.
    @discardableResult
    func merge(_ channels: [Channel]) -> Int {
        var byId = Dictionary(subscriptions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var added = 0
        for channel in channels {
            if var existing = byId[channel.id] {
                if existing.name == existing.id, channel.name != channel.id { existing.name = channel.name }
                if existing.thumbnail == nil { existing.thumbnail = channel.thumbnail }
                byId[channel.id] = existing
            } else {
                byId[channel.id] = channel
                added += 1
            }
        }
        subscriptions = Array(byId.values)
        sortAndSaveSubscriptions()
        return added
    }

    /// Replaces all subscriptions, for an import that should mirror another app exactly.
    func replaceSubscriptions(with channels: [Channel]) {
        var seen = Set<String>()
        subscriptions = channels.filter { seen.insert($0.id).inserted }
        sortAndSaveSubscriptions()
    }

    /// Updates a subscribed channel's name and avatar after loading its page.
    func refresh(_ channel: Channel) {
        guard let index = subscriptions.firstIndex(where: { $0.id == channel.id }) else { return }
        let current = subscriptions[index]
        let updated = Channel(id: channel.id,
                              name: channel.name.isEmpty ? current.name : channel.name,
                              thumbnail: channel.thumbnail ?? current.thumbnail)
        guard updated != current else { return }
        subscriptions[index] = updated
        sortAndSaveSubscriptions()
    }

    private func sortAndSaveSubscriptions() {
        subscriptions.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        Self.save(subscriptions, defaults, subscriptionsKey)
    }

    // MARK: History

    func historyEntry(for videoId: String) -> HistoryEntry? {
        historyIndex[videoId].map { history[$0] }
    }

    /// Records the playback position. Saving is debounced, since the player reports it every few seconds.
    func recordProgress(_ video: Video, position: Double, duration: Double?) {
        var video = video
        if let duration, duration > 0 { video.duration = duration }
        if let index = historyIndex[video.id] {
            var entry = history.remove(at: index)
            if video.duration == nil { video.duration = entry.video.duration }
            entry.video = video
            entry.position = position
            entry.watchedAt = Self.now()
            history.insert(entry, at: 0)
        } else {
            history.insert(HistoryEntry(video: video, position: position, watchedAt: Self.now()), at: 0)
            if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
        }
        rebuildHistoryIndex()
        scheduleHistorySave()
    }

    func removeFromHistory(_ videoId: String) {
        history.removeAll { $0.id == videoId }
        rebuildHistoryIndex()
        saveHistoryNow()
    }

    /// Marks videos as not watched while keeping them in the history. Each entry's time moves a second later, so it
    /// wins over the watched copy when histories from network storage merge, and the history keeps its order.
    func markUnwatched(_ ids: Set<String>) {
        var changed = false
        for index in history.indices where ids.contains(history[index].id) && history[index].position > 0 {
            history[index].position = 0
            history[index].watchedAt += 1
            changed = true
        }
        if changed { saveHistoryNow() }
    }

    func clearHistory() {
        history = []
        rebuildHistoryIndex()
        saveHistoryNow()
    }

    func saveHistoryNow() {
        pendingHistorySave?.cancel()
        pendingHistorySave = nil
        Self.save(history, defaults, historyKey)
    }

    /// Saves at most 5 seconds after the first unsaved change. Restarting the delay on every change would
    /// postpone the save for as long as a video plays, since the player reports progress every 5 seconds.
    private func scheduleHistorySave() {
        guard pendingHistorySave == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.saveHistoryNow() }
        pendingHistorySave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    private func rebuildHistoryIndex() {
        historyIndex = Dictionary(history.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Moves another library's data here, when a profile is renamed.
    func takeOver(_ other: LibraryStore) {
        subscriptions = other.subscriptions
        history = other.history
        rebuildHistoryIndex()
        sortAndSaveSubscriptions()
        saveHistoryNow()
        setFavorites(other.favorites)
        setFavoriteVideos(other.favoriteVideos)
        other.erase()
    }

    // MARK: Network storage

    /// Takes the subscriptions from network storage and merges the history, keeping each video's latest entry,
    /// so videos watched on another Apple TV and here both stay.
    func applyRemote(subscriptions remoteSubscriptions: [Channel], history remoteHistory: [HistoryEntry], favorites remoteFavorites: [String]? = nil,
                     favoriteVideos remoteFavoriteVideos: [Video]? = nil) {
        var seen = Set<String>()
        let channels = remoteSubscriptions.filter { seen.insert($0.id).inserted }
        if Set(channels) != Set(subscriptions) {
            subscriptions = channels
            sortAndSaveSubscriptions()
        }
        let merged = Self.mergedHistory(history, remoteHistory)
        if merged != history {
            history = merged
            rebuildHistoryIndex()
            saveHistoryNow()
        }
        if let remoteFavorites, remoteFavorites != favorites {
            setFavorites(remoteFavorites)
        }
        if let remoteFavoriteVideos, remoteFavoriteVideos != favoriteVideos {
            setFavoriteVideos(remoteFavoriteVideos)
        }
    }

    /// Whole seconds, which network storage's ISO 8601 dates keep exactly, so a synced entry compares equal.
    private static func now() -> Date {
        Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
    }

    /// Two histories combined, keeping each video's latest entry, newest first.
    nonisolated static func mergedHistory(_ first: [HistoryEntry], _ second: [HistoryEntry]) -> [HistoryEntry] {
        var latest: [String: HistoryEntry] = [:]
        for entry in first + second {
            if let existing = latest[entry.id], existing.watchedAt >= entry.watchedAt { continue }
            latest[entry.id] = entry
        }
        return latest.values
            .sorted { $0.watchedAt != $1.watchedAt ? $0.watchedAt > $1.watchedAt : $0.id < $1.id }
            .prefix(historyLimit)
            .map { $0 }
    }

    // MARK: Export

    /// Subscriptions as JSON that this app, OpenTubeX and FreeTube can import.
    func exportSubscriptions() -> Data {
        let payload: [String: Any] = [
            "app": "OpenTubeX TV",
            "subscriptions": subscriptions.map { channel -> [String: String] in
                var entry = ["id": channel.id, "name": channel.name, "url": channel.url.absoluteString]
                if let thumbnail = channel.thumbnail { entry["thumbnail"] = thumbnail.absoluteString }
                return entry
            }
        ]
        return (try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    // MARK: Storage

    private static func load<T: Decodable>(_ type: T.Type, _ defaults: UserDefaults, _ key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func save<T: Encodable>(_ value: T, _ defaults: UserDefaults, _ key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }
}
