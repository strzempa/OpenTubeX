import Foundation

/// One fragment of a fragmented MP4 stream, as listed in its `sidx` box.
struct MediaSegment: Equatable {
    var offset: Int
    var length: Int
    var duration: Double
}

enum SegmentIndex {
    enum ParseError: Error, Equatable {
        case notASegmentIndex
        case truncated
        case nestedIndex
    }

    /// Parses an ISO BMFF `sidx` box. `indexEnd` is the stream offset of the box's last byte:
    /// the first segment starts right after it, plus the box's `first_offset`.
    static func parse(_ data: Data, indexEnd: Int) throws -> [MediaSegment] {
        let bytes = [UInt8](data)
        guard bytes.count >= 12, String(bytes: bytes[4..<8], encoding: .ascii) == "sidx" else {
            throw ParseError.notASegmentIndex
        }
        var position = 8
        func read(_ count: Int) throws -> UInt64 {
            guard position + count <= bytes.count else { throw ParseError.truncated }
            var value: UInt64 = 0
            for byte in bytes[position..<position + count] { value = value << 8 | UInt64(byte) }
            position += count
            return value
        }
        let version = try read(1)
        _ = try read(3) // flags
        _ = try read(4) // reference ID
        let timescale = Double(try read(4))
        guard timescale > 0 else { throw ParseError.notASegmentIndex }
        let firstOffset: UInt64
        if version == 0 {
            _ = try read(4) // earliest presentation time
            firstOffset = try read(4)
        } else {
            _ = try read(8)
            firstOffset = try read(8)
        }
        _ = try read(2) // reserved
        let count = Int(try read(2))

        var segments: [MediaSegment] = []
        segments.reserveCapacity(count)
        var offset = indexEnd + 1 + Int(firstOffset)
        for _ in 0..<count {
            let reference = try read(4)
            let duration = try read(4)
            _ = try read(4) // stream access point
            // A set reference type points at another sidx box; YouTube streams never nest them.
            guard reference >> 31 == 0 else { throw ParseError.nestedIndex }
            let size = Int(reference & 0x7FFF_FFFF)
            segments.append(MediaSegment(offset: offset, length: size, duration: Double(duration) / timescale))
            offset += size
        }
        return segments
    }
}

/// Writes HLS playlists that point straight at YouTube's adaptive MP4 streams with byte ranges,
/// so AVPlayer can switch qualities on its own.
enum HLSBuilder {
    struct Variant: Equatable {
        var uri: String
        var bandwidth: Int
        var codecs: String
        var width: Int?
        var height: Int?
        var frameRate: Int?
    }

    static func master(variants: [Variant], audioUri: String, audioCodecs: String) -> String {
        var lines = [
            "#EXTM3U",
            "#EXT-X-VERSION:7",
            "#EXT-X-INDEPENDENT-SEGMENTS",
            "#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"audio\",NAME=\"Audio\",DEFAULT=YES,AUTOSELECT=YES,URI=\"\(audioUri)\""
        ]
        for variant in variants {
            var attributes = [
                "BANDWIDTH=\(variant.bandwidth)",
                "CODECS=\"\(variant.codecs),\(audioCodecs)\""
            ]
            if let width = variant.width, let height = variant.height {
                attributes.append("RESOLUTION=\(width)x\(height)")
            }
            if let frameRate = variant.frameRate {
                attributes.append("FRAME-RATE=\(String(format: "%.3f", Double(frameRate)))")
            }
            attributes.append("AUDIO=\"audio\"")
            lines.append("#EXT-X-STREAM-INF:" + attributes.joined(separator: ","))
            lines.append(variant.uri)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func media(url: URL, initRange: ClosedRange<Int>, segments: [MediaSegment]) -> String {
        let target = Int((segments.map(\.duration).max() ?? 1).rounded(.up))
        let link = url.absoluteString
        var lines = [
            "#EXTM3U",
            "#EXT-X-VERSION:7",
            "#EXT-X-TARGETDURATION:\(max(target, 1))",
            "#EXT-X-MEDIA-SEQUENCE:0",
            "#EXT-X-PLAYLIST-TYPE:VOD",
            "#EXT-X-INDEPENDENT-SEGMENTS",
            "#EXT-X-MAP:URI=\"\(link)\",BYTERANGE=\"\(initRange.count)@\(initRange.lowerBound)\""
        ]
        for segment in segments {
            lines.append("#EXTINF:\(String(format: "%.3f", segment.duration)),")
            lines.append("#EXT-X-BYTERANGE:\(segment.length)@\(segment.offset)")
            lines.append(link)
        }
        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n") + "\n"
    }
}
