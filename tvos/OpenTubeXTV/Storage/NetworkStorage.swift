import AMSMB2
import Foundation

/// Files in a folder on network storage. A protocol so tests can use memory instead of a server.
protocol RemoteFolder: Sendable {
    /// The file's contents, or nil when it doesn't exist.
    func read(_ path: String) async throws -> Data?
    /// Writes a file, creating its folder when needed.
    func write(_ data: Data, to path: String) async throws
    /// The entries of a folder ("" for the top), or none when it doesn't exist. Hidden entries are left out.
    func entries(_ folder: String) async throws -> [RemoteEntry]
    func move(_ path: String, to destination: String) async throws
}

struct RemoteEntry: Equatable, Sendable {
    var name: String
    var isFolder: Bool
}

/// Where profiles and libraries are kept: `smb://host/share/folder`, opened as a guest.
struct StorageLocation: Equatable {
    var host: String
    var share: String
    var folder: String

    init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme?.lowercased() == "smb", let host = url.host, !host.isEmpty else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard let share = parts.first else { return nil }
        self.host = host
        self.share = share
        folder = parts.dropFirst().joined(separator: "/")
    }

    var description: String {
        "smb://\(host)/\(share)" + (folder.isEmpty ? "" : "/\(folder)")
    }
}

/// A folder on an SMB share, read and written as a guest.
actor SMBFolder: RemoteFolder {
    private let location: StorageLocation
    private var manager: SMB2Manager?

    init(_ location: StorageLocation) {
        self.location = location
    }

    private func path(_ name: String) -> String {
        [location.folder, name].filter { !$0.isEmpty }.joined(separator: "/")
    }

    private func connected() async throws -> SMB2Manager {
        if let manager { return manager }
        guard let url = URL(string: "smb://\(location.host)"),
              let manager = SMB2Manager(url: url, credential: nil) else { throw URLError(.badURL) }
        manager.timeout = 10
        try await manager.connectShare(name: location.share)
        self.manager = manager
        return manager
    }

    /// Runs an operation, reconnecting once if the connection dropped since the last call.
    private func withConnection<T>(_ operation: (SMB2Manager) async throws -> T) async throws -> T {
        do {
            return try await operation(try await connected())
        } catch let error as POSIXError where error.code == .ENOENT {
            throw error
        } catch {
            if let manager { try? await manager.disconnectShare() }
            manager = nil
            return try await operation(try await connected())
        }
    }

    func read(_ name: String) async throws -> Data? {
        do {
            return try await withConnection { manager in
                try await manager.contents(atPath: path(name), range: Range<UInt64>?.none, progress: nil)
            }
        } catch let error as POSIXError where error.code == .ENOENT {
            return nil
        }
    }

    func write(_ data: Data, to name: String) async throws {
        try await withConnection { manager in
            let target = path(name)
            let parent = (target as NSString).deletingLastPathComponent
            if !parent.isEmpty { try? await manager.createDirectory(atPath: parent) }
            // Write next to the target and swap it in, so a dropped connection never leaves half a file.
            let temporary = target + ".partial"
            // Fork: AMSMB2 only creates files that don't exist yet, so a copy left by a failed swap (here or on
            // another device) would make every later write of this file fail, and with it every sync.
            try? await manager.removeItem(atPath: temporary)
            try await manager.write(data: data, toPath: temporary, progress: nil)
            try? await manager.removeItem(atPath: target)
            try await manager.moveItem(atPath: temporary, toPath: target)
        }
    }

    func entries(_ folder: String) async throws -> [RemoteEntry] {
        do {
            return try await withConnection { manager in
                try await manager.contentsOfDirectory(atPath: path(folder)).compactMap { attributes in
                    guard let name = attributes[.nameKey] as? String, !name.hasPrefix("."), !name.hasSuffix(".partial") else { return nil }
                    return RemoteEntry(name: name, isFolder: attributes[.isDirectoryKey] as? Bool ?? false)
                }
            }
        } catch let error as POSIXError where error.code == .ENOENT {
            return []
        }
    }

    func move(_ name: String, to destination: String) async throws {
        try await withConnection { manager in
            let target = path(destination)
            let parent = (target as NSString).deletingLastPathComponent
            if !parent.isEmpty { try? await manager.createDirectory(atPath: parent) }
            try await manager.moveItem(atPath: path(name), toPath: target)
        }
    }
}
