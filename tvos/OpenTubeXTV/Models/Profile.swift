import CryptoKit
import Foundation

/// Someone who watches on this Apple TV. Each profile has its own subscriptions and history.
struct Profile: Codable, Hashable, Identifiable {
    enum Kind: String, Codable {
        /// Watches only channels an adult subscribed them to.
        case child
        /// Opens with a PIN and manages every profile.
        case adult
    }

    var id: String
    var name: String
    var kind: Kind
    /// An emoji shown when the network storage has no picture for the profile.
    var avatar: String?
    /// Whether the channel's next video starts when one ends; nil uses the default for the kind.
    var autoplayNext: Bool?
    /// Whether videos watched to the end move to the end of Subscriptions; nil uses the default, on.
    var watchedLast: Bool?

    var permissions: Permissions { Permissions(kind: kind) }

    /// On for children by default, so an episode leads to the next one without asking an adult for help.
    var playsNextVideo: Bool { autoplayNext ?? (kind == .child) }

    /// On by default, so what's left to watch comes first.
    var movesWatchedLast: Bool { watchedLast ?? true }
}

extension Profile {
    /// The ID of the guest profile, which can't be a profile's name: names can't start with a dot. So the guest
    /// never shares a library or a network folder with a profile.
    static let guestId = ".guest"

    /// The profile used while there are no profiles, for example on an Apple TV without network storage. It saves
    /// subscriptions and history only on this Apple TV, may watch anything and has no PIN.
    static func guest(autoplayNext: Bool? = nil, watchedLast: Bool? = nil) -> Profile {
        Profile(id: guestId, name: String(localized: "Guest"), kind: .adult, autoplayNext: autoplayNext, watchedLast: watchedLast)
    }

    var isGuest: Bool { id == Self.guestId }
}

struct Permissions: Equatable {
    /// Search all of YouTube, rather than only subscribed channels.
    var searchesAllOfYouTube: Bool
    /// Subscribe and unsubscribe in the app.
    var managesSubscriptions: Bool
    /// See the Settings tab with the address of the management page.
    var opensSettings: Bool
    /// Play videos and open channels outside the profile's subscriptions.
    var watchesAnyChannel: Bool
    /// See YouTube Shorts in lists. Off for children: Shorts are made for endless swiping.
    var seesShorts: Bool
    /// See and play streams on now. Off for children: YouTube serves streams on channels made for kids only to
    /// clients this app can't use for them, so they wouldn't play.
    var seesLive: Bool

    init(kind: Profile.Kind) {
        let adult = kind == .adult
        searchesAllOfYouTube = adult
        managesSubscriptions = adult
        opensSettings = adult
        watchesAnyChannel = adult
        seesShorts = adult
        seesLive = adult
    }

    /// Whether a video of the given channel may play for this profile.
    func allows(channelId: String?, subscribed: Set<String>) -> Bool {
        if watchesAnyChannel { return true }
        guard let channelId else { return false }
        return subscribed.contains(channelId)
    }
}

/// The profiles on this Apple TV and the PINs of adult profiles.
@MainActor
final class ProfileStore: ObservableObject {
    static let maximumFailedAttempts = 5
    static let lockoutDuration: TimeInterval = 5 * 60

    @Published private(set) var profiles: [Profile] = []
    /// Until when PIN entry is blocked after too many wrong attempts.
    @Published private(set) var lockedUntil: Date?

    private let defaults: UserDefaults
    private let profilesKey = "profiles.v1"
    private let pinsKey = "profilePins.v1"
    private var pins: [String: StoredPin]
    private var failedAttempts = 0
    private let now: () -> Date

    struct StoredPin: Codable, Equatable {
        var salt: String
        var hash: String
    }

    /// Salted PIN hashes, which network storage keeps with the profiles.
    var storedPins: [String: StoredPin] { pins }

    /// Takes over profiles and PINs from network storage.
    func replaceAll(profiles: [Profile], pins: [String: StoredPin]) {
        let ids = Set(profiles.map(\.id))
        let cleanPins = pins.filter { ids.contains($0.key) }
        guard profiles != self.profiles || cleanPins != self.pins else { return }
        self.profiles = profiles
        self.pins = cleanPins
        saveProfiles()
        savePins()
    }

    func setAvatar(_ avatar: String?, for id: String) {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        let value = avatar?.trimmingCharacters(in: .whitespacesAndNewlines)
        profiles[index].avatar = (value?.isEmpty ?? true) ? nil : String(value!.prefix(8))
        saveProfiles()
    }

    func setAutoplayNext(_ value: Bool?, for id: String) {
        guard let index = profiles.firstIndex(where: { $0.id == id }), profiles[index].autoplayNext != value else { return }
        profiles[index].autoplayNext = value
        saveProfiles()
    }

    func setWatchedLast(_ value: Bool?, for id: String) {
        guard let index = profiles.firstIndex(where: { $0.id == id }), profiles[index].watchedLast != value else { return }
        profiles[index].watchedLast = value
        saveProfiles()
    }

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
        pins = (defaults.data(forKey: pinsKey)).flatMap { try? JSONDecoder().decode([String: StoredPin].self, from: $0) } ?? [:]
        // No profiles are built in: they come from the folders on network storage or the management page.
        profiles = (defaults.data(forKey: profilesKey)).flatMap { try? JSONDecoder().decode([Profile].self, from: $0) } ?? []
    }

    func profile(_ id: String) -> Profile? {
        profiles.first { $0.id == id }
    }

    // MARK: Editing

    /// A profile's name doubles as its ID and its folder on network storage, so it must be a valid,
    /// unused folder name. Returns nil when it isn't.
    func validName(_ name: String, replacing id: String? = nil) -> String? {
        let cleaned = String(name.unicodeScalars.filter { !"/\\:*?\"<>|".unicodeScalars.contains($0) && !CharacterSet.controlCharacters.contains($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let result = String(cleaned.prefix(30))
        guard !result.isEmpty, !result.hasPrefix("."),
              !profiles.contains(where: { $0.id != id && $0.id.caseInsensitiveCompare(result) == .orderedSame }) else { return nil }
        return result
    }

    @discardableResult
    func add(name: String, kind: Profile.Kind) -> Profile? {
        guard let name = validName(name) else { return nil }
        let profile = Profile(id: name, name: name, kind: kind)
        profiles.append(profile)
        saveProfiles()
        return profile
    }

    /// Renames a profile. Its ID changes with its name; `AppModel.renameProfile` moves its data along.
    func rename(_ id: String, to name: String) {
        guard let index = profiles.firstIndex(where: { $0.id == id }), let name = validName(name, replacing: id) else { return }
        profiles[index].id = name
        profiles[index].name = name
        if let pin = pins.removeValue(forKey: id) { pins[name] = pin }
        saveProfiles()
        savePins()
    }

    func remove(_ id: String) {
        profiles.removeAll { $0.id == id }
        pins[id] = nil
        saveProfiles()
        savePins()
    }

    // MARK: PIN

    func hasPin(_ profileId: String) -> Bool { pins[profileId] != nil }

    /// Whether any adult profile has a PIN, which then also protects the management page.
    var isProtected: Bool { profiles.contains { $0.kind == .adult && hasPin($0.id) } }

    static func isValidPin(_ pin: String) -> Bool {
        pin.count == 4 && pin.allSatisfy { $0.isASCII && $0.isNumber }
    }

    func setPin(_ pin: String, for profileId: String) {
        guard Self.isValidPin(pin), profile(profileId)?.kind == .adult else { return }
        let salt = UUID().uuidString
        pins[profileId] = StoredPin(salt: salt, hash: Self.hash(pin, salt: salt))
        savePins()
    }

    enum Verification: Equatable {
        case accepted
        case rejected(attemptsLeft: Int)
        case locked(until: Date)
    }

    /// Checks a profile's PIN. Wrong attempts count across profiles and the management page.
    func verify(_ pin: String, for profileId: String) -> Verification {
        if let lockedUntil, lockedUntil > now() { return .locked(until: lockedUntil) }
        lockedUntil = nil
        if let stored = pins[profileId], Self.hash(pin, salt: stored.salt) == stored.hash {
            failedAttempts = 0
            return .accepted
        }
        return registerFailure()
    }

    /// Checks a PIN against every adult profile, for the management page.
    func verifyAnyAdult(_ pin: String) -> Verification {
        if let lockedUntil, lockedUntil > now() { return .locked(until: lockedUntil) }
        lockedUntil = nil
        for profile in profiles where profile.kind == .adult {
            if let stored = pins[profile.id], Self.hash(pin, salt: stored.salt) == stored.hash {
                failedAttempts = 0
                return .accepted
            }
        }
        return registerFailure()
    }

    private func registerFailure() -> Verification {
        failedAttempts += 1
        if failedAttempts >= Self.maximumFailedAttempts {
            failedAttempts = 0
            let until = now().addingTimeInterval(Self.lockoutDuration)
            lockedUntil = until
            return .locked(until: until)
        }
        return .rejected(attemptsLeft: Self.maximumFailedAttempts - failedAttempts)
    }

    private static func hash(_ pin: String, salt: String) -> String {
        SHA256.hash(data: Data((salt + pin).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Storage

    private func saveProfiles() {
        if let data = try? JSONEncoder().encode(profiles) { defaults.set(data, forKey: profilesKey) }
    }

    private func savePins() {
        if let data = try? JSONEncoder().encode(pins) { defaults.set(data, forKey: pinsKey) }
    }
}
