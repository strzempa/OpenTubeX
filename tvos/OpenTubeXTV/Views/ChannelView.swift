import SwiftUI

@MainActor
final class ChannelModel: ObservableObject {
    enum Tab: Hashable {
        case videos, live
    }

    @Published private(set) var channel: Channel
    @Published private(set) var videos: [Video] = []
    @Published private(set) var isLoading = false
    @Published private(set) var error: String?
    /// Whether the channel streams on YouTube, read from the tabs of its page.
    @Published private(set) var hasLiveTab = false
    @Published private(set) var tab: Tab = .videos
    /// The Live tab: streams on now first, then past ones.
    @Published private(set) var streams: [Video] = []
    @Published private(set) var streamsError: String?

    private var continuation: String?
    private var streamsContinuation: String?
    private var loadedStreams = false

    init(channel: Channel) {
        self.channel = channel
    }

    /// The videos of the open tab.
    var shown: [Video] { tab == .live ? streams : videos }
    var shownError: String? { tab == .live ? streamsError : error }

    func load(library: LibraryStore) async {
        guard videos.isEmpty, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let json = try await YouTubeClient.shared.channelVideos(channelId: channel.id)
            if let metadata = InnerTubeParsing.channelMetadata(json) {
                channel = metadata
                library.refresh(metadata)
            }
            hasLiveTab = InnerTubeParsing.channelTabs(json).all.contains("streams")
            let page = InnerTubeParsing.videos(json)
            videos = page.items.map(withChannel)
            continuation = page.continuation
            if !videos.isEmpty { return }
        } catch {
            self.error = error.localizedDescription
        }
        // The RSS feed still lists the newest uploads when the channel page can't be read.
        if let feed = try? await YouTubeClient.shared.channelFeed(channelId: channel.id) {
            if let named = feed.channel, channel.name.isEmpty { channel.name = named.name }
            videos = feed.videos
            if !videos.isEmpty { error = nil }
        }
    }

    func select(_ tab: Tab) {
        self.tab = tab
        guard tab == .live, !loadedStreams, !isLoading else { return }
        loadedStreams = true
        isLoading = true
        Task {
            do {
                let json = try await YouTubeClient.shared.channelStreams(channelId: channel.id)
                if InnerTubeParsing.channelTabs(json).selected == "streams" {
                    let page = InnerTubeParsing.videos(json)
                    streams = page.items.map(withChannel)
                    streamsContinuation = page.continuation
                }
                if streams.isEmpty { streamsError = String(localized: "This channel has no streams.") }
            } catch {
                loadedStreams = false
                streamsError = error.localizedDescription
            }
            isLoading = false
        }
    }

    func loadMore() {
        let live = tab == .live
        guard let token = live ? streamsContinuation : continuation, !isLoading else { return }
        if live { streamsContinuation = nil } else { continuation = nil }
        isLoading = true
        Task {
            if let json = try? await YouTubeClient.shared.browseContinuation(token) {
                let page = InnerTubeParsing.videos(json)
                if live {
                    let known = Set(streams.map(\.id))
                    streams += page.items.filter { !known.contains($0.id) }.map(withChannel)
                    streamsContinuation = page.continuation
                } else {
                    let known = Set(videos.map(\.id))
                    videos += page.items.filter { !known.contains($0.id) }.map(withChannel)
                    continuation = page.continuation
                }
            }
            isLoading = false
        }
    }

    private func withChannel(_ video: Video) -> Video {
        var video = video
        video.channelId = video.channelId ?? channel.id
        video.channelName = video.channelName ?? channel.name
        return video
    }
}

struct ChannelView: View {
    let channel: Channel
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.permissions) private var permissions

    var body: some View {
        if permissions.allows(channelId: channel.id, subscribed: library.subscribedIds) {
            ChannelPage(channel: channel)
        } else {
            MessageView(systemImage: "lock.fill", title: "This channel isn't available in this profile")
        }
    }
}

private struct ChannelPage: View {
    @StateObject private var model: ChannelModel
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.permissions) private var permissions

    init(channel: Channel) {
        _model = StateObject(wrappedValue: ChannelModel(channel: channel))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 50) {
                HStack(spacing: 40) {
                    ChannelAvatar(channel: model.channel, size: 180)
                    VStack(alignment: .leading, spacing: 20) {
                        Text(model.channel.name.isEmpty ? model.channel.id : model.channel.name)
                            .font(.title2.weight(.bold))
                        subscribeButton
                    }
                    Spacer()
                }
                .padding(.horizontal, 10)

                if model.hasLiveTab && permissions.seesLive {
                    tabs
                }
                if !model.shown.isEmpty {
                    VideoGrid(videos: model.shown) { model.loadMore() }
                        .id(model.tab)
                } else if let error = model.shownError, !model.isLoading {
                    MessageView(systemImage: model.tab == .live ? "dot.radiowaves.left.and.right" : "wifi.exclamationmark",
                                title: model.tab == .live ? "No streams" : "This channel couldn't be loaded", message: error)
                }
                if model.isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                }
            }
            .padding(.vertical, 40)
        }
        .task { await model.load(library: library) }
    }

    /// Videos and Live, for channels that stream.
    private var tabs: some View {
        HStack(spacing: 30) {
            tabButton("Videos", systemImage: "play.rectangle", tab: .videos)
            tabButton("Live", systemImage: "dot.radiowaves.left.and.right", tab: .live)
        }
        .padding(.horizontal, 10)
    }

    private func tabButton(_ title: LocalizedStringKey, systemImage: String, tab: ChannelModel.Tab) -> some View {
        Button {
            model.select(tab)
        } label: {
            Label(title, systemImage: systemImage)
                .fontWeight(model.tab == tab ? .bold : .regular)
        }
        .tint(model.tab == tab ? .accentColor : nil)
        .buttonStyle(.bordered)
        .overlay(alignment: .bottom) {
            if model.tab == tab {
                Capsule().fill(Color.accentColor).frame(height: 5).padding(.horizontal, 30).offset(y: 14)
            }
        }
    }

    @ViewBuilder
    private var subscribeButton: some View {
        if !permissions.managesSubscriptions {
            EmptyView()
        } else if library.isSubscribed(model.channel.id) {
            Button {
                library.unsubscribe(model.channel.id)
            } label: {
                Label("Unsubscribe", systemImage: "person.crop.circle.badge.minus")
            }
        } else {
            Button {
                library.subscribe(model.channel)
            } label: {
                Label("Subscribe", systemImage: "person.crop.circle.badge.plus")
            }
        }
    }
}
