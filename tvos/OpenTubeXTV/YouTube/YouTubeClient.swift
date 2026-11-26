import Foundation

/// Anonymous access to YouTube: InnerTube for search, channel pages and streams, RSS for the subscription feed.
///
/// No account or cookies are sent. `SOCS=CAE` declines the EU consent prompt, as a signed-out browser
/// that rejected all cookies would.
actor YouTubeClient {
    static let shared = YouTubeClient()

    enum ClientError: LocalizedError {
        case http(Int)
        case unplayable(String)
        case noStreams
        case notAChannel

        var errorDescription: String? {
            switch self {
            case .http(let status): return String(localized: "YouTube returned an error (HTTP \(status)).")
            case .unplayable(let reason): return reason
            case .noStreams: return String(localized: "YouTube didn't return any streams this player can play.")
            case .notAChannel: return String(localized: "This link doesn't lead to a YouTube channel.")
            }
        }
    }

    enum SearchKind: String, CaseIterable, Identifiable {
        case videos, channels
        var id: String { rawValue }
        /// Search filter parameters, as YouTube's filter menu sends them.
        var params: String { self == .videos ? "EgIQAQ==" : "EgIQAg==" }
    }

    private struct ClientProfile {
        var name: String
        var nameId: String
        var version: String
        var userAgent: String
        var extra: [String: Any] = [:]
    }

    // Versions match the youtubei.js release the OpenTubeX app ships with.
    private static let web = ClientProfile(
        name: "WEB", nameId: "1", version: "2.20260623.01.00",
        userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36"
    )
    private static let ios = ClientProfile(
        name: "IOS", nameId: "5", version: "20.11.6",
        userAgent: "com.google.ios.youtube/20.11.6 (iPhone10,4; U; CPU iOS 16_7_7 like Mac OS X)",
        extra: ["deviceMake": "Apple", "deviceModel": "iPhone10,4", "osName": "iOS", "osVersion": "16.7.7.20H330"]
    )

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    private var language: String {
        Locale.current.language.languageCode?.identifier ?? "en"
    }

    private var region: String {
        Locale.current.region?.identifier ?? "US"
    }

    // MARK: InnerTube

    private func innerTube(_ endpoint: String, client: ClientProfile, body: [String: Any]) async throws -> [String: Any] {
        var context = client.extra
        context["clientName"] = client.name
        context["clientVersion"] = client.version
        context["hl"] = language
        context["gl"] = region
        var payload = body
        payload["context"] = ["client": context]

        var request = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/\(endpoint)?prettyPrint=false")!)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(client.nameId, forHTTPHeaderField: "X-Youtube-Client-Name")
        request.setValue(client.version, forHTTPHeaderField: "X-Youtube-Client-Version")
        request.setValue("SOCS=CAE", forHTTPHeaderField: "Cookie")
        request.httpShouldHandleCookies = false
        request.timeoutInterval = 20

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ClientError.http(http.statusCode)
        }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    func player(videoId: String) async throws -> InnerTubeParsing.PlayerInfo {
        let json = try await innerTube("player", client: Self.ios, body: [
            "videoId": videoId,
            "contentCheckOk": true,
            "racyCheckOk": true
        ])
        let info = InnerTubeParsing.player(json)
        if let error = info.playabilityError { throw ClientError.unplayable(error) }
        return info
    }

    /// A video's length in seconds from its player data, or nil for live streams.
    func videoLength(videoId: String) async throws -> Double? {
        let json = try await innerTube("player", client: Self.ios, body: ["videoId": videoId, "contentCheckOk": true, "racyCheckOk": true])
        return InnerTubeParsing.player(json).video.duration
    }

    func search(_ query: String, kind: SearchKind) async throws -> [String: Any] {
        try await innerTube("search", client: Self.web, body: ["query": query, "params": kind.params])
    }

    func searchContinuation(_ token: String) async throws -> [String: Any] {
        try await innerTube("search", client: Self.web, body: ["continuation": token])
    }

    /// The channel's Videos tab.
    func channelVideos(channelId: String) async throws -> [String: Any] {
        try await innerTube("browse", client: Self.web, body: ["browseId": channelId, "params": "EgZ2aWRlb3PyBgQKAjoA"])
    }

    /// Searches one channel's uploads.
    func searchChannel(_ channelId: String, query: String) async throws -> [String: Any] {
        try await innerTube("browse", client: Self.web, body: ["browseId": channelId, "params": "EgZzZWFyY2jyBgQKAloA", "query": query])
    }

    func browseContinuation(_ token: String) async throws -> [String: Any] {
        try await innerTube("browse", client: Self.web, body: ["continuation": token])
    }

    /// Looks up the channel ID behind an `@handle`, `/c/` or `/user/` link.
    func resolveChannel(_ url: URL) async throws -> Channel {
        let json = try await innerTube("navigation/resolve_url", client: Self.web, body: ["url": url.absoluteString])
        guard let browse = (json["endpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any],
              let id = browse["browseId"] as? String, SubscriptionImport.isChannelId(id) else {
            throw ClientError.notAChannel
        }
        // Fetch the name from the channel feed, which is light and doesn't need InnerTube.
        if let feed = try? await channelFeed(channelId: id), let channel = feed.channel {
            return channel
        }
        return Channel(id: id, name: url.lastPathComponent)
    }

    // MARK: RSS

    func channelFeed(channelId: String) async throws -> (channel: Channel?, videos: [Video]) {
        var request = URLRequest(url: URL(string: "https://www.youtube.com/feeds/videos.xml?channel_id=\(channelId)")!)
        request.httpShouldHandleCookies = false
        request.timeoutInterval = 20
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ClientError.http(http.statusCode)
        }
        return ChannelFeedParser.parse(data)
    }

    // MARK: Streams

    /// Downloads a byte range of a stream, used for its segment index.
    func bytes(_ url: URL, range: ClosedRange<Int>) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range")
        request.httpShouldHandleCookies = false
        request.timeoutInterval = 20
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ClientError.http(http.statusCode)
        }
        return data
    }
}
