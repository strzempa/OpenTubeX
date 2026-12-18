import SwiftUI

/// Opens the full-screen player from any screen.
@MainActor
final class PlaybackRouter: ObservableObject {
    @Published var playing: Video?
}

/// Child profiles get bigger tiles and text, fewer to a row, and a thick border on the focused one,
/// so a young child can see where they are and pick a video without reading much.
struct KidsLayoutKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var kidsLayout: Bool {
        get { self[KidsLayoutKey.self] }
        set { self[KidsLayoutKey.self] = newValue }
    }
}

/// A thick border around the focused card in the kids layout. Lives inside the card's label,
/// so it follows the card's lift when focused.
private struct FocusBorder: ViewModifier {
    @Environment(\.kidsLayout) private var kidsLayout
    @Environment(\.isFocused) private var isFocused
    var cornerRadius: CGFloat = 12

    func body(content: Content) -> some View {
        content.overlay {
            if kidsLayout && isFocused {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(.white, lineWidth: 10)
            }
        }
    }
}

struct VideoGrid: View {
    let videos: [Video]
    var onReachEnd: (() -> Void)? = nil
    /// Moves the focus to the first video once it shows, so the remote's select button plays it right away.
    var focusesFirstVideo = false
    @Environment(\.permissions) private var permissions
    @Environment(\.kidsLayout) private var kidsLayout
    @FocusState private var focusedVideo: String?
    @State private var focusedFirstVideo = false

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: kidsLayout ? 64 : 48, alignment: .top), count: kidsLayout ? 3 : 4)
    }

    /// Every list goes through here, so profiles that don't see Shorts or streams never get one.
    private var shown: [Video] {
        videos.filter { (permissions.seesShorts || $0.isShort != true) && (permissions.seesLive || !$0.isLive) }
    }

    var body: some View {
        let shown = shown
        LazyVGrid(columns: columns, alignment: .leading, spacing: kidsLayout ? 72 : 60) {
            ForEach(shown) { video in
                VideoCard(video: video)
                    .onAppear {
                        if video.id == shown.last?.id { onReachEnd?() }
                    }
                    .focused($focusedVideo, equals: video.id)
            }
        }
        .padding(.horizontal, 10)
        // Runs again when the first video changes, so a feed that loads after launch still gets the focus.
        .task(id: shown.first?.id) {
            var index = focusesFirstVideo ? 1 : 0
            #if DEBUG
            // `-focusVideo <index>` focuses another video at launch, for screenshots without the remote.
            index = max(index, UserDefaults.standard.integer(forKey: "focusVideo"))
            #endif
            guard index > 0, !focusedFirstVideo, shown.indices.contains(index - 1) else { return }
            // The tab bar takes the focus first; moving it before the grid is on screen does nothing.
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            focusedVideo = shown[index - 1].id
            focusedFirstVideo = true
        }
    }
}

struct VideoCard: View {
    let video: Video
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var router: PlaybackRouter
    @Environment(\.navigateToChannel) private var navigateToChannel
    @Environment(\.permissions) private var permissions
    @Environment(\.kidsLayout) private var kidsLayout
    @AppStorage(AppSettings.translatesYouTubeKey) private var translates = false
    @State private var originalTitle: String?

    private var title: String {
        translates ? video.title : originalTitle ?? video.title
    }

    var body: some View {
        let entry = library.historyEntry(for: video.id)
        Button {
            var video = entry.map { merged(video, with: $0.video) } ?? video
            video.title = title
            router.playing = video
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Thumbnail(video: video, progress: entry?.isFinished == true ? 1 : entry?.progress)
                VStack(alignment: .leading, spacing: kidsLayout ? 8 : 6) {
                    Text(title)
                        .font(kidsLayout ? .title3.weight(.bold) : .callout.weight(.semibold))
                        .lineLimit(2, reservesSpace: true)
                    Text(subtitle)
                        .font(kidsLayout ? .callout : .caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(kidsLayout ? 22 : 16)
            }
            .modifier(FocusBorder())
        }
        .buttonStyle(.card)
        // Channel feeds have the titles as uploaded; YouTube's other lists may have translated ones.
        .task(id: video.id) {
            guard !translates, video.published == nil || video.titleMayBeTranslated == true else { return }
            originalTitle = await OriginalTitles.shared.title(for: video.id)
        }
        .contextMenu {
            if let channelId = video.channelId, permissions.allows(channelId: channelId, subscribed: library.subscribedIds) {
                Button {
                    navigateToChannel(Channel(id: channelId, name: video.channelName ?? ""))
                } label: {
                    Label("Go to channel", systemImage: "person.crop.square")
                }
            }
            Button {
                var saved = entry.map { merged(video, with: $0.video) } ?? video
                saved.title = title
                library.toggleFavoriteVideo(saved)
            } label: {
                if library.isFavoriteVideo(video.id) {
                    Label("Remove from favorites", systemImage: "star.slash")
                } else {
                    Label("Add to favorites", systemImage: "star")
                }
            }
            if entry != nil {
                Button(role: .destructive) {
                    library.removeFromHistory(video.id)
                } label: {
                    Label("Remove from history", systemImage: "trash")
                }
            }
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let channel = video.channelName, !channel.isEmpty { parts.append(channel) }
        // Children recognize the channel; how long ago it came out means little to them.
        if kidsLayout { return parts.joined() }
        if let published = video.published {
            parts.append(Formatting.relative(published))
        } else if let text = video.publishedText {
            parts.append(text)
        }
        if parts.isEmpty, let views = video.viewCountText { parts.append(views) }
        return parts.joined(separator: " · ")
    }

    /// Fills in details the list item lacks from the history entry, such as the duration.
    private func merged(_ video: Video, with stored: Video) -> Video {
        var result = video
        result.duration = video.duration ?? stored.duration
        result.channelId = video.channelId ?? stored.channelId
        result.channelName = video.channelName ?? stored.channelName
        return result
    }
}

struct Thumbnail: View {
    let video: Video
    var progress: Double?
    @State private var useFallback = false
    /// Looked up when the list didn't include it, as the RSS feed doesn't.
    @State private var loadedDuration: Double?

    private var duration: Double? { video.duration ?? loadedDuration }

    var body: some View {
        Color.clear
        .aspectRatio(16 / 9, contentMode: .fit)
        .overlay {
            AsyncImage(url: useFallback ? video.fallbackThumbnail : video.thumbnail) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                case .failure:
                    Rectangle().fill(.quaternary)
                        .onAppear { if !useFallback { useFallback = true } }
                default:
                    Rectangle().fill(.quaternary)
                }
            }
        }
        .clipped()
        .overlay(alignment: .bottomTrailing) {
            if video.isLive {
                Badge(text: String(localized: "LIVE"), color: .red)
            } else if let duration {
                Badge(text: Formatting.duration(duration), color: .black.opacity(0.8))
            }
        }
        .task(id: video.id) {
            guard video.duration == nil, !video.isLive else { return }
            loadedDuration = await DurationStore.shared.duration(of: video.id)
        }
        .overlay(alignment: .bottom) {
            if let progress, progress > 0 {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(.white.opacity(0.35))
                        Rectangle().fill(.red).frame(width: geometry.size.width * progress)
                    }
                }
                .frame(height: 6)
                .accessibilityLabel(Text("Watched \(Int(progress * 100)) percent"))
            }
        }
    }
}

private struct Badge: View {
    let text: String
    let color: Color
    @Environment(\.kidsLayout) private var kidsLayout

    var body: some View {
        Text(text)
            .font((kidsLayout ? Font.callout : .caption2).weight(.bold).monospacedDigit())
            .padding(.horizontal, kidsLayout ? 12 : 8)
            .padding(.vertical, kidsLayout ? 5 : 3)
            .background(color, in: RoundedRectangle(cornerRadius: 6))
            .foregroundStyle(.white)
            .padding(10)
    }
}

struct ChannelAvatar: View {
    let channel: Channel
    var size: CGFloat = 160

    var body: some View {
        Group {
            if let thumbnail = channel.thumbnail {
                AsyncImage(url: thumbnail) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    initials
                }
            } else {
                initials
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private var initials: some View {
        ZStack {
            // A stable hue per channel: String.hashValue changes between launches.
            Circle().fill(Color(hue: Double(channel.id.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 360 }) / 360,
                                saturation: 0.45, brightness: 0.55))
            Text(String(channel.name.first ?? "?").uppercased())
                .font(.system(size: size * 0.42, weight: .bold))
                .foregroundStyle(.white)
        }
    }
}

struct ChannelCard: View {
    let channel: Channel
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.kidsLayout) private var kidsLayout

    /// How many channel cards fit in a row.
    static func columns(kidsLayout: Bool) -> Int { kidsLayout ? 4 : 6 }

    var body: some View {
        let isFavorite = library.isFavorite(channel.id)
        NavigationLink(value: channel) {
            VStack(spacing: 16) {
                ChannelAvatar(channel: channel, size: kidsLayout ? 220 : 160)
                    .overlay(alignment: .topTrailing) {
                        if isFavorite {
                            Image(systemName: "star.fill")
                                .font(.system(size: 26, weight: .bold))
                                .foregroundStyle(.yellow)
                                .padding(8)
                                .background(.black.opacity(0.6), in: Circle())
                                .accessibilityLabel(Text("Favorite"))
                        }
                    }
                Text(channel.name)
                    .font(kidsLayout ? .title3.weight(.semibold) : .callout)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.center)
            }
            .frame(width: kidsLayout ? 300 : 220)
            .padding(.vertical, 24)
            .padding(.horizontal, 12)
            .modifier(FocusBorder())
        }
        // The card style lifts and highlights the focused channel; the borderless style only does that for system images.
        .buttonStyle(.card)
        // Holding the select button on the remote opens this menu.
        .contextMenu {
            if library.isSubscribed(channel.id) {
                Button {
                    library.toggleFavorite(channel.id)
                } label: {
                    if isFavorite {
                        Label("Remove from favorites", systemImage: "star.slash")
                    } else {
                        Label("Add to favorites", systemImage: "star")
                    }
                }
            }
        }
    }
}

/// An empty or error state with an optional action.
struct MessageView: View {
    let systemImage: String
    let title: LocalizedStringKey
    var message: String? = nil
    var actionTitle: LocalizedStringKey? = nil
    var actionImage = "arrow.clockwise"
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: systemImage)
                .font(.system(size: 72))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(title).font(.title3)
            if let message {
                Text(message)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 1100)
            }
            if let actionTitle, let action {
                Button(action: action) {
                    Label(actionTitle, systemImage: actionImage)
                }
                .padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(80)
    }
}

// MARK: - Channel navigation from context menus

private struct NavigateToChannelKey: EnvironmentKey {
    static let defaultValue: (Channel) -> Void = { _ in }
}

extension EnvironmentValues {
    var navigateToChannel: (Channel) -> Void {
        get { self[NavigateToChannelKey.self] }
        set { self[NavigateToChannelKey.self] = newValue }
    }
}

/// A navigation stack whose video context menus can open channel pages.
struct ChannelNavigationStack<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            content()
                .navigationDestination(for: Channel.self) { channel in
                    ChannelView(channel: channel)
                }
        }
        .environment(\.navigateToChannel) { channel in path.append(channel) }
    }
}
