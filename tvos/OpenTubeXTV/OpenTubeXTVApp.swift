import SwiftUI

@main
struct OpenTubeXTVApp: App {
    @StateObject private var app = AppModel()
    @StateObject private var router = PlaybackRouter()
    @StateObject private var server = LibraryServer()
    @StateObject private var storage = StorageSync()
    @StateObject private var helper = VideoHelper.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Network storage keeps its SMB connection open, and the server often closes it while the app is in the
        // background. libsmb2 then writes to a closed socket, and the default SIGPIPE would end the app without
        // a crash report. Ignored, the write fails with EPIPE and the storage reconnects.
        signal(SIGPIPE, SIG_IGN)
        DiagnosticLog.shared.launched()
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            DiagnosticLog.shared.log("Memory warning")
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .environmentObject(router)
                .environmentObject(server)
                .environmentObject(storage)
                .environmentObject(helper)
                .task {
                    storage.attach(app)
                    server.start(app: app, storage: storage)
                    storage.sync()
                    await helper.check()
                }
                .onChange(of: scenePhase) { _, phase in
                    DiagnosticLog.shared.phase(Self.name(of: phase))
                    switch phase {
                    case .active:
                        server.start(app: app, storage: storage)
                        app.didBecomeActive()
                        storage.sync()
                    case .background:
                        router.playing = nil
                        app.didEnterBackground()
                        Task {
                            await storage.pushNow()
                            await storage.uploadLog()
                        }
                        server.stop()
                    default:
                        break
                    }
                }
        }
    }

    private static func name(of phase: ScenePhase) -> String {
        switch phase {
        case .active: "active"
        case .inactive: "inactive"
        case .background: "background"
        @unknown default: "unknown"
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        Group {
            if let profile = app.current {
                ProfileHome(profile: profile, library: app.library(for: profile.id), feed: app.feed(for: profile.id))
                    .id(profile.id)
            } else {
                ProfilePickerView(profiles: app.profiles)
            }
        }
        #if DEBUG
        // `-profile <name>` opens a profile at launch instead of the default one, for testing without the remote.
        .task {
            if let name = UserDefaults.standard.string(forKey: "profile"),
               let profile = app.profiles.profiles.first(where: { $0.name == name }), app.current != profile {
                app.enter(profile)
            }
        }
        #endif
    }
}

/// The tabs of one profile.
struct ProfileHome: View {
    let profile: Profile
    @ObservedObject var library: LibraryStore
    @ObservedObject var feed: FeedModel
    @EnvironmentObject private var router: PlaybackRouter
    #if DEBUG
    // `-tab settings` opens a tab at launch, for screenshots without the remote.
    @State private var tab = UserDefaults.standard.string(forKey: "tab") ?? "feed"
    #else
    @State private var tab = "feed"
    #endif

    var body: some View {
        // The profile comes first, where it's easy to find, but the app opens on Subscriptions.
        TabView(selection: $tab) {
            ProfileTab(profile: profile)
                .tabItem { Label(profile.name, systemImage: profile.kind == .child ? "figure.child.circle" : "person.crop.circle") }
                .tag("profile")
            ChannelNavigationStack { FeedView() }
                .tabItem { Label("Subscriptions", systemImage: "play.square.stack") }
                .tag("feed")
            // Children rewatch the same videos; adults get the tab once they save one.
            if profile.kind == .child || !library.favoriteVideos.isEmpty {
                ChannelNavigationStack { FavoriteVideosView() }
                    .tabItem { Label("Favorites", systemImage: "star") }
                    .tag("favorites")
            }
            // Recommendations reach outside the subscriptions, so only profiles that may watch anything get them.
            if profile.permissions.watchesAnyChannel {
                ChannelNavigationStack { RecommendedView() }
                    .tabItem { Label("Recommended", systemImage: "sparkles") }
                    .tag("recommended")
                ChannelNavigationStack { ContinueWatchingView() }
                    .tabItem { Label("Continue", systemImage: "play.circle") }
                    .tag("continue")
            }
            ChannelNavigationStack { SearchView(permissions: profile.permissions) }
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
                .tag("search")
            // The guest finds its channels through Search and Subscriptions, which keeps its tab bar short.
            if !profile.isGuest {
                ChannelNavigationStack { ChannelsView() }
                    .tabItem { Label("Channels", systemImage: "person.2") }
                    .tag("channels")
            }
            ChannelNavigationStack { HistoryView() }
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
                .tag("history")
            if profile.permissions.opensSettings {
                SettingsView(isGuest: profile.isGuest)
                    .tabItem { Label("Settings", systemImage: "gearshape") }
                    .tag("settings")
            }
        }
        .fullScreenCover(item: $router.playing) { video in
            PlayerView(video: video, library: library, permissions: profile.permissions, profileId: profile.id)
                // A new video, such as the channel's next one, gets a new player.
                .id(video.id)
        }
        .environmentObject(library)
        .environmentObject(feed)
        .environment(\.permissions, profile.permissions)
        .environment(\.kidsLayout, profile.kind == .child)
        #if DEBUG
        // `-autoplay <video ID>` opens the player at launch, for testing playback without the remote.
        .task {
            if let id = UserDefaults.standard.string(forKey: "autoplay"), !id.isEmpty, router.playing == nil {
                router.playing = Video(id: id, title: "")
            }
        }
        #endif
    }
}

private struct PermissionsKey: EnvironmentKey {
    static let defaultValue = Permissions(kind: .child)
}

extension EnvironmentValues {
    var permissions: Permissions {
        get { self[PermissionsKey.self] }
        set { self[PermissionsKey.self] = newValue }
    }
}
