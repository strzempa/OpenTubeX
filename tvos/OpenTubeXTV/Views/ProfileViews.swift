import SwiftUI

/// "Who's watching?", shown at launch and after the app was in the background.
struct ProfilePickerView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var server: LibraryServer
    @EnvironmentObject private var storage: StorageSync
    @ObservedObject var profiles: ProfileStore
    @State private var pinRequest: PinRequest?

    var body: some View {
        if profiles.profiles.isEmpty {
            MessageView(
                systemImage: storage.status == .syncing ? "arrow.triangle.2.circlepath" : "person.crop.circle.badge.plus",
                title: storage.status == .syncing ? "Loading profiles…" : "No profiles yet",
                message: server.address.map {
                    String(localized: "Open \($0) in a browser on your computer or phone to connect the network folder with your profiles, or to add a profile.")
                } ?? server.statusMessage,
                actionTitle: "Continue as guest",
                actionImage: "person.crop.circle",
                action: { app.enter(app.guestProfile) }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            picker
        }
    }

    private var picker: some View {
        VStack(spacing: 80) {
            Text("Who's watching?")
                .font(.largeTitle.weight(.bold))
            HStack(spacing: 70) {
                ForEach(profiles.profiles) { profile in
                    Button {
                        open(profile)
                    } label: {
                        VStack(spacing: 24) {
                            ProfileAvatar(profile: profile, size: 220)
                            Text(profile.name)
                                .font(.title3.weight(.semibold))
                            Label(profile.kind == .child ? "Child profile" : "Adult profile",
                                  systemImage: profile.kind == .child ? "figure.child" : "lock.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(30)
                    }
                    .buttonStyle(.card)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .fullScreenCover(item: $pinRequest) { request in
            PinEntryView(request: request, profiles: profiles) { pinRequest = nil }
        }
    }

    private func open(_ profile: Profile) {
        if profile.kind == .child {
            app.enter(profile)
        } else {
            pinRequest = PinRequest(profile: profile, mode: profiles.hasPin(profile.id) ? .unlock : .create)
        }
    }
}

/// A profile's picture from network storage, its emoji, or its initial.
struct ProfileAvatar: View {
    let profile: Profile
    var size: CGFloat = 120
    @EnvironmentObject private var storage: StorageSync

    var body: some View {
        ZStack {
            Circle().fill(profile.kind == .child
                          ? LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing)
                          : LinearGradient(colors: [.blue, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
            if let picture = storage.avatars[profile.id] {
                Image(uiImage: picture).resizable().scaledToFill()
            } else if let emoji = profile.avatar {
                Text(emoji).font(.system(size: size * 0.55))
            } else {
                Text(String(profile.name.first ?? "?").uppercased())
                    .font(.system(size: size * 0.45, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

struct PinRequest: Identifiable {
    enum Mode {
        /// Enter the existing PIN to open the profile.
        case unlock
        /// Choose a PIN before first use.
        case create
        /// Choose a new PIN from inside the profile.
        case change
    }

    let profile: Profile
    let mode: Mode
    var id: String { profile.id }
}

/// A number pad for adult PINs, operable with the Siri Remote.
struct PinEntryView: View {
    let request: PinRequest
    @ObservedObject var profiles: ProfileStore
    let onClose: () -> Void

    @EnvironmentObject private var app: AppModel
    @State private var digits = ""
    @State private var firstEntry: String?
    @State private var message: String?

    private let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "", "0", "⌫"]

    var body: some View {
        VStack(spacing: 50) {
            ProfileAvatar(profile: request.profile, size: 120)
            Text(title).font(.title2.weight(.bold))
            HStack(spacing: 28) {
                ForEach(0..<4, id: \.self) { index in
                    Circle()
                        .strokeBorder(.white.opacity(0.6), lineWidth: 3)
                        .background(Circle().fill(index < digits.count ? Color.white : .clear))
                        .frame(width: 34, height: 34)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(Text("\(digits.count) of 4 digits entered"))
            Text(message ?? " ")
                .foregroundStyle(.red)
                .font(.callout)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(150), spacing: 30), count: 3), spacing: 30) {
                ForEach(keys.indices, id: \.self) { index in
                    let key = keys[index]
                    if key.isEmpty {
                        Color.clear.frame(height: 100)
                    } else {
                        Button {
                            press(key)
                        } label: {
                            Group {
                                if key == "⌫" {
                                    Image(systemName: "delete.left").accessibilityLabel(Text("Delete"))
                                } else {
                                    Text(key)
                                }
                            }
                            .font(.title2.weight(.semibold).monospacedDigit())
                            .frame(width: 150, height: 100)
                        }
                        .disabled(isLocked)
                    }
                }
            }
            Button("Cancel", role: .cancel, action: onClose)
        }
        .padding(60)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
        .onAppear(perform: showLockMessage)
    }

    private var title: LocalizedStringKey {
        switch request.mode {
        case .unlock: return "Enter the PIN for \(request.profile.name)"
        case .create, .change: return firstEntry == nil ? "Choose a 4-digit PIN for \(request.profile.name)" : "Enter the new PIN again"
        }
    }

    private var isLocked: Bool {
        request.mode == .unlock && (profiles.lockedUntil.map { $0 > Date() } ?? false)
    }

    private func press(_ key: String) {
        if key == "⌫" {
            if !digits.isEmpty { digits.removeLast() }
            return
        }
        guard digits.count < 4 else { return }
        digits.append(key)
        if digits.count == 4 { submit() }
    }

    private func submit() {
        let pin = digits
        digits = ""
        switch request.mode {
        case .unlock:
            switch profiles.verify(pin, for: request.profile.id) {
            case .accepted:
                onClose()
                app.enter(request.profile)
            case .rejected(let left):
                message = String(localized: "Wrong PIN. \(left) attempts left.")
            case .locked:
                showLockMessage()
            }
        case .create, .change:
            guard let first = firstEntry else {
                firstEntry = pin
                message = nil
                return
            }
            if first == pin {
                profiles.setPin(pin, for: request.profile.id)
                onClose()
                if request.mode == .create { app.enter(request.profile) }
            } else {
                firstEntry = nil
                message = String(localized: "The PINs didn't match. Try again.")
            }
        }
    }

    private func showLockMessage() {
        guard request.mode == .unlock, let until = profiles.lockedUntil, until > Date() else { return }
        message = String(localized: "Too many wrong attempts. Try again \(Formatting.relative(until)).")
    }
}

/// The profile tab: who is watching, switching profiles and, for adults, changing the PIN.
struct ProfileTab: View {
    let profile: Profile
    @EnvironmentObject private var app: AppModel
    @State private var changingPin: PinRequest?
    @State private var autoplayNext = false
    @State private var watchedLast = true

    var body: some View {
        VStack(spacing: 40) {
            ProfileAvatar(profile: profile, size: 200)
            Text(profile.name).font(.title.weight(.bold))
            Text(profile.isGuest
                 ? "Without profiles, subscriptions and history are saved only on this Apple TV. To use your profiles, connect a network folder or add a profile on the management page in Settings."
                 : profile.kind == .child
                 ? "This profile shows only the channels an adult added to its subscriptions."
                 : "Adult profiles manage subscriptions and every profile on the management page in Settings.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 1000)
            HStack(spacing: 40) {
                Button {
                    app.switchProfile()
                } label: {
                    Label("Switch profile", systemImage: "person.2.circle")
                }
                if profile.kind == .adult, !profile.isGuest {
                    Button {
                        changingPin = PinRequest(profile: profile, mode: .change)
                    } label: {
                        Label("Change PIN", systemImage: "lock.rotation")
                    }
                }
            }
            // Children can't change it themselves; adults set it for them on the management page.
            if profile.kind == .adult {
                Toggle(isOn: $autoplayNext) {
                    Label("Autoplay the channel's next video", systemImage: "forward.end")
                }
                .frame(maxWidth: 900)
                .onAppear { autoplayNext = app.profile(profile.id)?.playsNextVideo ?? false }
                .onChange(of: autoplayNext) { _, value in app.setAutoplayNext(value, for: profile.id) }
                Toggle(isOn: $watchedLast) {
                    Label("Move watched videos to the end of Subscriptions", systemImage: "arrow.down.to.line")
                }
                .frame(maxWidth: 900)
                .onAppear { watchedLast = app.profile(profile.id)?.movesWatchedLast ?? true }
                .onChange(of: watchedLast) { _, value in
                    app.setWatchedLast(value, for: profile.id)
                    // Updates the current profile, which Subscriptions reads.
                    app.profilesChanged()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .fullScreenCover(item: $changingPin) { request in
            PinEntryView(request: request, profiles: app.profiles) { changingPin = nil }
        }
    }
}
