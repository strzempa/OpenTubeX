import Darwin
import XCTest
@testable import OpenTubeXTV

final class SocketTests: XCTestCase {
    /// libsmb2 writes to its socket with `writev`. When network storage closed the connection while the app was
    /// in the background, that write raised SIGPIPE, which ends the process, instead of failing so it can reconnect.
    func testWritingToAClosedConnectionFailsInsteadOfEndingTheApp() {
        var fds: [Int32] = [0, 0]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
        close(fds[1])
        var byte: UInt8 = 1
        let written = withUnsafeMutablePointer(to: &byte) { pointer in
            var vector = iovec(iov_base: pointer, iov_len: 1)
            return writev(fds[0], &vector, 1)
        }
        let error = errno
        close(fds[0])
        XCTAssertEqual(written, -1)
        XCTAssertEqual(error, EPIPE)
    }
}
