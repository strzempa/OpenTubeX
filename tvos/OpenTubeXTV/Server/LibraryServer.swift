import Darwin
import Foundation
import Network

/// A web page on the local network for managing profiles and subscriptions from a computer or phone,
/// since tvOS has no file picker and typing channel names with the remote is slow.
///
/// The server runs only while the app is in the foreground. Once an adult profile has a PIN, every API
/// request needs it, so a child can't change their own channels from a phone. It also guards against
/// other web pages: it answers only requests addressed to an IP (no DNS rebinding), and requests need
/// custom headers that browsers won't send cross-origin without CORS approval.
@MainActor
final class LibraryServer: ObservableObject {
    static let preferredPort: UInt16 = 8080
    static let changeHeader = "X-OpenTubeX-TV"
    static let pinHeader = "X-OpenTubeX-PIN"

    @Published private(set) var address: String?
    @Published private(set) var statusMessage = String(localized: "Starting…")

    private var listener: NWListener?
    private weak var app: AppModel?
    private weak var storage: StorageSync?
    private let queue = DispatchQueue(label: "org.opentubex.tv.server")

    func start(app: AppModel, storage: StorageSync) {
        use(app, storage: storage)
        guard listener == nil else { return }
        startListener(port: Self.preferredPort)
    }

    /// Serves this app's data, without listening; tests call `handle` directly.
    func use(_ app: AppModel, storage: StorageSync? = nil) {
        self.app = app
        self.storage = storage
    }

    func stop() {
        listener?.cancel()
        listener = nil
        address = nil
    }

    private func startListener(port: UInt16) {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        guard let nwPort = NWEndpoint.Port(rawValue: port), let listener = try? NWListener(using: parameters, on: nwPort) else {
            statusMessage = String(localized: "The subscription page couldn't start.")
            return
        }
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.accept(connection) }
        }
        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in self?.update(state, port: port) }
        }
        listener.start(queue: queue)
    }

    private func update(_ state: NWListener.State, port: UInt16) {
        switch state {
        case .ready:
            if let ip = Self.localIPv4Address() {
                address = "http://\(ip):\(port)"
            } else {
                address = nil
                statusMessage = String(localized: "Connect the Apple TV to your home network to manage subscriptions from a computer.")
            }
        case .waiting:
            // Local network access isn't allowed yet; listening again picks up the permission once granted.
            statusMessage = String(localized: "Allow local network access for OpenTubeX in Settings to manage subscriptions from a computer.")
            listener?.cancel()
            listener = nil
            address = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, self.listener == nil, self.app != nil else { return }
                self.startListener(port: port)
            }
        case .failed(let error):
            DiagnosticLog.shared.log("Management page on port \(port) failed: \(error)")
            listener?.cancel()
            listener = nil
            address = nil
            // Another app may hold the port; try the next one.
            if port < Self.preferredPort + 10 {
                startListener(port: port + 1)
            } else {
                statusMessage = String(localized: "The subscription page couldn't start.")
            }
        default:
            break
        }
    }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
        // Drop connections that never finish their request.
        queue.asyncAfter(deadline: .now() + 60) { connection.cancel() }
    }

    nonisolated private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { connection.cancel(); return }
            var buffer = buffer
            if let data { buffer.append(data) }
            switch HTTPRequest.parse(buffer) {
            case .incomplete:
                if isComplete || error != nil { connection.cancel() } else { self.receive(connection, buffer: buffer) }
            case .invalid:
                self.send(.error(400, "Bad request"), on: connection)
            case .tooLarge:
                self.send(.error(413, "The file is too large"), on: connection)
            case .complete(let request):
                Task { @MainActor in
                    let response = await self.handle(request)
                    self.send(response, on: connection)
                }
            }
        }
    }

    nonisolated private func send(_ response: HTTPResponse, on connection: NWConnection) {
        connection.send(content: response.serialized(), completion: .contentProcessed { _ in connection.cancel() })
    }

    // MARK: Routes

    private static let routes: Set<String> = [
        "/", "/api/status", "/api/storage", "/api/helper", "/api/profiles", "/api/profiles/add", "/api/profiles/update", "/api/profiles/remove",
        "/api/subscriptions", "/api/export", "/api/import", "/api/remove", "/api/refresh"
    ]

    func handle(_ request: HTTPRequest) async -> HTTPResponse {
        guard isAddressedToThisDevice(request) else {
            return .error(403, "Open this page with the address the Apple TV shows")
        }
        guard Self.routes.contains(request.path) else { return .error(404, "Not found") }
        if request.path == "/" {
            guard request.method == "GET" else { return .error(405, "Method not allowed") }
            return HTTPResponse(status: 200, contentType: "text/html; charset=utf-8", body: Data(ManagementPage.html.utf8))
        }
        guard let app else { return .error(503, "Not ready") }
        // Every API call needs the custom header, so other sites can't reach the API without CORS approval.
        guard request.header(Self.changeHeader) == "1" else {
            return .error(403, "Missing \(Self.changeHeader) header")
        }
        if request.path == "/api/status" {
            return .json(["protected": app.profiles.isProtected])
        }
        if app.profiles.isProtected {
            switch app.profiles.verifyAnyAdult(request.header(Self.pinHeader) ?? "") {
            case .accepted: break
            case .rejected: return .error(401, "Wrong PIN")
            case .locked: return .error(429, "Too many wrong PINs. Try again in a few minutes.")
            }
        }

        switch (request.method, request.path) {
        case ("GET", "/api/profiles"):
            return .json(profilesPayload(app))
        case ("POST", "/api/profiles/add"):
            guard let body = jsonBody(request), let name = body["name"] as? String,
                  !name.trimmingCharacters(in: .whitespaces).isEmpty,
                  let kind = (body["kind"] as? String).flatMap(Profile.Kind.init(rawValue:)) else {
                return .error(400, "Expected {\"name\": …, \"kind\": \"child\" or \"adult\"}")
            }
            guard app.profiles.add(name: name, kind: kind) != nil else {
                return .error(400, "Choose another name: it is taken or can't be a folder name")
            }
            return .json(profilesPayload(app))
        case ("POST", "/api/profiles/update"):
            guard let body = jsonBody(request), var id = body["id"] as? String, app.profiles.profile(id) != nil else {
                return .error(400, "Expected {\"id\": …, \"name\": …, \"avatar\": …}")
            }
            if let name = body["name"] as? String, name.trimmingCharacters(in: .whitespaces) != id {
                guard let newId = app.profiles.validName(name, replacing: id) else {
                    return .error(400, "Choose another name: it is taken or can't be a folder name")
                }
                do {
                    try await storage?.renameFolder(id, to: newId)
                } catch {
                    return .error(502, "The profile's folder couldn't be renamed: \(error.localizedDescription)")
                }
                app.renameProfile(id, to: newId)
                id = newId
            }
            if body.keys.contains("avatar") {
                app.profiles.setAvatar(body["avatar"] as? String, for: id)
            }
            if let autoplayNext = body["autoplayNext"] as? Bool {
                app.profiles.setAutoplayNext(autoplayNext, for: id)
            }
            if let watchedLast = body["watchedLast"] as? Bool {
                app.profiles.setWatchedLast(watchedLast, for: id)
            }
            app.profilesChanged()
            return .json(profilesPayload(app))
        case ("GET", "/api/storage"):
            return .json(storagePayload())
        case ("POST", "/api/storage"):
            guard let storage, let body = jsonBody(request) else { return .error(400, "Expected {\"location\": …}") }
            guard storage.setLocation(body["location"] as? String) else {
                return .error(400, "Use an address like smb://server/share/folder")
            }
            await storage.waitForSync()
            return .json(storagePayload())
        case ("GET", "/api/helper"):
            return .json(helperPayload())
        case ("POST", "/api/helper"):
            guard let body = jsonBody(request) else { return .error(400, "Expected {\"address\": …, \"key\": …}") }
            let saved = await VideoHelper.shared.configure(address: body["address"] as? String ?? "", key: body["key"] as? String ?? "")
            guard saved else {
                return .error(400, "Use an address like http://192.168.1.10:8282 and the helper's key: 16 letters and digits")
            }
            return .json(helperPayload())
        case ("POST", "/api/profiles/remove"):
            guard let body = jsonBody(request), let id = body["id"] as? String, app.profiles.profile(id) != nil else {
                return .error(400, "Expected {\"id\": …}")
            }
            do {
                try await storage?.removeFolder(id)
            } catch {
                return .error(502, "The profile's folder couldn't be moved aside: \(error.localizedDescription)")
            }
            app.removeProfile(id)
            return .json(profilesPayload(app))
        default:
            break
        }

        guard let profileId = request.query["profile"], app.profiles.profile(profileId) != nil else {
            return .error(400, "Choose a profile")
        }
        let library = app.library(for: profileId)
        let feed = app.feed(for: profileId)
        switch (request.method, request.path) {
        case ("GET", "/api/subscriptions"):
            return .json(subscriptionsPayload(library))
        case ("GET", "/api/export"):
            var response = HTTPResponse(status: 200, contentType: "application/json; charset=utf-8", body: library.exportSubscriptions())
            response.extraHeaders["Content-Disposition"] = "attachment; filename=\"opentubex-tv-subscriptions.json\""
            return response
        case ("POST", "/api/import"):
            return await importSubscriptions(request.body, replace: request.query["mode"] == "replace", library: library, feed: feed)
        case ("POST", "/api/remove"):
            guard let body = jsonBody(request), let ids = body["ids"] as? [String] else {
                return .error(400, "Expected {\"ids\": […]}")
            }
            for id in ids { library.unsubscribe(id) }
            feed.refresh(library)
            return .json(subscriptionsPayload(library))
        case ("POST", "/api/refresh"):
            feed.refresh(library)
            return .json(["ok": true])
        default:
            return .error(405, "Method not allowed")
        }
    }

    private func isAddressedToThisDevice(_ request: HTTPRequest) -> Bool {
        guard let host = request.header("host")?.lowercased() else { return false }
        let name = host.split(separator: ":").first.map(String.init) ?? host
        // Only literal IP addresses: a DNS name could point a malicious page at this server.
        return name == "localhost" || name.split(separator: ".").count == 4 && name.split(separator: ".").allSatisfy { UInt8($0) != nil }
    }

    private func jsonBody(_ request: HTTPRequest) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: request.body) as? [String: Any]
    }

    private func profilesPayload(_ app: AppModel) -> [String: Any] {
        [
            "profiles": app.profiles.profiles.map { profile -> [String: Any] in
                [
                    "id": profile.id,
                    "name": profile.name,
                    "kind": profile.kind.rawValue,
                    "avatar": profile.avatar ?? "",
                    "autoplayNext": profile.playsNextVideo,
                    "watchedLast": profile.movesWatchedLast,
                    "subscriptions": app.library(for: profile.id).subscriptions.count
                ]
            }
        ]
    }

    /// The key is never sent back, so the page can't leak it.
    private func helperPayload() -> [String: Any] {
        let helper = VideoHelper.shared
        var payload: [String: Any] = ["address": helper.address, "hasKey": helper.configuration != nil]
        switch helper.status {
        case .off: payload["status"] = "off"
        case .checking: payload["status"] = "checking"
        case .working(let date): payload["status"] = "working"; payload["checked"] = ISO8601DateFormatter().string(from: date)
        case .failed(let message): payload["status"] = "failed"; payload["error"] = message
        }
        return payload
    }

    private func storagePayload() -> [String: Any] {
        var payload: [String: Any] = ["location": storage?.location?.description ?? ""]
        switch storage?.status ?? .off {
        case .off: payload["status"] = "off"
        case .syncing: payload["status"] = "syncing"
        case .synced(let date): payload["status"] = "synced"; payload["synced"] = ISO8601DateFormatter().string(from: date)
        case .failed(let message): payload["status"] = "failed"; payload["error"] = message
        }
        return payload
    }

    private func subscriptionsPayload(_ library: LibraryStore) -> [String: Any] {
        [
            "subscriptions": library.subscriptions.map { channel -> [String: String] in
                var entry = ["id": channel.id, "name": channel.name, "url": channel.url.absoluteString]
                if let thumbnail = channel.thumbnail { entry["thumbnail"] = thumbnail.absoluteString }
                return entry
            }
        ]
    }

    private func importSubscriptions(_ body: Data, replace: Bool, library: LibraryStore, feed: FeedModel) async -> HTTPResponse {
        let parsed: SubscriptionImport.Result
        do {
            parsed = try SubscriptionImport.parse(body)
        } catch {
            return .error(400, "No channels found. Use a YouTube Takeout CSV, an OPML file, an OpenTubeX, FreeTube or NewPipe export, or channel links.")
        }
        var channels = parsed.channels
        var unresolved: [String] = []
        await withTaskGroup(of: (URL, Channel?).self) { group in
            var iterator = parsed.unresolved.makeIterator()
            func next() -> Bool {
                guard let url = iterator.next() else { return false }
                group.addTask { (url, try? await YouTubeClient.shared.resolveChannel(url)) }
                return true
            }
            for _ in 0..<6 where next() {}
            while let (url, channel) = await group.next() {
                if let channel { channels.append(channel) } else { unresolved.append(url.absoluteString) }
                _ = next()
            }
        }
        let before = library.subscriptions.count
        let added: Int
        if replace {
            library.replaceSubscriptions(with: channels)
            added = library.subscriptions.count
        } else {
            added = library.merge(channels)
        }
        feed.refresh(library)
        var payload = subscriptionsPayload(library)
        payload["added"] = added
        payload["removed"] = replace ? max(before - channels.count, 0) : 0
        payload["unresolved"] = unresolved
        return .json(payload)
    }

    // MARK: Network address

    /// The device's IPv4 address on Ethernet or Wi-Fi.
    nonisolated static func localIPv4Address() -> String? {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return nil }
        defer { freeifaddrs(pointer) }
        var candidates: [(name: String, address: String)] = []
        for interface in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(interface.pointee.ifa_flags)
            guard let address = interface.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            guard !ip.hasPrefix("169.254.") else { continue }
            candidates.append((String(cString: interface.pointee.ifa_name), ip))
        }
        // Prefer the built-in Ethernet and Wi-Fi interfaces over VPN and bridge interfaces.
        return (candidates.first { $0.name.hasPrefix("en") } ?? candidates.first)?.address
    }
}
