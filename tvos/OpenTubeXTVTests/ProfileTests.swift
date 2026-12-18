import XCTest
@testable import OpenTubeXTV

@MainActor
final class ProfileTests: XCTestCase {
    private func makeApp() -> AppModel {
        AppModel(defaults: UserDefaults(suiteName: "ProfileTests-\(UUID())")!)
    }

    private func request(_ method: String, _ path: String, query: [String: String] = [:], host: String = "192.168.1.20:8080",
                         headers: [String: String] = ["X-OpenTubeX-TV": "1"], body: String = "") -> HTTPRequest {
        var all = ["host": host]
        for (name, value) in headers { all[name.lowercased()] = value }
        return HTTPRequest(method: method, path: path, query: query, headers: all, body: Data(body.utf8))
    }

    func testNoBuiltInProfiles() {
        XCTAssertEqual(makeApp().profiles.profiles, [])
    }

    func testChildProfileOpensByDefault() {
        let defaults = UserDefaults(suiteName: "Default-\(UUID())")!
        let setup = AppModel(defaults: defaults)
        setup.profiles.add(name: "Home", kind: .adult)
        setup.profiles.add(name: "Kid", kind: .child)

        // A new launch opens the child profile right away.
        let app = AppModel(defaults: defaults)
        XCTAssertEqual(app.current?.id, "Kid")

        // Switching profiles shows the picker, even after profiles reload from network storage.
        app.switchProfile()
        app.profilesChanged()
        XCTAssertNil(app.current)
        XCTAssertTrue(app.isChoosingProfile)

        // With two child profiles it isn't clear whose turn it is, so the picker shows.
        app.profiles.add(name: "Kid2", kind: .child)
        XCTAssertNil(AppModel(defaults: defaults).current)
    }

    func testGuestOpensWithoutProfilesAndKeepsItsLibraryOnThisDevice() {
        let defaults = UserDefaults(suiteName: "Guest-\(UUID())")!
        let channel = Channel(id: "UCaaaaaaaaaaaaaaaaaaaaaa", name: "A")
        let app = AppModel(defaults: defaults)
        XCTAssertEqual(app.current?.id, Profile.guestId)
        XCTAssertTrue(app.current?.permissions.managesSubscriptions ?? false)
        XCTAssertNil(app.profiles.validName(Profile.guestId), "No profile can take the guest's ID")
        app.library(for: Profile.guestId).subscribe(channel)
        app.setWatchedLast(false, for: Profile.guestId)

        // The guest's subscriptions and settings stay after a restart.
        let relaunched = AppModel(defaults: defaults)
        XCTAssertEqual(relaunched.current?.id, Profile.guestId)
        XCTAssertEqual(relaunched.library(for: Profile.guestId).subscriptions.map(\.id), [channel.id])
        XCTAssertEqual(relaunched.current?.movesWatchedLast, false)

        // Profiles arriving, for example from network storage, replace the guest, whose library stays for later.
        relaunched.profiles.add(name: "Kid", kind: .child)
        relaunched.profilesChanged()
        XCTAssertEqual(relaunched.current?.id, "Kid")
        XCTAssertEqual(relaunched.library(for: Profile.guestId).subscriptions.map(\.id), [channel.id])
        relaunched.profiles.add(name: "Home", kind: .adult)
        XCTAssertFalse(AppModel(defaults: defaults).current?.isGuest ?? false, "With profiles the app never opens the guest")
    }

    func testChildOnlyWatchesSubscribedChannels() {
        let child = Permissions(kind: .child)
        XCTAssertTrue(child.allows(channelId: "UCa", subscribed: ["UCa"]))
        XCTAssertFalse(child.allows(channelId: "UCb", subscribed: ["UCa"]))
        XCTAssertFalse(child.allows(channelId: nil, subscribed: ["UCa"]))
        XCTAssertFalse(child.searchesAllOfYouTube || child.managesSubscriptions || child.opensSettings || child.seesLive)
        XCTAssertTrue(Permissions(kind: .adult).allows(channelId: nil, subscribed: []))
    }

    func testNamesAreFolderNames() {
        let store = makeApp().profiles
        XCTAssertEqual(store.add(name: "  Kid/1:  ", kind: .child)?.id, "Kid1")
        XCTAssertNil(store.add(name: "kid1", kind: .adult), "Names differing only in case would share a folder")
        XCTAssertNil(store.add(name: ".hidden", kind: .adult))
        XCTAssertNil(store.add(name: "///", kind: .adult))
    }

    func testPinLocksOutAfterRepeatedFailures() {
        var clock = Date(timeIntervalSince1970: 0)
        let store = ProfileStore(defaults: UserDefaults(suiteName: "Pin-\(UUID())")!, now: { clock })
        let adult = store.add(name: "Home", kind: .adult)!
        let child = store.add(name: "Kid", kind: .child)!
        store.setPin("1234", for: child.id)
        XCTAssertFalse(store.hasPin(child.id), "Child profiles have no PIN")
        store.setPin("12a4", for: adult.id)
        XCTAssertFalse(store.isProtected)
        store.setPin("1234", for: adult.id)
        XCTAssertTrue(store.isProtected)

        XCTAssertEqual(store.verify("1234", for: adult.id), .accepted)
        for left in stride(from: 4, through: 1, by: -1) {
            XCTAssertEqual(store.verify("0000", for: adult.id), .rejected(attemptsLeft: left))
        }
        guard case .locked = store.verify("0000", for: adult.id) else { return XCTFail("Expected a lockout") }
        // Even the right PIN is refused until the lockout ends.
        guard case .locked = store.verifyAnyAdult("1234") else { return XCTFail("Expected a lockout") }
        clock += ProfileStore.lockoutDuration + 1
        XCTAssertEqual(store.verifyAnyAdult("1234"), .accepted)
    }

    func testRenameMovesDataAndPin() {
        let app = makeApp()
        let adult = app.profiles.add(name: "Home", kind: .adult)!
        app.profiles.setPin("1234", for: adult.id)
        app.library(for: adult.id).subscribe(Channel(id: "UCaaaaaaaaaaaaaaaaaaaaaa", name: "A"))
        app.renameProfile(adult.id, to: "House")
        XCTAssertEqual(app.profiles.profiles.map(\.id), ["House"])
        XCTAssertTrue(app.profiles.hasPin("House"))
        XCTAssertEqual(app.library(for: "House").subscriptions.map(\.id), ["UCaaaaaaaaaaaaaaaaaaaaaa"])
        XCTAssertEqual(app.library(for: "Home").subscriptions, [])
    }

    func testRemovingAProfileErasesItsData() {
        let app = makeApp()
        let child = app.profiles.add(name: "Kid", kind: .child)!
        app.library(for: child.id).subscribe(Channel(id: "UCaaaaaaaaaaaaaaaaaaaaaa", name: "A"))
        app.removeProfile(child.id)
        XCTAssertEqual(app.profiles.profiles, [])
        XCTAssertEqual(app.library(for: child.id).subscriptions, [])
    }

    func testServerGuards() async {
        let app = makeApp()
        let server = LibraryServer()
        server.use(app)
        let child = app.profiles.add(name: "Kid", kind: .child)!
        let adult = app.profiles.add(name: "Home", kind: .adult)!

        // DNS rebinding: a page on another name pointing at the TV's address.
        let rebinding = await server.handle(request("GET", "/api/profiles", host: "evil.example:8080"))
        XCTAssertEqual(rebinding.status, 403)
        // Cross-site requests can't add the custom header.
        let csrf = await server.handle(request("POST", "/api/remove", query: ["profile": child.id], headers: [:], body: "{\"ids\":[]}"))
        XCTAssertEqual(csrf.status, 403)
        let page = await server.handle(request("GET", "/", headers: [:]))
        XCTAssertEqual(page.status, 200)

        // Without a PIN set, the page works right away, so the first adult can set one up.
        let open = await server.handle(request("GET", "/api/subscriptions", query: ["profile": child.id]))
        XCTAssertEqual(open.status, 200)

        app.profiles.setPin("4321", for: adult.id)
        let locked = await server.handle(request("GET", "/api/subscriptions", query: ["profile": child.id]))
        XCTAssertEqual(locked.status, 401)
        let status = await server.handle(request("GET", "/api/status"))
        XCTAssertEqual(status.status, 200)
        let unlocked = await server.handle(request("POST", "/api/import", query: ["profile": child.id, "mode": "merge"],
                                                   headers: ["X-OpenTubeX-TV": "1", "X-OpenTubeX-PIN": "4321"],
                                                   body: "UCaaaaaaaaaaaaaaaaaaaaaa"))
        XCTAssertEqual(unlocked.status, 200)
        XCTAssertEqual(app.library(for: child.id).subscriptions.map(\.id), ["UCaaaaaaaaaaaaaaaaaaaaaa"])
        XCTAssertEqual(app.library(for: adult.id).subscriptions, [])
    }
}

final class DurationStoreTests: XCTestCase {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var calls: [String] = []
        private var active = 0
        private(set) var peak = 0
        func begin(_ id: String) { lock.withLock { calls.append(id); active += 1; peak = max(peak, active) } }
        func end() { lock.withLock { active -= 1 } }
        var count: Int { lock.withLock { calls.count } }
    }

    func testLooksUpOnceLimitsConcurrencyAndRemembers() async {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("durations-\(UUID()).json")
        let counter = Counter()
        let lookup: @Sendable (String) async throws -> Double? = { id in
            counter.begin(id)
            try await Task.sleep(for: .milliseconds(30))
            counter.end()
            return id == "live" ? nil : 61
        }
        let store = DurationStore(fileURL: file, lookup: lookup)
        let ids = (0..<12).map { "video\($0)" } + ["video0", "video0", "live"]
        let results = await withTaskGroup(of: Double?.self) { group in
            for id in ids { group.addTask { await store.duration(of: id) } }
            return await group.reduce(into: [Double?]()) { $0.append($1) }
        }
        XCTAssertEqual(results.compactMap { $0 }.count, 14)
        XCTAssertEqual(counter.count, 13, "Repeated requests for one video share a lookup")
        XCTAssertLessThanOrEqual(counter.peak, DurationStore.concurrentLookups)
        let again = await store.duration(of: "video3")
        XCTAssertEqual(again, 61)
        XCTAssertEqual(counter.count, 13, "Known lengths aren't looked up again")
    }
}
