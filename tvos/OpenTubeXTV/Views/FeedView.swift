import SwiftUI

struct FeedView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var feed: FeedModel
    @EnvironmentObject private var server: LibraryServer
    @EnvironmentObject private var app: AppModel
    @Environment(\.permissions) private var permissions
    @Environment(\.kidsLayout) private var kidsLayout
    /// The choice made on this screen; nil until the toggle is used, so the saved or default value applies.
    @State private var onlyUnwatchedChoice: Bool?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                header
                if library.subscriptions.isEmpty {
                    MessageView(
                        systemImage: "person.2.badge.plus",
                        title: "No subscriptions yet",
                        message: emptyMessage
                    )
                } else if feed.videos.isEmpty && feed.isRefreshing {
                    ProgressView().frame(maxWidth: .infinity).padding(120)
                } else if feed.videos.isEmpty && !watchedFromSubscriptions.isEmpty {
                    // Something to watch even when nothing loads: what this profile watched from its channels.
                    VideoGrid(videos: watchedFromSubscriptions, focusesFirstVideo: kidsLayout)
                } else if feed.videos.isEmpty {
                    MessageView(systemImage: "wifi.exclamationmark", title: "The feed couldn't be loaded",
                                actionTitle: "Try again") { feed.refresh(library) }
                } else if sections.favorites.isEmpty && sections.others.isEmpty && onlyUnwatched {
                    MessageView(systemImage: "checkmark.circle", title: "You've watched everything",
                                message: String(localized: "Turn off Only unwatched to see watched videos again."))
                } else {
                    let (favorites, others) = sections
                    if !liveNow.isEmpty {
                        sectionTitle("Live now", systemImage: "dot.radiowaves.left.and.right")
                        VideoGrid(videos: liveNow, focusesFirstVideo: kidsLayout)
                        if favorites.isEmpty { sectionTitle("All subscriptions", systemImage: nil) }
                    }
                    // Children start on the first video, so the select button plays it without moving down first.
                    if !favorites.isEmpty {
                        sectionTitle("Favorites", systemImage: "star.fill")
                        VideoGrid(videos: favorites, focusesFirstVideo: kidsLayout && liveNow.isEmpty)
                        sectionTitle("All subscriptions", systemImage: nil)
                    }
                    VideoGrid(videos: others, focusesFirstVideo: kidsLayout && favorites.isEmpty && liveNow.isEmpty)
                }
            }
            .padding(.vertical, 40)
        }
        .task {
            if feed.isStale { feed.refresh(library) }
        }
    }

    /// Videos watched before from subscribed channels, most recent first, for when the feed couldn't be loaded.
    private var watchedFromSubscriptions: [Video] {
        let subscribed = library.subscribedIds
        return library.history.map(\.video).filter { video in
            video.channelId.map(subscribed.contains) == true && (permissions.seesShorts || video.isShort != true)
        }
    }

    private var liveNow: [Video] { permissions.seesLive ? feed.liveNow : [] }

    /// How many of the newest videos from favorite channels show above the rest.
    static let favoriteVideos = 8

    /// The newest videos of favorite channels first; everything else, older favorites included, below.
    private var sections: (favorites: [Video], others: [Video]) {
        // Streams on now show in their own row above.
        let live = Set(liveNow.map(\.id))
        var visible = (permissions.seesShorts ? feed.videos : feed.videos.filter { $0.isShort != true })
            .filter { !live.contains($0.id) }
        if onlyUnwatched {
            // Started videos stay, so they can be finished; only those watched to the end go.
            visible = visible.filter { library.historyEntry(for: $0.id)?.isFinished != true }
        } else if app.current?.movesWatchedLast ?? true {
            visible = Self.watchedLast(visible) { library.historyEntry(for: $0.id)?.isFinished == true }
        }
        let favoriteIds = Set(library.favorites)
        guard !favoriteIds.isEmpty else { return ([], visible) }
        let favorites = Array(visible.filter { $0.channelId.map(favoriteIds.contains) ?? false }.prefix(Self.favoriteVideos))
        let shown = Set(favorites.map(\.id))
        return (favorites, visible.filter { !shown.contains($0.id) })
    }

    /// Videos watched to the end after the rest, each group keeping its order, newest first.
    nonisolated static func watchedLast(_ videos: [Video], isWatched: (Video) -> Bool) -> [Video] {
        let watched = videos.filter(isWatched)
        guard !watched.isEmpty else { return videos }
        return videos.filter { !isWatched($0) } + watched
    }

    private func sectionTitle(_ title: LocalizedStringKey, systemImage: String?) -> some View {
        Group {
            if let systemImage {
                Label(title, systemImage: systemImage)
            } else {
                Text(title)
            }
        }
        .font(.headline)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 30) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Subscriptions").font(.title2.weight(.bold))
                Text(status).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if !library.subscriptions.isEmpty {
                Toggle(isOn: Binding(get: { onlyUnwatched }, set: setOnlyUnwatched)) {
                    Label("Only unwatched", systemImage: "eye.slash")
                }
                .fixedSize()
                Button {
                    feed.refresh(library)
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(feed.isRefreshing)
            }
        }
        .padding(.horizontal, 10)
    }

    // MARK: Only unwatched

    private var onlyUnwatchedKey: String { "feed.onlyUnwatched.\(library.profileId)" }

    /// Saved per profile on this Apple TV. Adults start with it on, to see what's new; children with it off,
    /// so favorite episodes they rewatch stay in reach.
    private var onlyUnwatched: Bool {
        onlyUnwatchedChoice
            ?? (UserDefaults.standard.object(forKey: onlyUnwatchedKey) as? Bool)
            ?? (app.current?.kind == .adult)
    }

    private func setOnlyUnwatched(_ value: Bool) {
        onlyUnwatchedChoice = value
        UserDefaults.standard.set(value, forKey: onlyUnwatchedKey)
    }

    private var status: String {
        if feed.isRefreshing { return String(localized: "Refreshing \(library.subscriptions.count) channels…") }
        var parts = [String(localized: "\(library.subscriptions.count) channels")]
        if let updated = feed.lastUpdated {
            parts.append(String(localized: "updated \(Formatting.relative(updated))"))
        }
        if feed.videos.isEmpty && !watchedFromSubscriptions.isEmpty {
            parts.append(String(localized: "YouTube didn't answer, showing videos watched before"))
        } else if feed.channelsFromPages > 0 {
            parts.append(String(localized: "YouTube's feed didn't answer, showing videos from channel pages"))
        }
        if feed.failedChannels > 0 {
            parts.append(String(localized: "\(feed.failedChannels) didn't load"))
        }
        return parts.joined(separator: " · ")
    }

    private var emptyMessage: String {
        if !permissions.managesSubscriptions {
            return String(localized: "Ask an adult to add channels to this profile.")
        }
        if let address = server.address {
            return String(localized: "Open \(address) in a browser on your computer or phone to import your subscriptions, or find channels in Search.")
        }
        return String(localized: "Find channels in Search, or connect the Apple TV to your network to import subscriptions from a computer.")
    }
}
