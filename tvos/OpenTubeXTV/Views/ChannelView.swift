import SwiftUI

@MainActor
final class ChannelModel: ObservableObject {
    @Published private(set) var channel: Channel
    @Published private(set) var videos: [Video] = []
    @Published private(set) var isLoading = false
    @Published private(set) var error: String?

    private var continuation: String?

    init(channel: Channel) {
        self.channel = channel
    }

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

    func loadMore() {
        guard let token = continuation, !isLoading else { return }
        continuation = nil
        isLoading = true
        Task {
            if let json = try? await YouTubeClient.shared.browseContinuation(token) {
                let page = InnerTubeParsing.videos(json)
                let known = Set(videos.map(\.id))
                videos += page.items.filter { !known.contains($0.id) }.map(withChannel)
                continuation = page.continuation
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

                if !model.videos.isEmpty {
                    VideoGrid(videos: model.videos) { model.loadMore() }
                } else if let error = model.error {
                    MessageView(systemImage: "wifi.exclamationmark", title: "This channel couldn't be loaded", message: error)
                }
                if model.isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                }
            }
            .padding(.vertical, 40)
        }
        .task { await model.load(library: library) }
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
