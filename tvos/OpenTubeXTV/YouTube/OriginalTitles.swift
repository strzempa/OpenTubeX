import Foundation

/// Video titles as uploaded. YouTube translates titles in its lists, even into English for some languages, but its
/// oEmbed endpoint always gives the original one. Kept for this launch only.
actor OriginalTitles {
    static let shared = OriginalTitles()

    private let session: URLSession
    private var titles: [String: String] = [:]
    private var pending: [String: Task<String?, Never>] = [:]

    init(session: URLSession = .shared) {
        self.session = session
    }

    /// The original title, or nil when YouTube doesn't tell, such as for videos that can't be embedded.
    func title(for videoId: String) async -> String? {
        if let title = titles[videoId] { return title }
        if let task = pending[videoId] { return await task.value }
        let session = session
        let task = Task { await Self.fetch(videoId, session: session) }
        pending[videoId] = task
        let title = await task.value
        pending[videoId] = nil
        if let title { titles[videoId] = title }
        return title
    }

    private static func fetch(_ videoId: String, session: URLSession) async -> String? {
        var components = URLComponents(string: "https://www.youtube.com/oembed")!
        components.queryItems = [
            URLQueryItem(name: "url", value: "https://www.youtube.com/watch?v=\(videoId)"),
            URLQueryItem(name: "format", value: "json")
        ]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 10
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let title = json["title"] as? String, !title.isEmpty else { return nil }
        return title
    }
}
