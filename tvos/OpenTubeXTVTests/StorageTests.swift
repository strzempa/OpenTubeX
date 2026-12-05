import XCTest
@testable import OpenTubeXTV

/// A network folder in memory.
actor MemoryFolder: RemoteFolder {
    var files: [String: Data] = [:]

    func read(_ path: String) async throws -> Data? { files[path] }
    func write(_ data: Data, to path: String) async throws { files[path] = data }

    func entries(_ folder: String) async throws -> [RemoteEntry] {
        let prefix = folder.isEmpty ? "" : folder + "/"
        var result: [String: Bool] = [:]
        for path in files.keys where path.hasPrefix(prefix) {
            let rest = path.dropFirst(prefix.count).split(separator: "/", maxSplits: 1)
            guard let name = rest.first.map(String.init), !name.hasPrefix(".") else { continue }
            result[name] = rest.count > 1 || (result[name] ?? false)
        }
        return result.map { RemoteEntry(name: $0.key, isFolder: $0.value) }.sorted { $0.name < $1.name }
    }

    func move(_ path: String, to destination: String) async throws {
        for (key, value) in files where key == path || key.hasPrefix(path + "/") {
            files[destination + key.dropFirst(path.count)] = value
            files[key] = nil
        }
    }

    func set(_ path: String, _ data: Data) { files[path] = data }
    func paths() -> [String] { files.keys.sorted() }
}

@MainActor
final class StorageTests: XCTestCase {
    private let channelA = Channel(id: "UCaaaaaaaaaaaaaaaaaaaaaa", name: "A")
    private let channelB = Channel(id: "UCbbbbbbbbbbbbbbbbbbbbbb", name: "B")

    private func make(_ folder: MemoryFolder) -> (AppModel, StorageSync) {
        let defaults = UserDefaults(suiteName: "StorageTests-\(UUID())")!
        let app = AppModel(defaults: defaults)
        let sync = StorageSync(defaults: defaults) { _ in folder }
        sync.attach(app)
        return (app, sync)
    }

    private func json<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }

    func testLocation() {
        XCTAssertEqual(StorageLocation("smb://nas/share/Some/Folder")?.folder, "Some/Folder")
        XCTAssertEqual(StorageLocation("smb://nas/share")?.share, "share")
        XCTAssertNil(StorageLocation("https://nas/share"))
        XCTAssertNil(StorageLocation("smb://nas"))
    }

    func testGuestLibraryStaysOffNetworkStorage() async throws {
        let folder = MemoryFolder()
        let (app, sync) = make(folder)
        XCTAssertEqual(app.current?.id, Profile.guestId)
        app.library(for: Profile.guestId).subscribe(channelA)

        XCTAssertTrue(sync.setLocation("smb://nas/share/OpenTubeX"))
        await sync.waitForSync()
        await sync.pushNow()
        let empty = await folder.paths()
        XCTAssertEqual(empty, [], "The guest is never written to the shared folder")

        // Profiles in the folder replace the guest.
        await folder.set("Kid/profile.json", Data(#"{"kind":"child"}"#.utf8))
        sync.sync()
        await sync.waitForSync()
        XCTAssertEqual(app.current?.id, "Kid")
        let paths = await folder.paths()
        XCTAssertEqual(paths, ["Kid/profile.json"])
    }

    func testEmptyFolderReceivesThisDevicesProfiles() async throws {
        let folder = MemoryFolder()
        let (app, sync) = make(folder)
        let child = app.profiles.add(name: "Kid", kind: .child)!
        app.library(for: child.id).subscribe(channelA)

        XCTAssertTrue(sync.setLocation("smb://nas/share/OpenTubeX"))
        await sync.waitForSync()

        let paths = await folder.paths()
        XCTAssertEqual(paths, ["Kid/library.json", "Kid/profile.json"])
        let library = await folder.files["Kid/library.json"]
        XCTAssertTrue(String(decoding: try XCTUnwrap(library), as: UTF8.self).contains(channelA.id))
        guard case .synced = sync.status else { return XCTFail("Expected a finished sync, got \(sync.status)") }
    }

    func testFoldersAreProfiles() async throws {
        let folder = MemoryFolder()
        let pin = ProfileStore.StoredPin(salt: "s", hash: "h")
        await folder.set("Home/profile.json", Data(#"{"kind":"adult","avatar":"🏠","pin":{"salt":"s","hash":"h"},"autoplayNext":true,"watchedLast":false}"#.utf8))
        await folder.set("Home/avatar.png", UIImage(systemName: "house")!.pngData()!)
        let remoteWatch = HistoryEntry(video: Video(id: "remote00001", title: "R"), position: 10, watchedAt: Date(timeIntervalSince1970: 1_000))
        await folder.set("Kid/library.json", try json(LibraryFile(subscriptions: [channelB], history: [remoteWatch])))
        // A folder someone just created, with nothing in it but a picture.
        await folder.set("New/photo.jpg", UIImage(systemName: "star")!.jpegData(compressionQuality: 0.8)!)
        await folder.set(".removed/Old 2026/profile.json", Data(#"{"kind":"adult"}"#.utf8))

        let (app, sync) = make(folder)
        // Something watched here before the storage was set up.
        app.library(for: "Kid").recordProgress(Video(id: "local000001", title: "L"), position: 5, duration: 100)
        app.library(for: "Kid").saveHistoryNow()
        sync.setLocation("smb://nas/share/OpenTubeX")
        await sync.waitForSync()

        XCTAssertEqual(app.profiles.profiles.map(\.name), ["Home", "Kid", "New"])
        XCTAssertEqual(app.profiles.profile("Home")?.kind, .adult)
        XCTAssertEqual(app.profiles.profile("Home")?.avatar, "🏠")
        XCTAssertEqual(app.profiles.storedPins["Home"], pin)
        XCTAssertEqual(app.profiles.profile("Home")?.playsNextVideo, true)
        XCTAssertEqual(app.profiles.profile("Home")?.movesWatchedLast, false)
        XCTAssertEqual(app.profiles.profile("Kid")?.movesWatchedLast, true, "Without a setting, watched videos go last")
        XCTAssertEqual(app.profiles.profile("Kid")?.kind, .child, "Folders without profile.json are child profiles")
        XCTAssertEqual(app.profiles.profile("New")?.kind, .child)
        XCTAssertEqual(app.library(for: "Kid").subscriptions.map(\.id), [channelB.id])
        XCTAssertEqual(Set(app.library(for: "Kid").history.map(\.id)), ["remote00001", "local000001"])
        XCTAssertNotNil(sync.avatars["Home"])
        XCTAssertNotNil(sync.avatars["New"], "A folder's only picture is its avatar")
        XCTAssertNil(sync.avatars["Kid"])
    }

    func testDeletedFolderRemovesTheProfile() async throws {
        let folder = MemoryFolder()
        let (app, sync) = make(folder)
        app.profiles.add(name: "Kid", kind: .child)
        app.profiles.add(name: "Home", kind: .adult)
        sync.setLocation("smb://nas/share/OpenTubeX")
        await sync.waitForSync()

        // Someone deletes the folder on the storage.
        try await folder.move("Kid", to: ".trash/Kid")
        sync.sync()
        await sync.waitForSync()
        XCTAssertEqual(app.profiles.profiles.map(\.id), ["Home"])
    }

    func testChangesWhileOfflineAreSentBeforePulling() async throws {
        let folder = MemoryFolder()
        let (app, sync) = make(folder)
        let adult = app.profiles.add(name: "Home", kind: .adult)!
        sync.setLocation("smb://nas/share/OpenTubeX")
        await sync.waitForSync()

        app.library(for: adult.id).subscribe(channelA)
        // The change is still waiting for its delayed upload when the next sync starts.
        sync.sync()
        await sync.waitForSync()

        XCTAssertEqual(app.library(for: adult.id).subscriptions.map(\.id), [channelA.id], "A pull must not undo unsent changes")
        let library = await folder.files["Home/library.json"]
        XCTAssertTrue(String(decoding: try XCTUnwrap(library), as: UTF8.self).contains(channelA.id))
    }

    /// Channels added on the storage survived a sync only until this Apple TV had any unsent change:
    /// the next sync wrote its whole, older copy of every profile over them.
    func testUnsentChangesDontOverwriteEditsMadeOnTheStorage() async throws {
        let folder = MemoryFolder()
        let (app, sync) = make(folder)
        app.profiles.add(name: "Home", kind: .adult)
        app.profiles.add(name: "Kid", kind: .child)
        app.library(for: "Kid").subscribe(channelA)
        sync.setLocation("smb://nas/share/OpenTubeX")
        await sync.waitForSync()

        // A parent adds a channel by editing the file on the storage…
        let edited = try json(LibraryFile(subscriptions: [channelA, channelB], history: []))
        await folder.set("Kid/library.json", edited)
        // …while the Apple TV has an unrelated unsent change: an adult subscribed, and the kid unsubscribed from A.
        let channelC = Channel(id: "UCcccccccccccccccccccccc", name: "C")
        app.library(for: "Home").subscribe(channelC)
        app.library(for: "Kid").unsubscribe(channelA.id)
        sync.sync()
        await sync.waitForSync()

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let kidData = await folder.files["Kid/library.json"]
        let kid = try decoder.decode(LibraryFile.self, from: XCTUnwrap(kidData))
        XCTAssertEqual(kid.subscriptions.map(\.id), [channelB.id], "B from the storage stays, A removed here goes")
        let homeData = await folder.files["Home/library.json"]
        let home = try decoder.decode(LibraryFile.self, from: XCTUnwrap(homeData))
        XCTAssertEqual(home.subscriptions.map(\.id), [channelC.id])
        XCTAssertEqual(app.library(for: "Kid").subscriptions.map(\.id), [channelB.id])
    }

    func testMergeRules() {
        let c = Channel(id: "UCcccccccccccccccccccccc", name: "C")
        // Never synced: nothing is known to be removed, so both lists combine.
        XCTAssertEqual(StorageSync.merge(local: [channelA], base: nil, remote: [channelB]).map(\.id), [channelB.id, channelA.id])
        // Removed here, added on the storage, added here.
        XCTAssertEqual(StorageSync.merge(local: [c], base: [channelA.id], remote: [channelA, channelB]).map(\.id), [channelB.id, c.id])
        // No storage copy yet.
        XCTAssertEqual(StorageSync.merge(local: [channelA], base: nil, remote: nil).map(\.id), [channelA.id])
    }

    func testAvatarFileChoice() {
        XCTAssertEqual(StorageSync.avatarFile(in: ["library.json", "Avatar.JPG", "other.png"]), "Avatar.JPG")
        XCTAssertEqual(StorageSync.avatarFile(in: ["library.json", "me.heic"]), "me.heic")
        XCTAssertNil(StorageSync.avatarFile(in: ["a.png", "b.png"]), "Several pictures without avatar.* are ambiguous")
    }
}

@MainActor
final class StartOverTests: XCTestCase {
    /// A child's channel starts over once all its videos are watched; the reset must survive merging with the
    /// watched copies on network storage, and the history keeps its order.
    func testUnwatchedVideosWinOverWatchedCopiesOnTheStorage() {
        let library = LibraryStore(profileId: "Kid", defaults: UserDefaults(suiteName: "StartOver-\(UUID())")!)
        let channel = "UCaaaaaaaaaaaaaaaaaaaaaa"
        let first = Video(id: "first000001", title: "1", channelId: channel)
        let second = Video(id: "second00001", title: "2", channelId: channel)
        let other = Video(id: "other000001", title: "3", channelId: "UCbbbbbbbbbbbbbbbbbbbbbb")
        var watched = [second, first, other].enumerated().map { index, video in
            var video = video
            video.duration = 100
            return HistoryEntry(video: video, position: 100, watchedAt: Date(timeIntervalSince1970: TimeInterval(3_000 - index * 60)))
        }
        library.applyRemote(subscriptions: [], history: watched)
        watched = library.history
        let uploads = [second, first]
        XCTAssertTrue(PlaybackModel.allWatched(uploads) { library.historyEntry(for: $0.id)?.isFinished == true })
        XCTAssertFalse(PlaybackModel.allWatched([]) { _ in true }, "A channel that listed nothing isn't watched")
        let remote = watched

        library.markUnwatched(Set(uploads.map(\.id)))
        let merged = LibraryStore.mergedHistory(library.history, remote)

        XCTAssertEqual(merged.map(\.id), remote.map(\.id))
        XCTAssertEqual(merged.first { $0.id == first.id }?.isFinished, false)
        XCTAssertEqual(merged.first { $0.id == second.id }?.isFinished, false)
        XCTAssertEqual(merged.first { $0.id == other.id }?.isFinished, true)
        XCTAssertFalse(PlaybackModel.allWatched(uploads) { library.historyEntry(for: $0.id)?.isFinished == true })
    }
}

@MainActor
final class FavoritesTests: XCTestCase {
    private let a = Channel(id: "UCaaaaaaaaaaaaaaaaaaaaaa", name: "A")
    private let b = Channel(id: "UCbbbbbbbbbbbbbbbbbbbbbb", name: "B")

    func testFavoritesFollowSubscriptions() {
        let defaults = UserDefaults(suiteName: "Favorites-\(UUID())")!
        let library = LibraryStore(profileId: "Kid", defaults: defaults)
        library.subscribe(a)
        library.subscribe(b)
        library.toggleFavorite("UCcccccccccccccccccccccc")
        XCTAssertEqual(library.favorites, [], "Only subscribed channels can be favorites")
        library.toggleFavorite(b.id)
        library.toggleFavorite(a.id)
        XCTAssertEqual(library.favoriteChannels.map(\.id), [b.id, a.id], "Favorites keep the order they were added in")
        XCTAssertEqual(LibraryStore(profileId: "Kid", defaults: defaults).favorites, [b.id, a.id])
        library.unsubscribe(b.id)
        XCTAssertEqual(library.favorites, [a.id])
        library.toggleFavorite(a.id)
        XCTAssertEqual(library.favorites, [])
    }

    func testFavoritesMergeWithTheStorage() async throws {
        let folder = MemoryFolder()
        let defaults = UserDefaults(suiteName: "FavoritesSync-\(UUID())")!
        let app = AppModel(defaults: defaults)
        let sync = StorageSync(defaults: defaults) { _ in folder }
        sync.attach(app)
        app.profiles.add(name: "Kid", kind: .child)
        let library = app.library(for: "Kid")
        library.subscribe(a)
        library.subscribe(b)
        library.toggleFavorite(a.id)
        sync.setLocation("smb://nas/share/OpenTubeX")
        await sync.waitForSync()

        // Another Apple TV adds B to favorites while this one removes A.
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        await folder.set("Kid/library.json", try encoder.encode(LibraryFile(subscriptions: [a, b], history: [], favorites: [a.id, b.id])))
        library.toggleFavorite(a.id)
        sync.sync()
        await sync.waitForSync()
        XCTAssertEqual(library.favorites, [b.id])

        XCTAssertEqual(StorageSync.mergeIds(local: ["x"], base: nil, remote: ["y"]), ["y", "x"])
    }

    func testFavoriteVideosAreSavedPerProfile() {
        let defaults = UserDefaults(suiteName: "FavoriteVideos-\(UUID())")!
        let library = LibraryStore(profileId: "Kid", defaults: defaults)
        let first = Video(id: "aaaaaaaaaaa", title: "First", channelId: a.id, channelName: "A")
        let second = Video(id: "bbbbbbbbbbb", title: "Second")
        library.toggleFavoriteVideo(first)
        library.toggleFavoriteVideo(second)
        XCTAssertTrue(library.isFavoriteVideo(first.id))
        XCTAssertEqual(LibraryStore(profileId: "Kid", defaults: defaults).favoriteVideos, [first, second])
        XCTAssertEqual(LibraryStore(profileId: "Other", defaults: defaults).favoriteVideos, [])
        library.toggleFavoriteVideo(first)
        XCTAssertEqual(library.favoriteVideos, [second])
        library.erase()
        XCTAssertEqual(LibraryStore(profileId: "Kid", defaults: defaults).favoriteVideos, [])
    }

    func testFavoriteVideosMergeWithTheStorage() async throws {
        let folder = MemoryFolder()
        let defaults = UserDefaults(suiteName: "FavoriteVideosSync-\(UUID())")!
        let app = AppModel(defaults: defaults)
        let sync = StorageSync(defaults: defaults) { _ in folder }
        sync.attach(app)
        let added = Video(id: "khLwykVfYFw", title: "Added on the storage", channelName: "A")
        let kept = Video(id: "ccccccccccc", title: "Kept")
        let removed = Video(id: "ddddddddddd", title: "Removed here")
        // A file written by hand or by an older version of the app, with only some keys.
        await folder.set("Kid/library.json", Data(#"{"subscriptions": [], "history": [], "version": 1}"#.utf8))
        sync.setLocation("smb://nas/share/OpenTubeX")
        await sync.waitForSync()
        let library = app.library(for: "Kid")
        XCTAssertEqual(library.favoriteVideos, [])
        library.toggleFavoriteVideo(kept)
        library.toggleFavoriteVideo(removed)
        await sync.pushNow()

        // Someone adds a video to the file while this Apple TV removes another one.
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        await folder.set("Kid/library.json", try encoder.encode(LibraryFile(subscriptions: [], history: [],
                                                                            favoriteVideos: [kept, removed, added])))
        library.toggleFavoriteVideo(removed)
        await sync.pushNow()
        XCTAssertEqual(library.favoriteVideos, [kept, added])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try await folder.read("Kid/library.json")
        let file = try decoder.decode(LibraryFile.self, from: try XCTUnwrap(data))
        XCTAssertEqual(file.favoriteVideos, [kept, added])
    }
}
