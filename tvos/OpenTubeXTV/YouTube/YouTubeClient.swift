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
        case helperRefused(Int)
        case helperStreamCutOff

        var errorDescription: String? {
            switch self {
            case .helperRefused(401): return String(localized: "The video helper refused the key.")
            case .helperRefused(let status): return String(localized: "The video helper returned an error (HTTP \(status)).")
            case .helperStreamCutOff: return String(localized: "YouTube stops the helper's streams after the first minute.")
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
    /// Streams for playback. Without a proof-of-origin token, the IOS client's stream URLs serve only about the
    /// first minute of each stream, so playback stalled there. The visionOS client's URLs serve whole files, but
    /// it answers only requests with a visitor ID and refuses videos made for kids, which fall back to IOS.
    private static let visionOS = ClientProfile(
        name: "VISIONOS", nameId: "101", version: "1.02",
        userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
        extra: ["deviceMake": "Apple", "deviceModel": "RealityDevice17,1", "osName": "visionOS", "osVersion": "26.5.23O471"]
    )

    /// Where the video helper is, see `VideoHelper`.
    struct HelperConfiguration: Sendable, Equatable {
        var endpoint: URL
        var key: String
    }

    private let session: URLSession
    private var helper: HelperConfiguration?
    /// An anonymous visitor ID, like the one a signed-out browser gets on its first visit. Kept for this launch only.
    private var visitorData: String?

    init(session: URLSession = .shared, helper: HelperConfiguration? = VideoHelper.stored(in: .standard)) {
        self.session = session
        self.helper = helper
    }

    private var language: String {
        Locale.current.language.languageCode?.identifier ?? "en"
    }

    private var region: String {
        Locale.current.region?.identifier ?? "US"
    }

    // MARK: InnerTube

    private func innerTube(_ endpoint: String, client: ClientProfile, body: [String: Any],
                           visitorData: String? = nil, language: String? = nil) async throws -> [String: Any] {
        var context = client.extra
        context["clientName"] = client.name
        context["clientVersion"] = client.version
        context["hl"] = language ?? self.language
        context["gl"] = region
        if let visitorData { context["visitorData"] = visitorData }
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
        if let visitorData { request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        request.httpShouldHandleCookies = false
        request.timeoutInterval = 20

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ClientError.http(http.statusCode)
        }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    func player(videoId: String) async throws -> InnerTubeParsing.PlayerInfo {
        if helper != nil, let info = try? await helperPlayer(videoId: videoId), Self.isPlayable(info) {
            return info
        }
        let body: [String: Any] = ["videoId": videoId, "contentCheckOk": true, "racyCheckOk": true]
        if let visitorData = try? await visitor(),
           let json = try? await innerTube("player", client: Self.visionOS, body: body, visitorData: visitorData) {
            let info = InnerTubeParsing.player(json)
            if Self.isPlayable(info) { return info }
        }
        let info = InnerTubeParsing.player(try await innerTube("player", client: Self.ios, body: body))
        if let error = info.playabilityError { throw ClientError.unplayable(error) }
        return info
    }

    /// Whether the player data has streams this player can use. A stream on now plays only from YouTube's HLS
    /// manifest, which not every client returns, so the next client is asked when it's missing.
    private static func isPlayable(_ info: InnerTubeParsing.PlayerInfo) -> Bool {
        guard info.playabilityError == nil else { return false }
        if info.video.isLive { return info.hlsManifest != nil }
        return !info.formats.isEmpty || info.hlsManifest != nil
    }

    // MARK: Video helper

    func useHelper(_ configuration: HelperConfiguration?) {
        helper = configuration
    }

    /// Player data from the video helper, with stream URLs that carry a proof-of-origin token.
    private func helperPlayer(videoId: String) async throws -> InnerTubeParsing.PlayerInfo {
        guard let helper else { throw ClientError.noStreams }
        var request = URLRequest(url: helper.endpoint.appendingPathComponent("youtubei/v1/player"))
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: ["videoId": videoId])
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(helper.key)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 30
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ClientError.helperRefused(http.statusCode)
        }
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        return InnerTubeParsing.player(json)
    }

    /// Checks that the helper answers and that the video and audio streams the player would pick play past
    /// the first minute.
    func checkHelper(videoId: String) async throws {
        let info = try await helperPlayer(videoId: videoId)
        if let error = info.playabilityError { throw ClientError.unplayable(error) }
        let video = info.formats.filter { $0.isVideo && $0.mimeType == "video/mp4" && $0.codecs.hasPrefix("avc1") }
        let audio = info.formats.filter { $0.isAudio && $0.mimeType == "audio/mp4" && $0.codecs.hasPrefix("mp4a") }
        guard let firstVideo = video.min(by: { $0.bitrate < $1.bitrate }), let firstAudio = audio.max(by: { $0.bitrate < $1.bitrate }) else {
            throw ClientError.noStreams
        }
        for format in [firstVideo, firstAudio] {
            guard let length = format.contentLength, length > 100_000 else { throw ClientError.noStreams }
            let start = length * 3 / 5
            do {
                _ = try await bytes(format.url, range: start...start + 1023)
            } catch ClientError.http(let status) where status == 403 {
                #if DEBUG
                print("[helper] \(format.isAudio ? "audio" : "video") \(format.itag) cut off: \(format.url.query ?? "")".prefix(400))
                #endif
                throw ClientError.helperStreamCutOff
            }
        }
    }

    private func visitor() async throws -> String {
        if let visitorData { return visitorData }
        let json = try await innerTube("visitor_id", client: Self.web, body: [:])
        guard let id = (json["responseContext"] as? [String: Any])?["visitorData"] as? String, !id.isEmpty else {
            throw ClientError.noStreams
        }
        visitorData = id
        return id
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

    /// Videos YouTube suggests next to a video on its watch page.
    func related(videoId: String) async throws -> [Video] {
        let json = try await innerTube("next", client: Self.web, body: ["videoId": videoId])
        return InnerTubeParsing.videos(json).items.filter { $0.id != videoId }
    }

    /// The channel's Videos tab.
    func channelVideos(channelId: String) async throws -> [String: Any] {
        try await innerTube("browse", client: Self.web, body: ["browseId": channelId, "params": "EgZ2aWRlb3PyBgQKAjoA"])
    }

    /// The channel's Live tab: streams on now first, then past ones. A channel without one answers with its
    /// home tab, which `InnerTubeParsing.selectedChannelTab` tells apart.
    func channelStreams(channelId: String) async throws -> [String: Any] {
        try await innerTube("browse", client: Self.web, body: ["browseId": channelId, "params": "EgdzdHJlYW1z8gYECgJ6AA=="])
    }

    /// The newest uploads from the channel's Videos tab, for when its feed can't be read. The tab only says how
    /// long ago each video came out, so it's requested in English, where that text can be read as a date.
    /// Titles may then be translated, and the cards fetch the uploaded ones.
    func channelUploads(channelId: String) async throws -> (channel: Channel?, videos: [Video]) {
        #if DEBUG
        // `-feed.failPages YES` fails the channel pages too, for testing the feed when nothing loads.
        if UserDefaults.standard.bool(forKey: "feed.failPages") { throw ClientError.http(500) }
        #endif
        let json = try await innerTube("browse", client: Self.web,
                                       body: ["browseId": channelId, "params": "EgZ2aWRlb3PyBgQKAjoA"], language: "en")
        let channel = InnerTubeParsing.channelMetadata(json)
        let now = Date()
        let videos = InnerTubeParsing.videos(json).items.map { item in
            var video = item
            video.channelId = video.channelId ?? channelId
            video.channelName = video.channelName ?? channel?.name
            video.published = video.publishedText.flatMap { InnerTubeParsing.approximateDate($0, now: now) }
            video.publishedText = nil
            video.titleMayBeTranslated = true
            return video
        }
        return (channel, videos)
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
        #if DEBUG
        // `-feed.fail YES` answers like a feed that's down, for testing the fallback to channel pages.
        if UserDefaults.standard.bool(forKey: "feed.fail") { throw ClientError.http(404) }
        #endif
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
