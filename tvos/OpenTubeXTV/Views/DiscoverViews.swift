import SwiftUI

/// Videos related to the ones watched last.
struct RecommendedView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var feed: FeedModel
    @StateObject private var model = RecommendationsModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Recommended for you").font(.title2.weight(.bold))
                        Text("Based on what you watched last").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        Task { await refresh() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .disabled(model.isLoading)
                }
                .padding(.horizontal, 10)
                if model.videos.isEmpty && model.isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(120)
                } else if model.videos.isEmpty && model.failed {
                    MessageView(systemImage: "wifi.exclamationmark", title: "Recommendations couldn't be loaded",
                                actionTitle: "Try again") { Task { await refresh() } }
                } else if model.videos.isEmpty && library.history.isEmpty && feed.videos.isEmpty {
                    MessageView(systemImage: "sparkles", title: "Nothing to recommend yet",
                                message: String(localized: "Watch a few videos, and videos like them appear here."))
                } else {
                    VideoGrid(videos: model.videos)
                }
            }
            .padding(.vertical, 40)
        }
        .task {
            if model.isStale { await refresh() }
        }
    }

    private func refresh() async {
        await model.refresh(history: library.history, feed: feed.videos)
    }
}

/// Videos started but not finished, most recent first.
struct ContinueWatchingView: View {
    @EnvironmentObject private var library: LibraryStore

    /// Started means more than a few seconds in: a video opened by mistake doesn't count.
    static func unfinished(_ history: [HistoryEntry]) -> [HistoryEntry] {
        history.filter { !$0.isFinished && $0.position >= 10 }
    }

    var body: some View {
        let entries = Self.unfinished(library.history)
        ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                Text("Continue watching").font(.title2.weight(.bold)).padding(.horizontal, 10)
                if entries.isEmpty {
                    MessageView(systemImage: "play.circle", title: "Nothing to continue",
                                message: String(localized: "Videos you stop before the end appear here, so you can finish them."))
                } else {
                    VideoGrid(videos: entries.map(\.video))
                }
            }
            .padding(.vertical, 40)
        }
    }
}
