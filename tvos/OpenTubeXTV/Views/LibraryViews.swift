import CoreImage.CIFilterBuiltins
import SwiftUI

struct ChannelsView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var server: LibraryServer
    @Environment(\.permissions) private var permissions
    @Environment(\.kidsLayout) private var kidsLayout
    @FocusState private var focusedChannel: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                Text("Channels").font(.title2.weight(.bold)).padding(.horizontal, 10)
                #if DEBUG
                // `-focusChannel <index>` focuses a card of the All channels section at launch, for screenshots without the remote.
                Color.clear.frame(height: 0).task {
                    // `-favoriteChannels <n>` marks the first n channels as favorites.
                    for channel in library.subscriptions.prefix(UserDefaults.standard.integer(forKey: "favoriteChannels"))
                    where !library.isFavorite(channel.id) {
                        library.toggleFavorite(channel.id)
                    }
                    let index = UserDefaults.standard.integer(forKey: "focusChannel")
                    if index > 0, library.subscriptions.indices.contains(index - 1) {
                        try? await Task.sleep(for: .seconds(1))
                        focusedChannel = "all:" + library.subscriptions[index - 1].id
                    }
                }
                #endif
                if library.subscriptions.isEmpty {
                    MessageView(systemImage: "person.2", title: "No subscriptions yet",
                                message: permissions.managesSubscriptions
                                    ? server.address.map { String(localized: "Import them at \($0).") }
                                    : String(localized: "Ask an adult to add channels to this profile."))
                } else {
                    let favorites = library.favoriteChannels
                    if !favorites.isEmpty {
                        section("Favorites", systemImage: "star.fill", channels: favorites, focusPrefix: "favorite:")
                    }
                    section("All channels", systemImage: nil,
                            channels: library.subscriptions, focusPrefix: "all:")
                    if favorites.isEmpty {
                        Label("Hold a channel to add it to Favorites.", systemImage: "star")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                    }
                }
            }
            .padding(.vertical, 40)
        }
    }

    /// A channel can show in both sections, so focus values carry the section.
    private func section(_ title: LocalizedStringKey, systemImage: String?, channels: [Channel], focusPrefix: String) -> some View {
        VStack(alignment: .leading, spacing: 20) {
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
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: ChannelCard.columns(kidsLayout: kidsLayout)), spacing: 30) {
                ForEach(channels) { channel in
                    ChannelCard(channel: channel)
                        .focused($focusedChannel, equals: focusPrefix + channel.id)
                }
            }
        }
    }
}

/// Videos the profile saved by holding a card, newest first.
struct FavoriteVideosView: View {
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                Text("Favorites").font(.title2.weight(.bold)).padding(.horizontal, 10)
                if library.favoriteVideos.isEmpty {
                    MessageView(systemImage: "star", title: "No favorite videos yet",
                                message: String(localized: "Hold a video to add it to Favorites."))
                } else {
                    VideoGrid(videos: library.favoriteVideos.reversed())
                }
            }
            .padding(.vertical, 40)
        }
    }
}

struct HistoryView: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var confirmingClear = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                HStack {
                    Text("History").font(.title2.weight(.bold))
                    Spacer()
                    if !library.history.isEmpty {
                        Button(role: .destructive) {
                            confirmingClear = true
                        } label: {
                            Label("Clear history", systemImage: "trash")
                        }
                    }
                }
                .padding(.horizontal, 10)
                if library.history.isEmpty {
                    MessageView(systemImage: "clock.arrow.circlepath", title: "Nothing watched yet",
                                message: String(localized: "Videos you play appear here, so you can continue where you left off."))
                } else {
                    VideoGrid(videos: library.history.map(\.video))
                }
            }
            .padding(.vertical, 40)
        }
        .confirmationDialog("Clear the whole watch history?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Clear history", role: .destructive) { library.clearHistory() }
        }
    }
}

struct SettingsView: View {
    /// Whether the guest is watching. Without profiles there is no management page PIN to protect the network
    /// storage address, and the guest may need to change it, so its Settings can.
    var isGuest = false
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var server: LibraryServer
    @EnvironmentObject private var storage: StorageSync
    @EnvironmentObject private var helper: VideoHelper
    @AppStorage(PlayerView.closeWhenFinishedKey) private var closeWhenFinished = true
    @AppStorage(AppSettings.translatesYouTubeKey) private var translatesYouTube = false
    @State private var editingLocation = false
    @State private var locationText = ""
    @State private var locationError: String?

    private var storageStatus: String {
        switch storage.status {
        case .off: return String(localized: "Off: profiles and subscriptions stay on this Apple TV")
        case .syncing: return String(localized: "Syncing…")
        case .synced(let date): return String(localized: "Synced \(Formatting.relative(date))")
        case .failed: return String(localized: "Unavailable: using this Apple TV's copy")
        }
    }

    private var helperStatus: String {
        switch helper.status {
        case .off: return String(localized: "Off: videos made for kids stop after about a minute")
        case .checking: return String(localized: "Testing…")
        case .working(let date): return String(localized: "Working, tested \(Formatting.relative(date))")
        case .failed(let message): return String(localized: "Not working: \(message)")
        }
    }

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 80) {
                VStack(alignment: .leading, spacing: 30) {
                    Text("Manage subscriptions").font(.title2.weight(.bold))
                    Text("Open this address in a browser on a computer or phone on the same network. There you can import subscriptions from YouTube, OpenTubeX, FreeTube or NewPipe, add channels by link and remove them.")
                        .foregroundStyle(.secondary)
                    if let address = server.address {
                        Text(address)
                            .font(.system(size: 52, weight: .semibold, design: .monospaced))
                    } else {
                        Text(server.statusMessage)
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    Divider()
                    LabeledContent("Subscriptions", value: "\(library.subscriptions.count)")
                    LabeledContent("Videos in history", value: "\(library.history.count)")
                    LabeledContent("Network storage", value: storage.location.map { "\($0.description) · \(storageStatus)" } ?? storageStatus)
                    if isGuest {
                        Button {
                            locationText = storage.location?.description ?? ""
                            editingLocation = true
                        } label: {
                            Label("Change network storage address", systemImage: "externaldrive.connected.to.line.below")
                        }
                        if let locationError {
                            Text(locationError)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                    LabeledContent("Video helper", value: helper.configuration == nil ? helperStatus : "\(helper.address) · \(helperStatus)")
                    Divider()
                    Text("Playback").font(.headline)
                    Toggle(isOn: $closeWhenFinished) {
                        Label("Close the video when it ends", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                    Text("Applies to every profile on this Apple TV. When off, the player stays on the last frame.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle(isOn: $translatesYouTube) {
                        Label("Translate titles and audio", systemImage: "character.bubble")
                    }
                    Text("Applies to every profile on this Apple TV. When on, YouTube shows titles in the Apple TV's language and plays AI-dubbed voices where it has them. When off, videos keep the titles and voices they were uploaded with.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Nothing is sent to Google with an account: OpenTubeX loads videos anonymously, and your subscriptions and history stay on this Apple TV.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: 1000, alignment: .leading)

                if let address = server.address, let code = qrCode(for: address) {
                    Image(uiImage: code)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 420, height: 420)
                        .padding(24)
                        .background(.white, in: RoundedRectangle(cornerRadius: 24))
                        .accessibilityLabel(Text("QR code for \(address)"))
                }
            }
            .padding(60)
        }
        .alert("Network storage", isPresented: $editingLocation) {
            TextField("smb://server/share/folder", text: $locationText)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Save") {
                // Profiles found in the folder replace the guest once the sync finishes.
                locationError = storage.setLocation(locationText)
                    ? nil
                    : String(localized: "That isn't the smb:// address of a shared folder.")
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The shared folder with your profiles, for example smb://nas.local/share/OpenTubeX. Leave it empty to turn network storage off.")
        }
    }

    private func qrCode(for text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}
