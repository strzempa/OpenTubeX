import XCTest
@testable import OpenTubeXTV

final class ImportTests: XCTestCase {
    private let idA = "UCaaaaaaaaaaaaaaaaaaaaaa"
    private let idB = "UCbbbbbbbbbbbbbbbbbbbb-_"

    func testTakeoutCsvWithQuotedTitles() throws {
        let csv = "Channel Id,Channel Url,Channel Title\r\n" +
            "\(idA),http://www.youtube.com/channel/\(idA),\"Cooking, \"\"Fast\"\" & Easy\"\r\n" +
            "\(idB),http://www.youtube.com/channel/\(idB),\r\n"
        let result = try SubscriptionImport.parse(Data(("\u{FEFF}" + csv).utf8))
        XCTAssertEqual(result.channels.map(\.id), [idA, idB])
        XCTAssertEqual(result.channels[0].name, "Cooking, \"Fast\" & Easy")
        // A channel without a title keeps its ID as the name until the feed fills it in.
        XCTAssertEqual(result.channels[1].name, idB)
    }

    func testOpml() throws {
        let opml = """
        <?xml version="1.0"?><opml version="1.1"><body><outline text="YouTube Subscriptions">
        <outline text="Channel A" title="Channel A" type="rss" xmlUrl="https://www.youtube.com/feeds/videos.xml?channel_id=\(idA)"/>
        <outline text="Other" type="rss" xmlUrl="https://example.com/feed.xml"/>
        </outline></body></opml>
        """
        let result = try SubscriptionImport.parse(Data(opml.utf8))
        XCTAssertEqual(result.channels, [Channel(id: idA, name: "Channel A")])
    }

    func testNewPipeWithHandleLinks() throws {
        let json = """
        {"app_version":"0.27","subscriptions":[
          {"service_id":0,"url":"https://www.youtube.com/channel/\(idA)","name":"A"},
          {"service_id":0,"url":"https://www.youtube.com/@Some.Handle","name":"B"},
          {"service_id":1,"url":"https://soundcloud.com/x","name":"C"}]}
        """
        let result = try SubscriptionImport.parse(Data(json.utf8))
        XCTAssertEqual(result.channels.map(\.id), [idA])
        XCTAssertEqual(result.unresolved, [URL(string: "https://www.youtube.com/@Some.Handle")!])
    }

    func testOpenTubeXProfilesDatabase() throws {
        // One JSON object per line; channels appear in several profiles.
        let db = """
        {"name":"All Channels","subscriptions":[{"id":"\(idA)","name":"A","thumbnail":"https://yt3.ggpht.com/a"},{"id":"\(idB)","name":"B","thumbnail":null}],"_id":"allChannels"}
        {"name":"Music","subscriptions":[{"id":"\(idA)","name":"A"}],"_id":"x1"}
        """
        let result = try SubscriptionImport.parse(Data(db.utf8))
        XCTAssertEqual(result.channels.map(\.id), [idA, idB])
        XCTAssertEqual(result.channels[0].thumbnail, URL(string: "https://yt3.ggpht.com/a"))
    }

    func testYouTubeDataApiJson() throws {
        let json = """
        [{"snippet":{"title":"A","resourceId":{"kind":"youtube#channel","channelId":"\(idA)"},"thumbnails":{"default":{"url":"https://yt3.ggpht.com/a"}}}}]
        """
        XCTAssertEqual(try SubscriptionImport.parse(Data(json.utf8)).channels.map(\.id), [idA])
    }

    func testPlainLinks() throws {
        let text = """
        https://www.youtube.com/channel/\(idA)/videos
        youtube.com/@handle_one
        @another-handle
        https://m.youtube.com/c/LegacyName/featured
        https://www.youtube.com/user/OldUser
        \(idB)
        https://example.com/@not-youtube
        https://www.youtube.com/watch?v=dQw4w9WgXcQ
        """
        let result = try SubscriptionImport.parse(Data(text.utf8))
        XCTAssertEqual(result.channels.map(\.id), [idA, idB])
        XCTAssertEqual(result.unresolved.map(\.absoluteString), [
            "https://www.youtube.com/@handle_one",
            "https://www.youtube.com/@another-handle",
            "https://www.youtube.com/c/LegacyName",
            "https://www.youtube.com/user/OldUser"
        ])
    }

    func testRejectsFilesWithoutChannels() {
        XCTAssertThrowsError(try SubscriptionImport.parse(Data("hello world".utf8)))
        XCTAssertThrowsError(try SubscriptionImport.parse(Data("{\"subscriptions\":[]}".utf8)))
        XCTAssertThrowsError(try SubscriptionImport.parse(Data()))
    }

    @MainActor
    func testMergeKeepsExistingAndFillsMissingNames() {
        let defaults = UserDefaults(suiteName: "ImportTests-\(UUID())")!
        let store = LibraryStore(profileId: "p1", defaults: defaults)
        store.subscribe(Channel(id: idA, name: idA))
        let added = store.merge([Channel(id: idA, name: "A"), Channel(id: idB, name: "B")])
        XCTAssertEqual(added, 1)
        XCTAssertEqual(store.subscriptions.map(\.name), ["A", "B"])
        // Survives a restart.
        XCTAssertEqual(LibraryStore(profileId: "p1", defaults: defaults).subscriptions.map(\.id), [idA, idB])
        // Another profile keeps its own list.
        XCTAssertEqual(LibraryStore(profileId: "p2", defaults: defaults).subscriptions, [])
    }
}
