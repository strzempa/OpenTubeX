import Foundation

/// Reads subscription exports from YouTube, OpenTubeX, FreeTube and NewPipe, and plain lists of channel links.
enum SubscriptionImport {
    struct Result: Equatable {
        /// Channels whose ID the file contains.
        var channels: [Channel] = []
        /// Channel links without an ID (`@handle`, `/c/…`, `/user/…`) that need resolving through YouTube.
        var unresolved: [URL] = []
    }

    enum ImportError: Error, Equatable {
        case unrecognizedFormat
    }

    static func parse(_ data: Data) throws -> Result {
        guard var text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ImportError.unrecognizedFormat
        }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ImportError.unrecognizedFormat }

        let result: Result
        if trimmed.hasPrefix("<") {
            result = try parseOpml(Data(trimmed.utf8))
        } else if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            result = try parseJson(trimmed)
        } else if trimmed.lowercased().hasPrefix("channel id") || trimmed.lowercased().hasPrefix("\"channel id") {
            result = parseTakeoutCsv(trimmed)
        } else {
            result = parseLinks(trimmed)
        }
        guard !result.channels.isEmpty || !result.unresolved.isEmpty else { throw ImportError.unrecognizedFormat }
        return deduplicated(result)
    }

    // MARK: - Channel links

    enum ChannelReference: Equatable {
        case id(String)
        case resolvable(URL)
    }

    /// Recognizes a channel ID, a channel URL, or an `@handle`.
    static func channelReference(_ raw: String) -> ChannelReference? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if isChannelId(value) { return .id(value) }
        if value.hasPrefix("@"), !value.contains("/"), value.count > 1 {
            return URL(string: "https://www.youtube.com/\(value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value)").map { .resolvable($0) }
        }
        var candidate = value
        if !candidate.contains("://") { candidate = "https://" + candidate }
        guard let url = URL(string: candidate) ?? URL(string: candidate.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? ""),
              let host = url.host?.lowercased(),
              host == "youtube.com" || host.hasSuffix(".youtube.com") else { return nil }
        let components = url.pathComponents.filter { $0 != "/" }
        guard let first = components.first else {
            if let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "channel_id" })?.value,
               isChannelId(id) { return .id(id) }
            return nil
        }
        if first == "channel", components.count > 1, isChannelId(components[1]) { return .id(components[1]) }
        if first == "feeds",
           let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "channel_id" })?.value,
           isChannelId(id) { return .id(id) }
        if first.hasPrefix("@") || ((first == "c" || first == "user") && components.count > 1) {
            let path = first.hasPrefix("@") ? [first] : Array(components.prefix(2))
            var normalized = URLComponents()
            normalized.scheme = "https"
            normalized.host = "www.youtube.com"
            normalized.path = "/" + path.joined(separator: "/")
            return normalized.url.map { .resolvable($0) }
        }
        return nil
    }

    static func isChannelId(_ value: String) -> Bool {
        value.count == 24 && value.hasPrefix("UC") && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    private static func parseLinks(_ text: String) -> Result {
        var result = Result()
        for line in text.split(whereSeparator: \.isNewline) {
            switch channelReference(String(line)) {
            case .id(let id): result.channels.append(Channel(id: id, name: id))
            case .resolvable(let url): result.unresolved.append(url)
            case nil: continue
            }
        }
        return result
    }

    // MARK: - CSV (Google Takeout and OpenTubeX/FreeTube exports)

    private static func parseTakeoutCsv(_ text: String) -> Result {
        var result = Result()
        for row in parseCsv(text).dropFirst() where row.count >= 3 {
            let id = row[0].trimmingCharacters(in: .whitespaces)
            guard isChannelId(id) else { continue }
            let name = row[2].trimmingCharacters(in: .whitespaces)
            result.channels.append(Channel(id: id, name: name.isEmpty ? id : name))
        }
        return result
    }

    /// RFC 4180 parser: quoted fields may contain commas, newlines and doubled quotes.
    static func parseCsv(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var iterator = Array(text).makeIterator()
        var pending: Character? = nil
        while let char = pending ?? iterator.next() {
            pending = nil
            if inQuotes {
                if char == "\"" {
                    if let next = iterator.next() {
                        if next == "\"" { field.append("\"") } else { inQuotes = false; pending = next }
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(char)
                }
                continue
            }
            switch char {
            case "\"": inQuotes = true
            case ",": row.append(field); field = ""
            case "\n", "\r\n", "\r":
                row.append(field); field = ""
                if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
                row = []
            default: field.append(char)
            }
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }

    // MARK: - JSON (NewPipe, YouTube, OpenTubeX/FreeTube profiles, OpenTubeX TV)

    private static func parseJson(_ text: String) throws -> Result {
        if let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) {
            return parseJsonObject(object)
        }
        // OpenTubeX and FreeTube store profiles as one JSON object per line.
        var result = Result()
        for line in text.split(whereSeparator: \.isNewline) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) else { continue }
            let parsed = parseJsonObject(object)
            result.channels += parsed.channels
            result.unresolved += parsed.unresolved
        }
        guard !result.channels.isEmpty || !result.unresolved.isEmpty else { throw ImportError.unrecognizedFormat }
        return result
    }

    private static func parseJsonObject(_ object: Any) -> Result {
        var result = Result()
        let entries: [Any]
        if let dictionary = object as? [String: Any] {
            entries = dictionary["subscriptions"] as? [Any] ?? []
        } else {
            entries = object as? [Any] ?? []
        }
        for case let entry as [String: Any] in entries {
            // YouTube Data API / old Takeout
            if let snippet = entry["snippet"] as? [String: Any],
               let resource = snippet["resourceId"] as? [String: Any],
               let id = resource["channelId"] as? String, isChannelId(id) {
                result.channels.append(Channel(id: id, name: snippet["title"] as? String ?? id, thumbnail: thumbnail(from: snippet)))
                continue
            }
            let name = entry["name"] as? String ?? entry["title"] as? String
            let thumb = (entry["thumbnail"] as? String).flatMap(URL.init(string:))
            // OpenTubeX / FreeTube profiles and OpenTubeX TV exports
            if let id = entry["id"] as? String, isChannelId(id) {
                result.channels.append(Channel(id: id, name: name ?? id, thumbnail: thumb))
                continue
            }
            // NewPipe
            if let url = entry["url"] as? String {
                switch channelReference(url) {
                case .id(let id): result.channels.append(Channel(id: id, name: name ?? id, thumbnail: thumb))
                case .resolvable(let url): result.unresolved.append(url)
                case nil: continue
                }
            }
        }
        return result
    }

    private static func thumbnail(from snippet: [String: Any]) -> URL? {
        guard let thumbnails = snippet["thumbnails"] as? [String: Any] else { return nil }
        for key in ["medium", "high", "default"] {
            if let entry = thumbnails[key] as? [String: Any], let url = entry["url"] as? String {
                return URL(string: url)
            }
        }
        return nil
    }

    // MARK: - OPML

    private static func parseOpml(_ data: Data) throws -> Result {
        let delegate = OpmlDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() || !delegate.result.channels.isEmpty else { throw ImportError.unrecognizedFormat }
        return delegate.result
    }

    private final class OpmlDelegate: NSObject, XMLParserDelegate {
        var result = Result()

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes: [String: String] = [:]) {
            guard elementName.lowercased() == "outline", let xmlUrl = attributes["xmlUrl"] else { return }
            if case .id(let id) = channelReference(xmlUrl) {
                let name = attributes["title"] ?? attributes["text"] ?? id
                result.channels.append(Channel(id: id, name: name))
            }
        }
    }

    // MARK: -

    private static func deduplicated(_ result: Result) -> Result {
        var seen = Set<String>()
        var seenUrls = Set<URL>()
        return Result(
            channels: result.channels.filter { seen.insert($0.id).inserted },
            unresolved: result.unresolved.filter { seenUrls.insert($0).inserted }
        )
    }
}
