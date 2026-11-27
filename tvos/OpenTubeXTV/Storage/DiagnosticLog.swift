import Foundation
import os
import UIKit

/// A short log of what the app did, kept on the device and copied to network storage, so a problem seen on an
/// Apple TV can be looked into later. It records launches, how the previous run ended, moves between the
/// foreground and the background, and failures. It never records PINs, keys or stream addresses.
///
/// The system writes no crash report when it ends an app with a signal like SIGPIPE, or for memory while it
/// is suspended, so the log notes at launch whether the previous run ended while the app was on screen.
final class DiagnosticLog: @unchecked Sendable {
    static let shared = DiagnosticLog()

    /// Network storage keeps the logs in a hidden folder, so it isn't taken for a profile.
    static let remoteFolder = ".logs"
    static let maximumSize = 512 * 1024

    private let queue = DispatchQueue(label: "org.opentubex.tv.diagnostics")
    private let logger = Logger(subsystem: "org.opentubex.tv", category: "diagnostics")
    private let defaults: UserDefaults
    let fileURL: URL
    private static let phaseKey = "diagnostics.phase"
    private static let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    /// The file size when it was last copied to network storage.
    private var uploadedSize: Int?

    init(defaults: UserDefaults = .standard, directory: URL? = nil) {
        self.defaults = defaults
        let folder = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Diagnostics", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fileURL = folder.appendingPathComponent("app.log")
    }

    /// Notes the launch and how the previous run ended.
    func launched() {
        let info = Bundle.main.infoDictionary
        let version = "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
        if let previous = defaults.string(forKey: Self.phaseKey) {
            switch previous {
            case "active", "inactive", "launching":
                log("The previous run ended unexpectedly while the app was \(previous) (a crash or the system ended it).")
            default:
                log("The previous run ended while the app was \(previous), likely closed by the system.")
            }
        }
        log("Launched version \(version) on tvOS \(UIDevice.current.systemVersion)")
        defaults.set("launching", forKey: Self.phaseKey)
    }

    /// Records the scene phase, which the next launch reads to tell how this run ended.
    func phase(_ name: String) {
        defaults.set(name, forKey: Self.phaseKey)
        log("Now \(name)")
    }

    func log(_ message: String) {
        logger.notice("\(message, privacy: .public)")
        let line = "\(Self.formatter.string(from: Date())) \(message)\n"
        queue.async { self.append(line) }
    }

    private func append(_ line: String) {
        let data = Data(line.utf8)
        guard let handle = try? FileHandle(forWritingTo: fileURL) else {
            try? data.write(to: fileURL)
            return
        }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()).map(Int.init) ?? 0
        try? handle.write(contentsOf: data)
        if size + data.count > Self.maximumSize { trim() }
    }

    /// Keeps the newer half when the file grows past its limit, starting at a whole line.
    private func trim() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        var kept = data.suffix(Self.maximumSize / 2)
        if let newline = kept.firstIndex(of: UInt8(ascii: "\n")) { kept = kept[(newline + 1)...] }
        try? Data(kept).write(to: fileURL, options: .atomic)
        uploadedSize = nil
    }

    /// The log, when it changed since the last copy to network storage.
    func pendingUpload() async -> Data? {
        await withCheckedContinuation { continuation in
            queue.async {
                let data = try? Data(contentsOf: self.fileURL)
                continuation.resume(returning: data.flatMap { $0.count == self.uploadedSize ? nil : $0 })
            }
        }
    }

    func uploaded(_ data: Data) {
        queue.async { self.uploadedSize = data.count }
    }

    /// The file name on network storage: the Apple TV's name, plus part of its ID in case two share one.
    @MainActor
    static var remoteName: String {
        let name = UIDevice.current.name.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|")).joined(separator: "-")
        let id = UIDevice.current.identifierForVendor?.uuidString.prefix(8) ?? "device"
        return "\(remoteFolder)/\(name) \(id).log"
    }
}
