import Foundation

public enum CameraError: LocalizedError, Equatable {
    case unreachable, closed, timedOut, refusedConnection, badReply(String), rejected(UInt16), notAllowed, notOnCard,
        endedByCamera, noFocus, manualFocus, noFace, keptMoving, noChange, cannotSave, badPhoto, stopped

    public var errorDescription: String? {
        switch self {
        case .unreachable: return "The camera didn't answer on Wi-Fi."
        case .closed: return "The camera closed the connection."
        case .timedOut: return "The camera stopped responding."
        case .refusedConnection: return "The camera refused the connection. Turn it off and on, then try again."
        case .badReply(let what): return "The camera sent something unexpected (\(what))."
        case .rejected(let code): return CameraError.meaning(code)
        case .notAllowed: return "This app isn't allowed to send that command."
        case .noFocus: return "Couldn't focus there, so no photo was taken. Try an edge or somewhere brighter."
        case .noFace: return "No face in view, so no photo was taken. Use Spot to choose a place yourself."
        case .keptMoving: return "The face moved while the camera was focusing, so no photo was taken. Try again."
        case .manualFocus: return "The camera is set to manual focus. Switch it to AF-S to focus from here."
        case .endedByCamera:
            return "The camera ended the connection. It may have gone to sleep, been turned off, or had a button pressed."
        case .noChange: return "The camera didn't change. Its own dial for this may be set to a fixed value."
        case .cannotSave: return "Couldn't save to the download folder. Check that it exists and has space, or choose another."
        case .badPhoto: return "A photo didn't arrive whole, so it wasn't saved. Try it again."
        case .stopped: return "Copying stopped."
        case .notOnCard: return "No preview came back for that photo."
        }
    }
    static func meaning(_ code: UInt16) -> String {
        switch code {
        case 0x2019: return "The camera is busy. Close any menu on it and try again."
        case 0x200a, 0x201c, 0x2005:
            return "The camera doesn't allow that setting right now. A dial on the camera may control it."
        case 0x200c: return "The memory card is full."
        case 0x2013: return "There's no memory card in the camera."
        case 0x200f: return "The camera denied access."
        default: return String(format: "The camera said no (code %04X).", code)
        }
    }
}

/// Plain blocking TCP, with a time limit on every wait.
public final class Socket {
    private var fd: Int32
    private let lock = NSLock()

    /// `interface` keeps the traffic on Wi-Fi even if the Mac is also on Ethernet.
    public init(host: String, port: UInt16, interface: String?, timeout: TimeInterval) throws {
        fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw CameraError.unreachable }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4)
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &yes, 4)
        if let interface {
            var index = if_nametoindex(interface)
            if index != 0 { setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &index, 4) }
        }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET); addr.sin_port = port.bigEndian
        inet_pton(AF_INET, host, &addr.sin_addr)
        let flags = fcntl(fd, F_GETFL)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if rc != 0 {
            var p = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            var problem: Int32 = 0; var size = socklen_t(4)
            guard errno == EINPROGRESS, poll(&p, 1, Int32(timeout * 1000)) == 1,
                getsockopt(fd, SOL_SOCKET, SO_ERROR, &problem, &size) == 0, problem == 0
            else { Darwin.close(fd); fd = -1; throw CameraError.unreachable }
        }
        _ = fcntl(fd, F_SETFL, flags)
    }

    public init(accepted: Int32) {
        fd = accepted
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4)
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &yes, 4)
    }

    deinit { if fd >= 0 { Darwin.close(fd) } }

    /// Wakes any thread waiting on this socket. The descriptor itself is freed in deinit.
    public func shutdown() { lock.lock(); if fd >= 0 { Darwin.shutdown(fd, SHUT_RDWR) }; lock.unlock() }

    public func write(_ data: Data) throws {
        var sent = 0
        try data.withUnsafeBytes { raw in
            while sent < data.count {
                let n = send(fd, raw.baseAddress! + sent, data.count - sent, 0)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw CameraError.closed }
                sent += n
            }
        }
    }

    public func read(_ count: Int, deadline: Date) throws -> Data {
        var out = Data(count: count); var got = 0
        try out.withUnsafeMutableBytes { raw in
            while got < count {
                let left = deadline.timeIntervalSinceNow
                guard left > 0 else { throw CameraError.timedOut }
                var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let ready = poll(&p, 1, Int32(min(left * 1000 + 1, 1_000_000)))
                if ready < 0 && errno == EINTR { continue }
                guard ready > 0 else { throw CameraError.timedOut }
                let n = recv(fd, raw.baseAddress! + got, count - got, 0)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw CameraError.closed }
                got += n
            }
        }
        return out
    }

    /// One length-prefixed message, without its four length bytes.
    public func readMessage(limit: Int = 64 << 20, deadline: Date) throws -> Data {
        var r = Reader(try read(4, deadline: deadline))
        let length = Int(r.u32()!)
        guard length >= 4, length <= limit else { throw CameraError.badReply("length \(length)") }
        return length == 4 ? Data() : try read(length - 4, deadline: deadline)
    }
}

public enum NetworkAddress {
    public static func ipv4(of interface: String) -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var next = list
        while let entry = next?.pointee {
            next = entry.ifa_next
            guard String(cString: entry.ifa_name) == interface, let addr = entry.ifa_addr,
                addr.pointee.sa_family == UInt8(AF_INET)
            else { continue }
            var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            return addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                var ip = $0.pointee.sin_addr
                return inet_ntop(AF_INET, &ip, &text, socklen_t(INET_ADDRSTRLEN)).map { String(cString: $0) }
            }
        }
        return nil
    }
}
