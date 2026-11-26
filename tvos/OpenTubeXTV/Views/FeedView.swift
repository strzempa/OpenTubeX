import SwiftUI

struct FeedView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var feed: FeedModel
    @EnvironmentObject private var server: LibraryServer
    @Environment(\.permissions) private var permissions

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
                } else if feed.videos.isEmpty {
                    MessageView(systemImage: "wifi.exclamationmark", title: "The feed couldn't be loaded",
                                actionTitle: "Try again") { feed.refresh(library) }
                } else {
                    VideoGrid(videos: feed.videos)
                }
            }
            .padding(.vertical, 40)
        }
        .task {
            if feed.isStale { feed.refresh(library) }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 30) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Subscriptions").font(.title2.weight(.bold))
                Text(status).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if !library.subscriptions.isEmpty {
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

    private var status: String {
        if feed.isRefreshing { return String(localized: "Refreshing \(library.subscriptions.count) channels…") }
        var parts = [String(localized: "\(library.subscriptions.count) channels")]
        if let updated = feed.lastUpdated {
            parts.append(String(localized: "updated \(Formatting.relative(updated))"))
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
