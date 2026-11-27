import Foundation

/// The OpenTubeX video helper: Invidious companion on the home network, for example as a Home Assistant add-on.
///
/// Without a proof-of-origin token, YouTube serves the clients this app can use only about the first minute
/// of each stream, and refuses videos made for kids to the clients that don't need one. The helper runs
/// YouTube's BotGuard to mint tokens, which tvOS can't do without a web view, and returns player data whose
/// stream URLs play to the end.
@MainActor
final class VideoHelper: ObservableObject {
    static let shared = VideoHelper()

    enum Status: Equatable {
        case off
        case checking
        case working(Date)
        case failed(String)
    }

    /// A video that plays everywhere, used to check that streams play past their first minute.
    static let checkVideoId = "aqz-KE-bpKQ"

    @Published private(set) var status: Status = .off
    private(set) var configuration: YouTubeClient.HelperConfiguration?

    private let defaults: UserDefaults
    nonisolated private static let addressKey = "videoHelper.address"
    nonisolated private static let secretKey = "videoHelper.key"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        configuration = Self.stored(in: defaults)
    }

    /// The saved helper, read by `YouTubeClient` at launch so the first video can use it.
    nonisolated static func stored(in defaults: UserDefaults) -> YouTubeClient.HelperConfiguration? {
        guard let address = defaults.string(forKey: addressKey), let key = defaults.string(forKey: secretKey) else { return nil }
        return configuration(address: address, key: key)
    }

    var address: String { configuration?.endpoint.absoluteString ?? "" }

    /// Saves the helper's address and key; an empty address turns the helper off, an empty key keeps the saved one.
    /// Returns false for an address or key the helper can't have.
    func configure(address: String, key: String) async -> Bool {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if address.isEmpty {
            defaults.removeObject(forKey: Self.addressKey)
            defaults.removeObject(forKey: Self.secretKey)
            configuration = nil
            status = .off
            await YouTubeClient.shared.useHelper(nil)
            return true
        }
        let key = key.isEmpty ? (defaults.string(forKey: Self.secretKey) ?? "") : key
        guard let configuration = Self.configuration(address: address, key: key) else { return false }
        defaults.set(configuration.endpoint.absoluteString, forKey: Self.addressKey)
        defaults.set(key, forKey: Self.secretKey)
        self.configuration = configuration
        await YouTubeClient.shared.useHelper(configuration)
        await check()
        return true
    }

    /// Asks the helper for a video and reads a part of its stream beyond the first minute.
    func check() async {
        guard configuration != nil else { status = .off; return }
        status = .checking
        do {
            var videoId = Self.checkVideoId
            #if DEBUG
            // `-helperCheckVideo <video ID>` tests the helper with another video.
            videoId = UserDefaults.standard.string(forKey: "helperCheckVideo") ?? videoId
            #endif
            try await YouTubeClient.shared.checkHelper(videoId: videoId)
            status = .working(Date())
        } catch {
            DiagnosticLog.shared.log("Video helper check failed: \(error)")
            status = .failed(error.localizedDescription)
        }
    }

    /// Invidious companion serves its API under `/companion` unless configured otherwise.
    nonisolated static func configuration(address: String, key: String) -> YouTubeClient.HelperConfiguration? {
        let text = address.contains("://") ? address : "http://" + address
        guard var components = URLComponents(string: text), ["http", "https"].contains(components.scheme),
              components.host?.isEmpty == false, key.count == 16, key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
            return nil
        }
        if components.path.isEmpty || components.path == "/" { components.path = "/companion" }
        while components.path.hasSuffix("/") { components.path.removeLast() }
        components.query = nil
        components.fragment = nil
        guard let endpoint = components.url else { return nil }
        return YouTubeClient.HelperConfiguration(endpoint: endpoint, key: key)
    }
}
