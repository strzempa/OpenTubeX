import Foundation

/// Turns InnerTube JSON into app models. Kept free of networking so tests can feed it saved responses.
enum InnerTubeParsing {
    typealias JSON = [String: Any]

    // MARK: Player

    struct StreamFormat: Equatable {
        var itag: Int
        var url: URL
        var mimeType: String
        var codecs: String
        var bitrate: Int
        var width: Int?
        var height: Int?
        var fps: Int?
        var qualityLabel: String?
        var initRange: ClosedRange<Int>
        var indexRange: ClosedRange<Int>
        var contentLength: Int?
        var isDefaultAudio: Bool
        var isDrc: Bool
        /// What the audio track is, from the `acont` tag in the stream URL: "original", "dubbed", "dubbed-auto"
        /// or "descriptive". Nil for videos with a single track.
        var audioContent: String? = nil

        /// The track the video was uploaded with, rather than a dub in another language.
        var isOriginalAudio: Bool { audioContent == "original" }

        var isVideo: Bool { mimeType.hasPrefix("video/") }
        var isAudio: Bool { mimeType.hasPrefix("audio/") }
    }

    struct PlayerInfo {
        var video: Video
        var description: String
        var formats: [StreamFormat]
        /// HLS manifest YouTube offers for live streams.
        var hlsManifest: URL?
        var playabilityError: String?
    }

    static func player(_ json: JSON) -> PlayerInfo {
        let details = json["videoDetails"] as? JSON ?? [:]
        let status = json["playabilityStatus"] as? JSON ?? [:]
        let streaming = json["streamingData"] as? JSON ?? [:]
        let video = Video(
            id: details["videoId"] as? String ?? "",
            title: details["title"] as? String ?? "",
            channelId: details["channelId"] as? String,
            channelName: details["author"] as? String,
            viewCountText: (details["viewCount"] as? String).flatMap(Int.init).map(formatViews),
            duration: (details["lengthSeconds"] as? String).flatMap(Double.init).flatMap { $0 > 0 ? $0 : nil },
            isLive: details["isLive"] as? Bool ?? false
        )
        let formats = (streaming["adaptiveFormats"] as? [JSON] ?? []).compactMap(streamFormat)
        let error: String?
        if (status["status"] as? String ?? "OK") == "OK" {
            error = nil
        } else {
            error = status["reason"] as? String ?? (status["status"] as? String)
        }
        return PlayerInfo(
            video: video,
            description: details["shortDescription"] as? String ?? "",
            formats: formats,
            hlsManifest: (streaming["hlsManifestUrl"] as? String).flatMap(URL.init(string:)),
            playabilityError: error
        )
    }

    private static func streamFormat(_ json: JSON) -> StreamFormat? {
        guard let itag = json["itag"] as? Int,
              let urlString = json["url"] as? String, let url = URL(string: urlString),
              let mime = json["mimeType"] as? String,
              let initRange = byteRange(json["initRange"]),
              let indexRange = byteRange(json["indexRange"]) else { return nil }
        let parts = mime.components(separatedBy: ";")
        let codecs = parts.dropFirst().first
            .map { $0.replacingOccurrences(of: "codecs=", with: "").trimmingCharacters(in: CharacterSet(charactersIn: " \"")) } ?? ""
        let audioTrack = json["audioTrack"] as? JSON
        return StreamFormat(
            itag: itag,
            url: url,
            mimeType: parts[0].trimmingCharacters(in: .whitespaces),
            codecs: codecs,
            bitrate: json["bitrate"] as? Int ?? 0,
            width: json["width"] as? Int,
            height: json["height"] as? Int,
            fps: json["fps"] as? Int,
            qualityLabel: json["qualityLabel"] as? String,
            initRange: initRange,
            indexRange: indexRange,
            contentLength: (json["contentLength"] as? String).flatMap(Int.init),
            isDefaultAudio: audioTrack?["audioIsDefault"] as? Bool ?? true,
            isDrc: json["isDrc"] as? Bool ?? false,
            audioContent: audioContent(of: url)
        )
    }

    /// Reads `acont` from the `xtags` parameter, such as `acont=original:lang=en`.
    static func audioContent(of url: URL) -> String? {
        let xtags = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "xtags" }?.value
        return xtags?.split(separator: ":").lazy
            .compactMap { tag -> String? in
                let parts = tag.split(separator: "=", maxSplits: 1)
                return parts.count == 2 && parts[0] == "acont" ? String(parts[1]) : nil
            }
            .first
    }

    private static func byteRange(_ value: Any?) -> ClosedRange<Int>? {
        guard let json = value as? JSON,
              let start = (json["start"] as? String).flatMap(Int.init),
              let end = (json["end"] as? String).flatMap(Int.init), end >= start else { return nil }
        return start...end
    }

    // MARK: Lists

    struct Page<Item> {
        var items: [Item]
        var continuation: String?
    }

    /// Videos in a search, channel or continuation response, in page order.
    static func videos(_ json: JSON) -> Page<Video> {
        var videos: [Video] = []
        walk(json) { key, value in
            switch key {
            case "videoRenderer", "gridVideoRenderer":
                if let video = videoRenderer(value) { videos.append(video) }
                return false
            case "lockupViewModel":
                if let video = lockup(value) { videos.append(video) }
                return false
            case "reelShelfRenderer", "shortsLockupViewModel", "reelItemRenderer":
                return false
            default:
                return true
            }
        }
        var seen = Set<String>()
        return Page(items: videos.filter { seen.insert($0.id).inserted }, continuation: continuation(json))
    }

    static func channels(_ json: JSON) -> Page<Channel> {
        var channels: [Channel] = []
        walk(json) { key, value in
            guard key == "channelRenderer" else { return true }
            if let renderer = value as? JSON, let id = renderer["channelId"] as? String {
                channels.append(Channel(id: id, name: text(renderer["title"]) ?? id, thumbnail: bestThumbnail(renderer["thumbnail"])))
            }
            return false
        }
        return Page(items: channels, continuation: continuation(json))
    }

    /// The last part of the address of each tab of a channel browse response ("videos", "streams"), and of the
    /// one YouTube opened. The titles are translated; the addresses aren't.
    static func channelTabs(_ json: JSON) -> (all: [String], selected: String?) {
        let tabs = ((json["contents"] as? JSON)?["twoColumnBrowseResultsRenderer"] as? JSON)?["tabs"] as? [JSON] ?? []
        var all: [String] = []
        var selected: String?
        for tab in tabs {
            guard let renderer = tab["tabRenderer"] as? JSON,
                  let url = ((((renderer["endpoint"] as? JSON)?["commandMetadata"] as? JSON)?["webCommandMetadata"] as? JSON)?["url"] as? String),
                  let name = url.split(separator: "/").last.map(String.init) else { continue }
            all.append(name)
            if renderer["selected"] as? Bool == true { selected = name }
        }
        return (all, selected)
    }

    /// Name and avatar from a channel browse response.
    static func channelMetadata(_ json: JSON) -> Channel? {
        guard let metadata = (json["metadata"] as? JSON)?["channelMetadataRenderer"] as? JSON,
              let id = metadata["externalId"] as? String else { return nil }
        return Channel(id: id, name: metadata["title"] as? String ?? id, thumbnail: bestThumbnail(metadata["avatar"]))
    }

    /// The date an English "3 days ago" or "Streamed 2 weeks ago" points to, as closely as the text says.
    static func approximateDate(_ text: String, now: Date) -> Date? {
        let words = text.lowercased().split(separator: " ")
        guard words.count >= 3, words.last == "ago", let count = Int(words[words.count - 3]) else { return nil }
        let unit = words[words.count - 2].hasSuffix("s") ? words[words.count - 2].dropLast() : words[words.count - 2]
        let seconds: Double
        switch unit {
        case "second": seconds = 1
        case "minute": seconds = 60
        case "hour": seconds = 3600
        case "day": seconds = 86400
        case "week": seconds = 7 * 86400
        case "month": seconds = 30 * 86400
        case "year": seconds = 365 * 86400
        default: return nil
        }
        return now.addingTimeInterval(-Double(count) * seconds)
    }

    static func continuation(_ json: JSON) -> String? {
        var token: String?
        walk(json) { key, value in
            guard key == "continuationItemRenderer" else { return true }
            var found: String?
            walk(value) { innerKey, innerValue in
                if innerKey == "continuationCommand", let command = innerValue as? JSON {
                    found = command["token"] as? String
                    return false
                }
                return found == nil
            }
            if let found { token = found }
            return false
        }
        return token
    }

    private static func videoRenderer(_ value: Any) -> Video? {
        guard let renderer = value as? JSON, let id = renderer["videoId"] as? String,
              let title = text(renderer["title"]) else { return nil }
        let owner = (renderer["ownerText"] ?? renderer["longBylineText"] ?? renderer["shortBylineText"]) as? JSON
        let ownerRun = (owner?["runs"] as? [JSON])?.first
        let channelId = ((ownerRun?["navigationEndpoint"] as? JSON)?["browseEndpoint"] as? JSON)?["browseId"] as? String
        let lengthText = text(renderer["lengthText"])
        let badges = renderer["badges"] as? [JSON] ?? []
        let isLive = badges.contains { badge in
            ((badge["metadataBadgeRenderer"] as? JSON)?["style"] as? String) == "BADGE_STYLE_TYPE_LIVE_NOW"
        }
        let isShort = (renderer["navigationEndpoint"] as? JSON)?["reelWatchEndpoint"] != nil
        return Video(
            id: id,
            title: title,
            channelId: channelId,
            channelName: ownerRun?["text"] as? String,
            publishedText: text(renderer["publishedTimeText"]),
            viewCountText: (text(renderer["viewCountText"]) ?? text(renderer["shortViewCountText"])),
            duration: lengthText.flatMap(Formatting.parseDuration),
            isLive: isLive,
            isShort: isShort
        )
    }

    private static func lockup(_ value: Any) -> Video? {
        guard let lockup = value as? JSON,
              (lockup["contentType"] as? String) == "LOCKUP_CONTENT_TYPE_VIDEO",
              let id = lockup["contentId"] as? String,
              let metadata = (lockup["metadata"] as? JSON)?["lockupMetadataViewModel"] as? JSON,
              let title = text(metadata["title"]) else { return nil }
        var parts: [String] = []
        if let rows = ((metadata["metadata"] as? JSON)?["contentMetadataViewModel"] as? JSON)?["metadataRows"] as? [JSON] {
            for row in rows {
                for part in row["metadataParts"] as? [JSON] ?? [] {
                    if let value = text(part["text"]) { parts.append(value) }
                }
            }
        }
        var badgeTexts: [String] = []
        var isLive = false
        walk(lockup["contentImage"] ?? [:]) { key, value in
            if key == "thumbnailBadgeViewModel", let badge = value as? JSON {
                if let text = badge["text"] as? String { badgeTexts.append(text) }
                // The style, not the text, which YouTube translates ("NA ŻYWO").
                if (badge["badgeStyle"] as? String) == "THUMBNAIL_OVERLAY_BADGE_STYLE_LIVE" { isLive = true }
            }
            return true
        }
        let duration = badgeTexts.lazy.compactMap(Formatting.parseDuration).first
        isLive = isLive || badgeTexts.contains { $0.uppercased() == "LIVE" }
        // A stream on now has one line: how many are watching.
        let views = isLive ? parts.first
            : parts.first { $0.lowercased().contains("view") || $0.lowercased().contains("watching") }
        let published = parts.first { $0 != views }
        return Video(id: id, title: title, publishedText: published, viewCountText: views, duration: duration, isLive: isLive)
    }

    // MARK: Helpers

    /// Visits every key in the tree depth-first. Returning false skips the value's children.
    static func walk(_ value: Any, _ visit: (String, Any) -> Bool) {
        if let dictionary = value as? JSON {
            for (key, child) in dictionary where visit(key, child) {
                walk(child, visit)
            }
        } else if let array = value as? [Any] {
            for child in array { walk(child, visit) }
        }
    }

    /// Reads `simpleText`, `runs` and `content` text objects.
    static func text(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        guard let json = value as? JSON else { return nil }
        if let simple = json["simpleText"] as? String { return simple }
        if let content = json["content"] as? String { return content }
        if let runs = json["runs"] as? [JSON] {
            let joined = runs.compactMap { $0["text"] as? String }.joined()
            return joined.isEmpty ? nil : joined
        }
        return nil
    }

    static func bestThumbnail(_ value: Any?) -> URL? {
        guard let json = value as? JSON else { return nil }
        let list = (json["thumbnails"] as? [JSON]) ?? (json["sources"] as? [JSON]) ?? []
        guard var url = (list.max { ($0["width"] as? Int ?? 0) < ($1["width"] as? Int ?? 0) })?["url"] as? String else { return nil }
        if url.hasPrefix("//") { url = "https:" + url }
        return URL(string: url)
    }

    static func formatViews(_ count: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        let number = formatter.string(from: NSNumber(value: count)) ?? String(count)
        return String(localized: "\(number) views")
    }
}

// MARK: - RSS

/// Parses YouTube's channel feeds (`/feeds/videos.xml?channel_id=…`), which list a channel's 15 newest uploads.
enum ChannelFeedParser {
    static func parse(_ data: Data) -> (channel: Channel?, videos: [Video]) {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        parser.parse()
        return (delegate.channel, delegate.videos)
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var channel: Channel?
        var videos: [Video] = []
        private var current: [String: String]?
        private var feedFields: [String: String] = [:]
        private var text = ""
        private let dateFormatter = ISO8601DateFormatter()

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes: [String: String] = [:]) {
            text = ""
            switch elementName {
            case "entry": current = [:]
            case "media:statistics": current?["views"] = attributes["views"]
            // Shorts link to /shorts/<id> instead of /watch?v=<id>.
            case "link" where attributes["href"]?.contains("/shorts/") == true: current?["isShort"] = "1"
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            text += string
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            defer { text = "" }
            if elementName == "entry", let entry = current {
                if let id = entry["yt:videoId"], let title = entry["title"] {
                    videos.append(Video(
                        id: id,
                        title: title,
                        channelId: entry["yt:channelId"] ?? feedFields["yt:channelId"],
                        channelName: entry["name"] ?? feedFields["title"],
                        published: entry["published"].flatMap(dateFormatter.date(from:)),
                        viewCountText: entry["views"].flatMap(Int.init).map(InnerTubeParsing.formatViews),
                        isShort: entry["isShort"] != nil
                    ))
                }
                current = nil
                return
            }
            if current != nil {
                if current?[elementName] == nil { current?[elementName] = value }
            } else if feedFields[elementName] == nil {
                feedFields[elementName] = value
            }
        }

        func parserDidEndDocument(_ parser: XMLParser) {
            if let id = feedFields["yt:channelId"] {
                let fullId = id.hasPrefix("UC") ? id : "UC" + id
                channel = Channel(id: fullId, name: feedFields["title"] ?? fullId)
            }
        }
    }
}
