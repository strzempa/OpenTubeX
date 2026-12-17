import XCTest
@testable import OpenTubeXTV

final class ParsingTests: XCTestCase {
    private func json(_ text: String) -> [String: Any] {
        try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any]
    }

    func testSearchVideosSkipsShortsAndReadsContinuation() {
        let response = json("""
        {"contents":{"sectionListRenderer":{"contents":[
          {"itemSectionRenderer":{"contents":[
            {"videoRenderer":{"videoId":"vid00000001","title":{"runs":[{"text":"First video"}]},
              "lengthText":{"simpleText":"1:02:03"},"viewCountText":{"simpleText":"1,234 views"},
              "publishedTimeText":{"simpleText":"2 days ago"},
              "ownerText":{"runs":[{"text":"Channel A","navigationEndpoint":{"browseEndpoint":{"browseId":"UCaaaaaaaaaaaaaaaaaaaaaa"}}}]}}},
            {"reelShelfRenderer":{"items":[{"videoRenderer":{"videoId":"short000001","title":{"simpleText":"Short"}}}]}},
            {"videoRenderer":{"videoId":"short000002","title":{"simpleText":"Short in results"},
              "navigationEndpoint":{"reelWatchEndpoint":{"videoId":"short000002"}}}},
            {"videoRenderer":{"videoId":"vid00000002","title":{"simpleText":"Live now"},
              "badges":[{"metadataBadgeRenderer":{"style":"BADGE_STYLE_TYPE_LIVE_NOW"}}]}}
          ]}},
          {"continuationItemRenderer":{"continuationEndpoint":{"continuationCommand":{"token":"NEXT","request":"CONTINUATION_REQUEST_TYPE_SEARCH"}}}}
        ]}}}
        """)
        let page = InnerTubeParsing.videos(response)
        XCTAssertEqual(page.items.map(\.id), ["vid00000001", "short000002", "vid00000002"])
        XCTAssertEqual(page.items.map { $0.isShort == true }, [false, true, false])
        XCTAssertEqual(page.items[0].duration, 3723)
        XCTAssertEqual(page.items[0].channelId, "UCaaaaaaaaaaaaaaaaaaaaaa")
        XCTAssertEqual(page.items[0].channelName, "Channel A")
        XCTAssertTrue(page.items[2].isLive)
        XCTAssertEqual(page.continuation, "NEXT")
    }

    func testChannelLockupsAndMetadata() {
        let response = json("""
        {"metadata":{"channelMetadataRenderer":{"title":"Channel A","externalId":"UCaaaaaaaaaaaaaaaaaaaaaa",
          "avatar":{"thumbnails":[{"url":"https://yt3.googleusercontent.com/a=s900","width":900}]}}},
         "contents":[{"richItemRenderer":{"content":{"lockupViewModel":{"contentId":"vid00000003",
          "contentType":"LOCKUP_CONTENT_TYPE_VIDEO",
          "contentImage":{"thumbnailViewModel":{"overlays":[{"thumbnailBottomOverlayViewModel":{"badges":[{"thumbnailBadgeViewModel":{"text":"4:16"}}]}}]}},
          "metadata":{"lockupMetadataViewModel":{"title":{"content":"Third video"},
            "metadata":{"contentMetadataViewModel":{"metadataRows":[{"metadataParts":[{"text":{"content":"25K views"}},{"text":{"content":"23 hours ago"}}]}]}}}}}}}},
          {"richItemRenderer":{"content":{"lockupViewModel":{"contentId":"PL123","contentType":"LOCKUP_CONTENT_TYPE_PLAYLIST",
            "metadata":{"lockupMetadataViewModel":{"title":{"content":"A playlist"}}}}}}}]}
        """)
        let channel = InnerTubeParsing.channelMetadata(response)
        XCTAssertEqual(channel?.name, "Channel A")
        XCTAssertEqual(channel?.thumbnail, URL(string: "https://yt3.googleusercontent.com/a=s900"))
        let page = InnerTubeParsing.videos(response)
        XCTAssertEqual(page.items.count, 1)
        XCTAssertEqual(page.items[0].duration, 256)
        XCTAssertEqual(page.items[0].viewCountText, "25K views")
        XCTAssertEqual(page.items[0].publishedText, "23 hours ago")
    }

    func testChannelLiveTabAndTranslatedLiveBadge() {
        let response = json("""
        {"contents":{"twoColumnBrowseResultsRenderer":{"tabs":[
          {"tabRenderer":{"title":"Wideo","endpoint":{"commandMetadata":{"webCommandMetadata":{"url":"/@channel/videos"}}}}},
          {"tabRenderer":{"title":"Na żywo","selected":true,"endpoint":{"commandMetadata":{"webCommandMetadata":{"url":"/@channel/streams"}}},
           "content":{"richGridRenderer":{"contents":[
            {"richItemRenderer":{"content":{"lockupViewModel":{"contentId":"vid00000004","contentType":"LOCKUP_CONTENT_TYPE_VIDEO",
             "contentImage":{"thumbnailViewModel":{"overlays":[{"thumbnailBottomOverlayViewModel":{"badges":[
               {"thumbnailBadgeViewModel":{"text":"NA ŻYWO","badgeStyle":"THUMBNAIL_OVERLAY_BADGE_STYLE_LIVE"}}]}}]}},
             "metadata":{"lockupMetadataViewModel":{"title":{"content":"On now"},
               "metadata":{"contentMetadataViewModel":{"metadataRows":[{"metadataParts":[{"text":{"content":"168 oglądających"}}]}]}}}}}}}},
            {"richItemRenderer":{"content":{"lockupViewModel":{"contentId":"vid00000005","contentType":"LOCKUP_CONTENT_TYPE_VIDEO",
             "contentImage":{"thumbnailViewModel":{"overlays":[{"thumbnailBottomOverlayViewModel":{"badges":[
               {"thumbnailBadgeViewModel":{"text":"1:02:03"}}]}}]}},
             "metadata":{"lockupMetadataViewModel":{"title":{"content":"Streamed before"}}}}}}}]}}}}]}}}
        """)
        let tabs = InnerTubeParsing.channelTabs(response)
        XCTAssertEqual(tabs.all, ["videos", "streams"])
        XCTAssertEqual(tabs.selected, "streams")
        let page = InnerTubeParsing.videos(response)
        XCTAssertEqual(page.items.map(\.isLive), [true, false])
        XCTAssertEqual(page.items[0].viewCountText, "168 oglądających")
        XCTAssertNil(page.items[0].publishedText)
    }

    func testPlayerKeepsOnlyDirectUrlsAndReportsErrors() {
        let ok = InnerTubeParsing.player(json("""
        {"playabilityStatus":{"status":"OK"},
         "videoDetails":{"videoId":"vid00000001","title":"T","author":"A","channelId":"UCaaaaaaaaaaaaaaaaaaaaaa","lengthSeconds":"635"},
         "streamingData":{"adaptiveFormats":[
           {"itag":299,"url":"https://example.com/v","mimeType":"video/mp4; codecs=\\"avc1.64002A\\"","bitrate":6900000,
            "width":1920,"height":1080,"fps":60,"initRange":{"start":"0","end":"741"},"indexRange":{"start":"742","end":"2249"}},
           {"itag":140,"signatureCipher":"s=abc&url=x","mimeType":"audio/mp4; codecs=\\"mp4a.40.2\\"",
            "initRange":{"start":"0","end":"722"},"indexRange":{"start":"723","end":"1522"}}]}}
        """))
        XCTAssertNil(ok.playabilityError)
        XCTAssertEqual(ok.video.duration, 635)
        XCTAssertEqual(ok.formats.map(\.itag), [299])
        XCTAssertEqual(ok.formats[0].codecs, "avc1.64002A")
        XCTAssertEqual(ok.formats[0].indexRange, 742...2249)
        XCTAssertNil(ok.formats[0].audioContent)
        XCTAssertEqual(InnerTubeParsing.audioContent(of: URL(string: "https://example.com/a?itag=140&xtags=acont%3Doriginal%3Alang%3Den")!), "original")
        XCTAssertEqual(InnerTubeParsing.audioContent(of: URL(string: "https://example.com/a?xtags=acont%3Ddubbed-auto%3Alang%3Dpl")!), "dubbed-auto")

        let blocked = InnerTubeParsing.player(json("""
        {"playabilityStatus":{"status":"LOGIN_REQUIRED","reason":"Sign in to confirm your age"}}
        """))
        XCTAssertEqual(blocked.playabilityError, "Sign in to confirm your age")
    }

    func testApproximateDateFromChannelPage() {
        let now = Date(timeIntervalSince1970: 1_000_000_000)
        XCTAssertEqual(InnerTubeParsing.approximateDate("1 day ago", now: now), now.addingTimeInterval(-86400))
        XCTAssertEqual(InnerTubeParsing.approximateDate("Streamed 2 weeks ago", now: now), now.addingTimeInterval(-14 * 86400))
        XCTAssertEqual(InnerTubeParsing.approximateDate("3 hours ago", now: now), now.addingTimeInterval(-3 * 3600))
        XCTAssertNil(InnerTubeParsing.approximateDate("108K views", now: now))
        XCTAssertNil(InnerTubeParsing.approximateDate("1 dzień temu", now: now))
    }

    @MainActor
    func testFeedKeepsVideosOfChannelsThatFailedToLoad() {
        let old = Date(timeIntervalSince1970: 1000), new = Date(timeIntervalSince1970: 2000)
        let previous = [
            Video(id: "keptVideo01", title: "Kept", channelId: "UCfailed", published: old),
            Video(id: "replaced001", title: "Old", channelId: "UCloaded", published: old),
        ]
        let results = [
            FeedModel.ChannelResult(channelId: "UCfailed", videos: nil, feedError: "HTTP 404", channelPageError: "HTTP 500"),
            FeedModel.ChannelResult(channelId: "UCloaded", videos: [Video(id: "fresh000001", title: "New", channelId: "UCloaded", published: new)],
                                    feedError: "HTTP 404"),
        ]
        XCTAssertEqual(FeedModel.merge(results, keeping: previous).map(\.id), ["fresh000001", "keptVideo01"])
    }

    func testChannelFeed() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns:yt="http://www.youtube.com/xml/schemas/2015" xmlns:media="http://search.yahoo.com/mrss/" xmlns="http://www.w3.org/2005/Atom">
         <yt:channelId>aaaaaaaaaaaaaaaaaaaaaa</yt:channelId>
         <title>Channel &amp; Co</title>
         <author><name>Channel &amp; Co</name></author>
         <published>2010-01-01T00:00:00+00:00</published>
         <entry>
          <yt:videoId>short000001</yt:videoId>
          <yt:channelId>UCaaaaaaaaaaaaaaaaaaaaaa</yt:channelId>
          <title>A short</title>
          <link rel="alternate" href="https://www.youtube.com/shorts/short000001"/>
          <published>2026-11-21T10:00:00+00:00</published>
         </entry>
         <entry>
          <yt:videoId>vid00000001</yt:videoId>
          <link rel="alternate" href="https://www.youtube.com/watch?v=vid00000001"/>
          <yt:channelId>UCaaaaaaaaaaaaaaaaaaaaaa</yt:channelId>
          <title>New upload</title>
          <author><name>Channel &amp; Co</name></author>
          <published>2026-11-20T10:00:00+00:00</published>
          <media:group><media:title>New upload</media:title><media:community><media:statistics views="1500"/></media:community></media:group>
         </entry>
        </feed>
        """
        let feed = ChannelFeedParser.parse(Data(xml.utf8))
        XCTAssertEqual(feed.channel, Channel(id: "UCaaaaaaaaaaaaaaaaaaaaaa", name: "Channel & Co"))
        XCTAssertEqual(feed.videos.map(\.id), ["short000001", "vid00000001"])
        XCTAssertEqual(feed.videos.map(\.isShort), [true, false], "Shorts link to /shorts/")
        let upload = feed.videos[1]
        XCTAssertEqual(upload.title, "New upload")
        XCTAssertEqual(upload.channelName, "Channel & Co")
        XCTAssertEqual(upload.published, ISO8601DateFormatter().date(from: "2026-11-20T10:00:00Z"))
    }

    func testHttpRequestParsing() {
        let raw = "POST /api/import?mode=replace HTTP/1.1\r\nHost: 192.168.1.20:8080\r\nX-OpenTubeX-TV: 1\r\nContent-Length: 5\r\n\r\nhel"
        XCTAssertEqual(HTTPRequest.parse(Data(raw.utf8)), .incomplete)
        guard case .complete(let request) = HTTPRequest.parse(Data((raw + "lo").utf8)) else { return XCTFail() }
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.path, "/api/import")
        XCTAssertEqual(request.query["mode"], "replace")
        XCTAssertEqual(request.header("x-opentubex-tv"), "1")
        XCTAssertEqual(request.body, Data("hello".utf8))
        let huge = "POST / HTTP/1.1\r\nContent-Length: \(HTTPRequest.maximumBodySize + 1)\r\n\r\n"
        XCTAssertEqual(HTTPRequest.parse(Data(huge.utf8)), .tooLarge)
    }

}

