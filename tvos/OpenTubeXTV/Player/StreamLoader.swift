import AVFoundation
import Foundation

/// Serves generated HLS playlists to AVPlayer through a custom URL scheme. Media segments keep their
/// `https` URLs, so AVPlayer downloads them from YouTube directly.
final class StreamLoader: NSObject, AVAssetResourceLoaderDelegate {
    static let scheme = "otx-hls"

    private let video: [InnerTubeParsing.StreamFormat]
    private(set) var audio: InnerTubeParsing.StreamFormat
    private let client: YouTubeClient
    private let queue = DispatchQueue(label: "org.opentubex.tv.stream-loader")
    private var playlists: [String: String] = [:]

    /// Picks the H.264 video streams and the best AAC audio track that AVPlayer can play. With `translated` off, the
    /// audio is the track the video was uploaded with; otherwise it's the one YouTube picks for the app's language,
    /// often an AI dub.
    init(formats: [InnerTubeParsing.StreamFormat], translated: Bool = AppSettings.translatesYouTube,
         client: YouTubeClient = .shared) throws {
        var seen = Set<Int>()
        let video = formats
            .filter { $0.isVideo && $0.mimeType == "video/mp4" && $0.codecs.hasPrefix("avc1") }
            .filter { seen.insert($0.itag).inserted }
            .sorted { $0.bitrate < $1.bitrate }
        let audioCandidates = formats.filter { $0.isAudio && $0.mimeType == "audio/mp4" && $0.codecs.hasPrefix("mp4a") }
        let original = translated ? [] : audioCandidates.filter { $0.isOriginalAudio && !$0.isDrc }
        let preferred = original.isEmpty ? audioCandidates.filter { $0.isDefaultAudio && !$0.isDrc } : original
        let audio = preferred.max { $0.bitrate < $1.bitrate } ?? audioCandidates.max { $0.bitrate < $1.bitrate }
        guard !video.isEmpty, let audio else { throw YouTubeClient.ClientError.noStreams }
        self.video = video
        self.audio = audio
        if let content = audio.audioContent {
            DiagnosticLog.shared.log("Playing the \(content) audio track, translation \(translated ? "on" : "off")")
        }
        self.client = client
        super.init()
    }

    /// The tallest video stream, for the quality menu.
    var heights: [Int] { Array(Set(video.compactMap(\.height))).sorted(by: >) }

    func makeAsset() -> AVURLAsset {
        let asset = AVURLAsset(url: URL(string: "\(Self.scheme)://stream/master.m3u8")!)
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    private func masterPlaylist() -> String {
        let variants = video.map { format in
            HLSBuilder.Variant(
                uri: "\(Self.scheme)://stream/video-\(format.itag).m3u8",
                bandwidth: max(format.bitrate, 1) + audio.bitrate,
                codecs: format.codecs,
                width: format.width,
                height: format.height,
                frameRate: format.fps
            )
        }
        return HLSBuilder.master(variants: variants, audioUri: "\(Self.scheme)://stream/audio.m3u8", audioCodecs: audio.codecs)
    }

    private func format(for name: String) -> InnerTubeParsing.StreamFormat? {
        if name == "audio.m3u8" { return audio }
        guard name.hasPrefix("video-"), let itag = Int(name.dropFirst(6).dropLast(5)) else { return nil }
        return video.first { $0.itag == itag }
    }

    // MARK: AVAssetResourceLoaderDelegate

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard let url = loadingRequest.request.url, url.scheme == Self.scheme else { return false }
        let name = url.lastPathComponent
        if name == "master.m3u8" {
            respond(loadingRequest, with: masterPlaylist())
            return true
        }
        if let cached = playlists[name] {
            respond(loadingRequest, with: cached)
            return true
        }
        guard let format = format(for: name) else {
            loadingRequest.finishLoading(with: URLError(.fileDoesNotExist))
            return true
        }
        Task {
            do {
                let index = try await client.bytes(format.url, range: format.indexRange)
                let segments = try SegmentIndex.parse(index, indexEnd: format.indexRange.upperBound)
                let playlist = HLSBuilder.media(url: format.url, initRange: format.initRange, segments: segments)
                queue.async {
                    self.playlists[name] = playlist
                    self.respond(loadingRequest, with: playlist)
                }
            } catch {
                queue.async { loadingRequest.finishLoading(with: error) }
            }
        }
        return true
    }

    private func respond(_ request: AVAssetResourceLoadingRequest, with playlist: String) {
        guard !request.isCancelled, !request.isFinished else { return }
        let data = Data(playlist.utf8)
        if let info = request.contentInformationRequest {
            info.contentType = "public.m3u-playlist"
            info.contentLength = Int64(data.count)
            info.isByteRangeAccessSupported = false
        }
        request.dataRequest?.respond(with: data)
        request.finishLoading()
    }
}
