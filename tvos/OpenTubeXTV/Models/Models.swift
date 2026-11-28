import Foundation

/// A YouTube channel the user follows or found through search.
struct Channel: Codable, Hashable, Identifiable {
    /// The `UC…` channel ID.
    var id: String
    var name: String
    var thumbnail: URL?

    var url: URL { URL(string: "https://www.youtube.com/channel/\(id)")! }
}

/// A video as shown in lists: the feed, search results, channel pages and history.
struct Video: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var channelId: String?
    var channelName: String?
    var published: Date?
    /// Relative publish text from YouTube ("3 days ago") when no exact date is known.
    var publishedText: String?
    var viewCountText: String?
    /// Length in seconds, when known.
    var duration: Double?
    var isLive: Bool = false
    /// A YouTube Short. Optional so videos saved before this field existed still load.
    var isShort: Bool?
    /// The title came from a list YouTube may have translated, though the video has a publish date.
    var titleMayBeTranslated: Bool?

    /// 1280×720 without letterboxing; videos uploaded below 720p don't have it.
    var thumbnail: URL { URL(string: "https://i.ytimg.com/vi/\(id)/hq720.jpg")! }
    /// 320×180, which every video has.
    var fallbackThumbnail: URL { URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg")! }
}

/// A watched video with the position to resume from.
struct HistoryEntry: Codable, Hashable, Identifiable {
    var video: Video
    var position: Double
    var watchedAt: Date

    var id: String { video.id }

    /// Share of the video watched, from 0 to 1, or nil without a known duration.
    var progress: Double? {
        guard let duration = video.duration, duration > 0 else { return nil }
        return min(max(position / duration, 0), 1)
    }

    /// Whether the video counts as finished, so playback starts from the beginning again.
    var isFinished: Bool {
        guard let duration = video.duration, duration > 0 else { return false }
        return position >= duration - 15 || position / duration > 0.95
    }
}

/// Settings that apply to every profile on this Apple TV.
enum AppSettings {
    /// Whether videos show the titles YouTube translates into the Apple TV's language and play the AI-dubbed audio
    /// it picks for it. Off by default, so videos keep the titles and voices they were uploaded with.
    static let translatesYouTubeKey = "youtube.translate"

    static var translatesYouTube: Bool { UserDefaults.standard.bool(forKey: translatesYouTubeKey) }
}

enum Formatting {
    static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }

    static func relative(_ date: Date, now: Date = Date()) -> String {
        if abs(now.timeIntervalSince(date)) < 60 { return String(localized: "just now") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }

    /// Parses "1:02:03" or "4:16" into seconds.
    static func parseDuration(_ text: String) -> Double? {
        let parts = text.split(separator: ":").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard !parts.isEmpty, parts.count <= 3, parts.allSatisfy({ $0 != nil }) else { return nil }
        return parts.reduce(0) { $0 * 60 + ($1 ?? 0) }
    }
}
