import XCTest
@testable import OpenTubeXTV

final class StreamingTests: XCTestCase {
    /// Builds a version 0 `sidx` box with the given (size, duration) references.
    private func sidx(timescale: UInt32, firstOffset: UInt32, references: [(UInt32, UInt32)]) -> Data {
        var body = Data()
        func append(_ value: UInt32) { withUnsafeBytes(of: value.bigEndian) { body.append(contentsOf: $0) } }
        func append16(_ value: UInt16) { withUnsafeBytes(of: value.bigEndian) { body.append(contentsOf: $0) } }
        append(0) // version and flags
        append(1) // reference ID
        append(timescale)
        append(0) // earliest presentation time
        append(firstOffset)
        append16(0)
        append16(UInt16(references.count))
        for (size, duration) in references {
            append(size)
            append(duration)
            append(0x9000_0000)
        }
        var box = Data()
        withUnsafeBytes(of: UInt32(body.count + 8).bigEndian) { box.append(contentsOf: $0) }
        box.append(contentsOf: Array("sidx".utf8))
        return box + body
    }

    func testSegmentIndexOffsets() throws {
        let data = sidx(timescale: 1000, firstOffset: 10, references: [(5000, 5005), (7000, 4000)])
        let segments = try SegmentIndex.parse(data, indexEnd: 799)
        XCTAssertEqual(segments, [
            MediaSegment(offset: 810, length: 5000, duration: 5.005),
            MediaSegment(offset: 5810, length: 7000, duration: 4)
        ])
    }

    func testSegmentIndexRejectsOtherBoxesAndTruncation() {
        XCTAssertThrowsError(try SegmentIndex.parse(Data("....moof........".utf8), indexEnd: 0))
        let data = sidx(timescale: 1000, firstOffset: 0, references: [(1, 1), (2, 2)])
        XCTAssertThrowsError(try SegmentIndex.parse(data.dropLast(4), indexEnd: 0))
    }

    func testMediaPlaylistUsesByteRanges() {
        let url = URL(string: "https://example.googlevideo.com/videoplayback?itag=299&a=1")!
        let playlist = HLSBuilder.media(url: url, initRange: 0...740, segments: [
            MediaSegment(offset: 2250, length: 1000, duration: 5.2),
            MediaSegment(offset: 3250, length: 900, duration: 4.1)
        ])
        let lines = playlist.split(separator: "\n").map(String.init)
        XCTAssertTrue(lines.contains("#EXT-X-TARGETDURATION:6"))
        XCTAssertTrue(lines.contains("#EXT-X-MAP:URI=\"\(url.absoluteString)\",BYTERANGE=\"741@0\""))
        XCTAssertTrue(lines.contains("#EXT-X-BYTERANGE:1000@2250"))
        XCTAssertTrue(lines.contains("#EXT-X-BYTERANGE:900@3250"))
        XCTAssertEqual(lines.last, "#EXT-X-ENDLIST")
    }

    func testStreamLoaderPicksPlayableFormats() throws {
        func format(_ itag: Int, _ mime: String, _ codecs: String, bitrate: Int, height: Int? = nil,
                    isDefault: Bool = true, drc: Bool = false) -> InnerTubeParsing.StreamFormat {
            .init(itag: itag, url: URL(string: "https://example.com/\(itag)")!, mimeType: mime, codecs: codecs,
                  bitrate: bitrate, width: height.map { $0 * 16 / 9 }, height: height, fps: 30, qualityLabel: nil,
                  initRange: 0...10, indexRange: 11...20, contentLength: nil, isDefaultAudio: isDefault, isDrc: drc)
        }
        let loader = try StreamLoader(formats: [
            format(299, "video/mp4", "avc1.64002A", bitrate: 6_000_000, height: 1080),
            format(303, "video/webm", "vp09.00.41.08", bitrate: 4_000_000, height: 1080),
            format(399, "video/mp4", "av01.0.09M.08", bitrate: 4_000_000, height: 1080),
            format(136, "video/mp4", "avc1.4D401F", bitrate: 2_000_000, height: 720),
            format(140, "audio/mp4", "mp4a.40.2", bitrate: 130_000, drc: true),
            format(140, "audio/mp4", "mp4a.40.2", bitrate: 129_000),
            format(251, "audio/webm", "opus", bitrate: 160_000)
        ])
        XCTAssertEqual(loader.heights, [1080, 720])
        XCTAssertThrowsError(try StreamLoader(formats: [format(303, "video/webm", "vp09", bitrate: 1)]))
    }

    func testAudioIsTheUploadedTrackUnlessTranslationIsOn() throws {
        func audio(_ id: Int, content: String, isDefault: Bool, drc: Bool = false) -> InnerTubeParsing.StreamFormat {
            .init(itag: 140, url: URL(string: "https://example.com/\(id)")!, mimeType: "audio/mp4", codecs: "mp4a.40.2",
                  bitrate: 130_000 + id, width: nil, height: nil, fps: nil, qualityLabel: nil, initRange: 0...10,
                  indexRange: 11...20, contentLength: nil, isDefaultAudio: isDefault, isDrc: drc, audioContent: content)
        }
        let video = InnerTubeParsing.StreamFormat(itag: 136, url: URL(string: "https://example.com/v")!, mimeType: "video/mp4",
                                                  codecs: "avc1.4D401F", bitrate: 2_000_000, width: 1280, height: 720, fps: 30,
                                                  qualityLabel: nil, initRange: 0...10, indexRange: 11...20, contentLength: nil,
                                                  isDefaultAudio: true, isDrc: false)
        // YouTube makes the dub in the app's language the default track.
        let formats = [video, audio(1, content: "dubbed-auto", isDefault: true), audio(2, content: "original", isDefault: false),
                       audio(3, content: "original", isDefault: false, drc: true)]
        XCTAssertEqual(try StreamLoader(formats: formats, translated: false).audio.url.lastPathComponent, "2")
        XCTAssertEqual(try StreamLoader(formats: formats, translated: true).audio.url.lastPathComponent, "1")
    }
}

final class VideoHelperTests: XCTestCase {
    func testAddressAndKey() {
        let key = "abcDEF0123456789"
        XCTAssertEqual(VideoHelper.configuration(address: "192.168.1.10:8282", key: key)?.endpoint.absoluteString,
                       "http://192.168.1.10:8282/companion", "Invidious companion serves its API under /companion")
        XCTAssertEqual(VideoHelper.configuration(address: "https://helper.example/custom/?x=1", key: key)?.endpoint.absoluteString,
                       "https://helper.example/custom")
        XCTAssertNil(VideoHelper.configuration(address: "ftp://192.168.1.10", key: key))
        XCTAssertNil(VideoHelper.configuration(address: "http://192.168.1.10:8282", key: "short"))
        XCTAssertNil(VideoHelper.configuration(address: "http://192.168.1.10:8282", key: "abcDEF012345678!"), "The key goes into a header")
    }
}

final class NextVideoTests: XCTestCase {
    func testNextIsTheFollowingOlderPlayableUpload() {
        let uploads = ["new", "current", "watched", "older", "oldest"].map { Video(id: $0, title: $0) }
        let playable: (Video) -> Bool = { $0.id != "watched" }
        XCTAssertEqual(PlaybackModel.next(after: "current", in: uploads, where: playable)?.id, "older", "Watched videos are skipped")
        XCTAssertEqual(PlaybackModel.next(after: "oldest", in: uploads, where: playable)?.id, "new", "After the oldest, the newest")
        XCTAssertEqual(PlaybackModel.next(after: "unlisted", in: uploads, where: playable)?.id, "new")
        XCTAssertNil(PlaybackModel.next(after: "current", in: uploads, where: { _ in false }))
    }
}
