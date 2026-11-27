import SwiftUI

@MainActor
final class SearchModel: ObservableObject {
    /// Channels searched at once when a profile may only search its subscriptions.
    static let concurrentChannelSearches = 6

    @Published var query = ""
    @Published var kind: YouTubeClient.SearchKind = .videos
    @Published private(set) var videos: [Video] = []
    @Published private(set) var channels: [Channel] = []
    @Published private(set) var isLoading = false
    @Published private(set) var error: String?

    private var continuation: String?
    private var searchedQuery = ""
    private var searchedKind: YouTubeClient.SearchKind = .videos
    private var searchedRestricted = false
    private var task: Task<Void, Never>?

    /// Searches YouTube, or with `within` set, only those channels.
    func search(within subscriptions: [Channel]?) {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let restricted = subscriptions != nil
        guard !query.isEmpty, query != searchedQuery || kind != searchedKind || restricted != searchedRestricted else { return }
        searchedQuery = query
        searchedKind = kind
        searchedRestricted = restricted
        task?.cancel()
        videos = []
        channels = []
        continuation = nil
        error = nil
        isLoading = true
        let kind = kind
        task = Task {
            if let subscriptions {
                await searchSubscriptions(subscriptions, query: query, kind: kind)
            } else {
                do {
                    let json = try await YouTubeClient.shared.search(query, kind: kind)
                    guard !Task.isCancelled else { return }
                    apply(json, kind: kind)
                } catch {
                    guard !Task.isCancelled else { return }
                    self.error = error.localizedDescription
                }
            }
            if !Task.isCancelled { isLoading = false }
        }
    }

    func loadMore() {
        guard let token = continuation, !isLoading else { return }
        continuation = nil
        isLoading = true
        let kind = searchedKind
        task = Task {
            if let json = try? await YouTubeClient.shared.searchContinuation(token), !Task.isCancelled {
                apply(json, kind: kind)
            }
            isLoading = false
        }
    }

    private func apply(_ json: [String: Any], kind: YouTubeClient.SearchKind) {
        if kind == .videos {
            let page = InnerTubeParsing.videos(json)
            let known = Set(videos.map(\.id))
            videos += page.items.filter { !known.contains($0.id) }
            continuation = page.continuation
        } else {
            let page = InnerTubeParsing.channels(json)
            let known = Set(channels.map(\.id))
            channels += page.items.filter { !known.contains($0.id) }
            continuation = page.continuation
        }
    }

    /// Matches channel names locally and searches each channel's uploads on YouTube.
    private func searchSubscriptions(_ subscriptions: [Channel], query: String, kind: YouTubeClient.SearchKind) async {
        let needle = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        if kind == .channels {
            channels = subscriptions.filter {
                $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).contains(needle)
            }
            return
        }
        var results: [String: [Video]] = [:]
        await withTaskGroup(of: (Channel, [Video]).self) { group in
            var iterator = subscriptions.makeIterator()
            func next() -> Bool {
                guard let channel = iterator.next() else { return false }
                group.addTask {
                    guard let json = try? await YouTubeClient.shared.searchChannel(channel.id, query: query) else { return (channel, []) }
                    return (channel, InnerTubeParsing.videos(json).items)
                }
                return true
            }
            for _ in 0..<Self.concurrentChannelSearches where next() {}
            while let (channel, found) = await group.next() {
                results[channel.id] = found.prefix(12).map { video in
                    var video = video
                    // Results of a channel search belong to that channel.
                    video.channelId = channel.id
                    video.channelName = channel.name
                    return video
                }
                _ = next()
            }
        }
        guard !Task.isCancelled else { return }
        // Interleave channels so one channel's many matches don't bury the others.
        let lists = subscriptions.compactMap { results[$0.id] }.filter { !$0.isEmpty }
        var merged: [Video] = []
        var seen = Set<String>()
        for index in 0..<(lists.map(\.count).max() ?? 0) {
            for list in lists where index < list.count && seen.insert(list[index].id).inserted {
                merged.append(list[index])
            }
        }
        videos = merged
    }
}

struct SearchView: View {
    let permissions: Permissions
    @StateObject private var model = SearchModel()
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.kidsLayout) private var kidsLayout

    private var scope: [Channel]? {
        permissions.searchesAllOfYouTube ? nil : library.subscriptions
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                Picker("Search for", selection: $model.kind) {
                    Text("Videos").tag(YouTubeClient.SearchKind.videos)
                    Text("Channels").tag(YouTubeClient.SearchKind.channels)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 700)
                .padding(.horizontal, 10)

                if !permissions.searchesAllOfYouTube {
                    Label("Searching only this profile's channels", systemImage: "lock.shield")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                }

                if let error = model.error {
                    MessageView(systemImage: "wifi.exclamationmark", title: "Search failed", message: error)
                } else if model.kind == .videos, !model.videos.isEmpty {
                    VideoGrid(videos: model.videos) { if scope == nil { model.loadMore() } }
                } else if model.kind == .channels, !model.channels.isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: ChannelCard.columns(kidsLayout: kidsLayout)), spacing: 30) {
                        ForEach(model.channels) { channel in
                            ChannelCard(channel: channel)
                                .onAppear {
                                    if scope == nil, channel.id == model.channels.last?.id { model.loadMore() }
                                }
                        }
                    }
                }
                if model.isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                }
            }
            .padding(.vertical, 40)
        }
        .searchable(text: $model.query, prompt: Text(permissions.searchesAllOfYouTube ? "Search YouTube" : "Search my channels"))
        .onSubmit(of: .search) { model.search(within: scope) }
        .onChange(of: model.kind) { model.search(within: scope) }
        // The tvOS keyboard has no obvious submit key, so search once typing pauses.
        .task(id: model.query) {
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            model.search(within: scope)
        }
    }
}
