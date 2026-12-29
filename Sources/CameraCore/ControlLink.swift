import Foundation

/// How Claude's helper reaches the app: a private socket file that only this Mac user can open.
/// Nothing listens on the network. One question per connection, each a line of JSON.
public enum ControlLink {
    public static var defaultPath: String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Library/Application Support/CameraControl/claude.sock"
        ).path
    }

    public struct Reply: Codable, Equatable {
        public var text: String, images: [Data], failed: Bool
        public init(_ text: String, images: [Data] = [], failed: Bool = false) {
            self.text = text; self.images = images; self.failed = failed
        }
    }

    public enum Problem: Error { case notRunning, badPath, cut }

    static func address(_ path: String) throws -> sockaddr_un {
        var a = sockaddr_un(); a.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: a.sun_path) else { throw Problem.badPath }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: bytes) }
        a.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return a
    }

    static func withAddress<T>(_ a: sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        withUnsafePointer(to: a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    static func readLine(_ fd: Int32, limit: Int) -> Data? {
        var out = Data(), chunk = [UInt8](repeating: 0, count: 65536)
        while out.count < limit {
            let n = Darwin.read(fd, &chunk, chunk.count)
            guard n > 0 else { return nil }
            if let end = chunk[..<n].firstIndex(of: 10) { out.append(contentsOf: chunk[..<end]); return out }
            out.append(contentsOf: chunk[..<n])
        }
        return nil
    }

    static func writeLine(_ fd: Int32, _ data: Data) -> Bool {
        let bytes = [UInt8](data) + [10]; var sent = 0
        while sent < bytes.count {
            let n = bytes[sent...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            guard n > 0 else { return false }
            sent += n
        }
        return true
    }

    /// Asks the app to do one thing and waits for it. Blocks.
    public static func ask(_ tool: String, _ arguments: [String: Any], path: String = defaultPath) throws -> Reply {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(fd) }
        var yes: Int32 = 1; setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4)
        guard withAddress(try address(path), { connect(fd, $0, $1) }) == 0 else { throw Problem.notRunning }
        let question = try JSONSerialization.data(withJSONObject: ["tool": tool, "arguments": arguments])
        guard writeLine(fd, question), let line = readLine(fd, limit: 64 << 20) else { throw Problem.cut }
        return try JSONDecoder().decode(Reply.self, from: line)
    }
}

public final class ControlServer {
    public typealias Handler = (_ tool: String, _ arguments: [String: Any], _ reply: @escaping (ControlLink.Reply) -> Void) ->
        Void
    private let path: String, handler: Handler
    private var fd: Int32 = -1

    public init(path: String = ControlLink.defaultPath, handler: @escaping Handler) { self.path = path; self.handler = handler }
    deinit { stop() }

    public func start() throws {
        guard fd < 0 else { return }
        let folder = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(
            atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(folder, 0o700)
        let a = try ControlLink.address(path)
        unlink(path)
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard ControlLink.withAddress(a, { bind(s, $0, $1) }) == 0, chmod(path, 0o600) == 0, listen(s, 4) == 0 else {
            close(s); throw ControlLink.Problem.badPath
        }
        fd = s
        Thread.detachNewThread { [handler] in
            while true {
                let c = accept(s, nil, nil)
                if c < 0 { return }
                var user = uid_t(), group = gid_t(), yes: Int32 = 1
                setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4)
                guard getpeereid(c, &user, &group) == 0, user == getuid() else { close(c); continue }
                Thread.detachNewThread {
                    guard let line = ControlLink.readLine(c, limit: 1 << 20),
                        let q = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let tool = q["tool"] as? String
                    else { close(c); return }
                    handler(tool, q["arguments"] as? [String: Any] ?? [:]) { reply in
                        DispatchQueue.global().async {
                            if let d = try? JSONEncoder().encode(reply) { _ = ControlLink.writeLine(c, d) }; close(c)
                        }
                    }
                }
            }
        }
    }

    public func stop() { guard fd >= 0 else { return }; shutdown(fd, SHUT_RDWR); close(fd); fd = -1; unlink(path) }
}
