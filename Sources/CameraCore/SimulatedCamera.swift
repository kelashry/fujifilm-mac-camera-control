import Foundation
import CoreGraphics
import CoreText
import ImageIO

/// A stand-in camera on this Mac, for trying the app and for the tests.
/// It is strict about order, so a client that skips a step gets refused as a camera would.
public final class SimulatedCamera {
    public private(set) var ports = RemoteSession.Ports()
    public private(set) var photosTaken = 0
    public private(set) var heard: [UInt16] = []
    /// Settings a dial has locked: changing them is refused.
    public var locked: Set<UInt16> = []
    /// What focusing ends in: 1 in focus, 2 failed. It takes a moment, as on the real camera.
    public var focusResult: UInt32 = 1
    public private(set) var log: [String] = []
    /// How a real camera can behave at the greeting: refuse a few times, or wait for someone to press OK.
    public var refusals = 0, secondsUntilOK: TimeInterval = 0
    public private(set) var connections = 0

    private var listeners: [Int32] = []
    private let lock = NSRecursiveLock()
    private var changed: [(UInt16, UInt32)] = []
    private var state: [UInt16: UInt32] = [
        0x5005: 4, 0x5007: 800, 0x500a: 0x8001, 0x500c: 0x800a, 0x500e: 1, 0x5010: 0, 0x5012: 0,
        0xd001: 17, 0xd028: 0, 0xd02a: 400, 0xd17c: 0x0302_0404, 0xd209: 0, 0xd21b: 0,
        0xd229: 1204, 0xd240: 0x8000_0000 | 250_000, 0xd242: 10, 0xdf24: 0x2000c, 0xdf25: 5, 0xdf28: 3, 0xdf2a: 1,
    ]
    /// Shown in place of the drawn scene, for checking face tracking with a real picture.
    public var scene: CGImage?
    private var opened = false, client: UInt32 = 0, remote = false
    public func setManualFocus() { lock.lock(); set(0x500a, 1); lock.unlock() }
    private var eventSocket: Socket?, controlSocket: Socket?
    private let shutters: [UInt32] = Show.nominal.reversed().map { UInt32($0 * 1000) }
    private let apertures: [UInt32] = [
        200, 220, 250, 280, 320, 360, 400, 450, 500, 560, 640, 710, 800, 900, 1000, 1100, 1300, 1400, 1600,
    ]

    public init() {}

    public func start() throws {
        var made: [UInt16] = []
        for _ in 0..<3 {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            var addr = sockaddr_in(); addr.sin_family = sa_family_t(AF_INET)
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); inet_pton(AF_INET, "127.0.0.1", &addr.sin_addr)
            var size = socklen_t(MemoryLayout<sockaddr_in>.size)
            let ok = withUnsafeMutablePointer(to: &addr) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(fd, $0, size) == 0 && listen(fd, 4) == 0 && getsockname(fd, $0, &size) == 0
                }
            }
            guard ok else { throw CameraError.unreachable }
            listeners.append(fd); made.append(UInt16(bigEndian: addr.sin_port))
        }
        ports = .init(control: made[0], events: made[1], video: made[2])
        accept(listeners[0]) { [weak self] in self?.converse($0) }
        accept(listeners[1]) { [weak self] s in
            self?.lock.lock(); self?.eventSocket = s; self?.lock.unlock()
        }
        accept(listeners[2]) { [weak self] in self?.stream($0) }
    }

    public func stop() {
        listeners.forEach {
            Darwin.shutdown($0, SHUT_RDWR); close($0)
        }; listeners = []; lock.lock(); remote = false; lock.unlock()
    }

    /// As if the camera went to sleep.
    public func dropClient() { lock.lock(); controlSocket?.shutdown(); lock.unlock() }

    /// As if someone pressed a button on the camera that ends the session.
    public func sayGoodbye() { lock.lock(); try? controlSocket?.write(Hello.goodbye); lock.unlock() }

    private func accept(_ fd: Int32, _ serve: @escaping (Socket) -> Void) {
        Thread.detachNewThread {
            while true {
                let c = Darwin.accept(fd, nil, nil); if c < 0 { return }; let s = Socket(accepted: c);
                Thread.detachNewThread { serve(s) }
            }
        }
    }

    private func set(_ code: UInt16, _ v: UInt32) { state[code] = v; changed.append((code, v)) }

    private func converse(_ s: Socket) {
        lock.lock(); controlSocket = s; lock.unlock()
        do {
            lock.lock(); connections += 1; lock.unlock()
            _ = try s.readMessage(deadline: Date().addingTimeInterval(10))
            while refusals > 0 {
                refusals -= 1
                var no = Data(); no.u32(12); no.u32(5); no.u32(0x2019); try s.write(no)
                _ = try s.readMessage(deadline: Date().addingTimeInterval(10))
            }
            Thread.sleep(forTimeInterval: secondsUntilOK)
            var hi = Data(); hi.u32(68); hi.u32(2); for _ in 0..<5 { hi.u32(0) }
            for u in "SIMULATED".utf16 { hi.u16(u) }
            while hi.count < 68 { hi.u8(0) }
            try s.write(hi)
            while true {
                let raw = try s.readMessage(deadline: .distantFuture)
                if raw == Data([0xff, 0xff, 0xff, 0xff]) { return }
                guard let p = Packet(afterLength: raw), p.kind == .command else { return }
                var payload: Data?
                if p.code == 0x1016 {
                    payload = Packet(afterLength: try s.readMessage(deadline: Date().addingTimeInterval(5)))?.body
                }
                lock.lock(); let (code, data) = answer(p, payload); lock.unlock()
                if let data { try s.write(Packet(kind: .data, code: p.code, transaction: p.transaction, body: data).encoded) }
                try s.write(Packet(kind: .response, code: code, transaction: p.transaction).encoded)
            }
        } catch {}
        lock.lock(); opened = false; remote = false; client = 0; lock.unlock()
    }

    private func answer(_ p: Packet, _ payload: Data?) -> (UInt16, Data?) {
        heard.append(p.code)
        let ok: UInt16 = 0x2001, no: UInt16 = 0x2002, badValue: UInt16 = 0x201c
        let a = p.params
        if p.code == 0x1002 { opened = true; client = 0; changed = [(0xdf00, 6)]; return (ok, nil) }
        guard opened else { return (0x2003, nil) }
        switch p.code {
        case 0x1003: opened = false; return (ok, nil)
        case 0x1015:
            guard let code = a.first.map(UInt16.init(truncatingIfNeeded:)) else { return (no, nil) }
            if code == 0xd212 {
                var d = Data(); d.u16(UInt16(changed.count));
                changed.forEach {
                    d.u16($0.0); d.u32($0.1)
                }
                changed = []; return (ok, d)
            }
            if code == 0xd621 {
                guard client == 20 else { return (0x200a, nil) }
                var d = Data(); d.u32(UInt32(cardCount)); (0..<cardCount).forEach { d.u32(UInt32($0 + 1)) }
                return (ok, d)
            }
            guard let v = state[code] else { return (0x200a, nil) }
            var d = Data(); d.u32(v); return (ok, d)
        case 0x1016:
            guard let code = a.first.map(UInt16.init(truncatingIfNeeded:)), let payload else { return (no, nil) }
            var r = Reader(payload); let v = r.uint(payload.count) ?? 0
            switch code {
            case 0xdf00: return payload.count == 2 ? (ok, nil) : (0x201b, nil)
            case 0xdf01:
                guard payload.count == 2, v == 20 && !remote || (v == 22 && client == 20) else { return (badValue, nil) }
                client = v; return (ok, nil)
            case 0xd226, 0xd227:
                guard client == 20, payload.count == 2 else { return (badValue, nil) }
                state[code] = v; return (ok, nil)
            case 0xdf28, 0xdf2a: return state[code] == v ? (ok, nil) : (badValue, nil)
            default:
                guard remote, !locked.contains(code), let width = Self.widths[code] else { return (badValue, nil) }
                guard payload.count == width else { return (0x201b, nil) }
                set(code, v); return (ok, nil)
            }
        case 0x902b: return client == 22 ? (ok, describe()) : (no, nil)
        case 0x101c:
            guard client == 22 else { return (no, nil) }
            remote = true; state.sorted { $0.key < $1.key }.forEach { if $0.key < 0xdf00 { changed.append(($0.key, $0.value)) } }
            return (ok, nil)
        case 0x1018: remote = false; return (ok, nil)
        case 0x902c, 0x902d, 0x902e:
            guard remote, let up = a.first.map({ $0 == 1 }) else { return (no, nil) }
            let code: UInt16 = [0x902c: 0xd240, 0x902d: 0x5007, 0x902e: 0x5010][p.code]!
            guard !locked.contains(code) else { return (badValue, nil) }
            if code == 0x5010 {
                let thirds = Int((Double(Int16(truncatingIfNeeded: state[code]!)) / 1000 * 3).rounded()) + (up ? 1 : -1)
                guard abs(thirds) <= 9 else { return (badValue, nil) }
                set(code, UInt32(UInt16(bitPattern: Int16((Double(thirds) * 1000 / 3).rounded()))))
            } else {
                let list = code == 0x5007 ? apertures : shutters.map { 0x8000_0000 | $0 }
                let i = (list.firstIndex(of: state[code]!) ?? 0) + (up ? 1 : -1)
                guard list.indices.contains(i) else { return (badValue, nil) }
                set(code, list[i])
            }
            return (ok, nil)
        case 0x9026:
            guard remote, let v = a.first else { return (no, nil) };
            set(0xd17c, v); log.append("focus")
            let result = focusResult
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.35) { [self] in
                lock.lock(); set(0xd209, result); log.append("result \(result)"); lock.unlock()
            }
            return (ok, nil)
        case 0x9027: log.append("release"); set(0xd209, 0); return (ok, nil)
        case 0x100e:
            guard remote else { return (no, nil) }
            log.append("photo"); photosTaken += 1; set(0xd229, state[0xd229]! - 1)
            let sock = eventSocket
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
                try? sock?.write(Packet(kind: .event, code: 0xc001, transaction: 0, body: Data(count: 4)).encoded)
            }
            return (ok, nil)
        case 0x9050, 0x9053, 0x9054, 0x9055: return client == 20 ? (ok, Data(count: 8)) : (no, nil)
        case 0x1008:
            guard client == 20, let id = a.first, (1...cardCount).contains(Int(id)) else { return (0x2009, nil) }
            described = id
            return (ok, info(id))
        case 0x100a:
            guard client == 20, let id = a.first, described == id else { return (0x2010, nil) }
            described = nil; return (ok, cardPhoto(id))
        case 0x101b:
            guard client == 20, a.count == 3, described == a[0], state[0xd226] == 2 else { return (0x200f, nil) }
            let file = wholeFile(a[0]), from = Int(a[1])
            guard from < file.count else { return (badValue, nil) }
            return (ok, file.subdata(in: from..<min(file.count, from + min(Int(a[2]), pieceLimit))))
        case 0x9022: return photosTaken > 0 ? (ok, picture(photo: true)) : (0x2009, nil)
        default: return (0x2005, nil)
        }
    }

    private static let widths: [UInt16: Int] = [0x5005: 2, 0x500c: 2, 0x5012: 2, 0xd001: 2, 0xd02a: 4]

    private func describe() -> Data {
        let lists: [(UInt16, [UInt32])] = [
            (0x5012, [0, 2, 4]), (0x500c, [0x8009, 0x800a, 0x8006, 0x8007]),
            (0x5005, [2, 0x800c, 0x800b, 4, 0x8006, 0x8001, 0x8002, 0x8003, 6, 0x800a]),
            (0xd001, Array(1...20)),
            (0xd02a, [0x8000_0000 | 1600, 0x8000_0000 | 6400, 125, 200, 400, 800, 1600, 3200, 6400, 12800]),
        ]
        var d = Data(); d.u32(UInt32(lists.count + 1))
        for (code, values) in lists {
            let w = Self.widths[code]!
            func put(_ v: UInt32, _ c: inout Data) { w == 2 ? c.u16(UInt16(truncatingIfNeeded: v)) : c.u32(v) }
            var c = Data(); c.u16(code); c.u16(w == 2 ? 4 : 6); c.u8(1); put(values[0], &c); put(state[code]!, &c); c.u8(2)
            c.u16(UInt16(values.count)); values.forEach { put($0, &c) }
            d.u32(UInt32(c.count + 4)); d.append(c)
        }
        var c = Data(); c.u16(0xd17c); c.u16(6); c.u8(1); c.u32(0); c.u32(state[0xd17c]!); c.u8(1); c.u32(0); c.u32(0x1009_0d09);
        c.u32(1)
        d.u32(UInt32(c.count + 4)); d.append(c)
        return d
    }

    // MARK: The memory card

    /// How much of a photo it gives at once, whatever is asked for.
    public var pieceLimit = 1 << 20
    private var described: UInt32?, card: [Int: Data] = [:]
    private let photosBefore = 11
    /// Newest first, with the lowest numbers, as on a real camera.
    private var cardCount: Int { photosBefore + photosTaken }
    private func shot(_ id: UInt32) -> Int { cardCount - Int(id) + 1 }

    private func cardPhoto(_ id: UInt32) -> Data {
        let n = shot(id)
        if let done = card[n] { return done }
        let made = picture(photo: true, number: n); card[n] = made
        return made
    }
    /// As long as a real photo is, near enough: zeros after the end of a JPEG do no harm.
    func wholeFile(_ id: UInt32) -> Data { cardPhoto(id) + Data(count: 2_500_123) }

    private func info(_ id: UInt32) -> Data {
        var d = Data(); d.u32(0x1000_0001); d.u16(0x3801); d.u16(0)
        d.u32(state[0xd227] == 1 ? UInt32(wholeFile(id).count) : 1 << 20)
        d.u16(0x3801); d.u32(0); d.u32(160); d.u32(120); d.u32(720); d.u32(480)
        while d.count < 52 { d.u8(0) }
        for text in [
            String(format: "DSCF%04d.JPG", shot(id)), String(format: "20261229T12%02d00", shot(id)), "", "Orientation:1",
        ] {
            let units = text.isEmpty ? [] : Array(text.utf16) + [0]
            d.u8(UInt8(units.count)); units.forEach { d.u16($0) }
        }
        return d
    }

    // MARK: Pictures

    private func stream(_ s: Socket) {
        while true {
            lock.lock(); let on = remote; let jpeg = picture(photo: false); lock.unlock()
            guard on else { return }
            var d = Data(); d.u32(UInt32(18 + jpeg.count)); d.append(Data(count: 12)); d.u8(0xfe); d.u8(0x7f); d.append(jpeg)
            guard (try? s.write(d)) != nil else { return }
            Thread.sleep(forTimeInterval: 1 / 15)
        }
    }

    private func picture(photo: Bool, number: Int? = nil) -> Data {
        let w = 720, h = 480, t = number.map { Double($0) * 1.7 } ?? Date().timeIntervalSinceReferenceDate
        let g = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let light =
            pow(2, Double(Int16(truncatingIfNeeded: state[0x5010]!)) / 1000 * 0.45)
            * (number.map { 0.75 + 0.5 * abs(sin(Double($0) * 2.3)) } ?? 1)
        func c(_ r: Double, _ gr: Double, _ b: Double) -> CGColor {
            CGColor(red: min(1, r * light), green: min(1, gr * light), blue: min(1, b * light), alpha: 1)
        }
        // Hills at dusk, with a sun that drifts so there is something to follow.
        let space = CGColorSpaceCreateDeviceRGB()
        let sky = CGGradient(
            colorsSpace: space, colors: [c(0.98, 0.66, 0.42), c(0.80, 0.42, 0.40), c(0.22, 0.24, 0.40)] as CFArray,
            locations: [0, 0.35, 1])!
        g.drawLinearGradient(sky, start: CGPoint(x: 0, y: 150), end: CGPoint(x: 0, y: h), options: [.drawsBeforeStartLocation])
        let sun = CGPoint(x: 470 + sin(t * 0.5) * 40, y: 268)
        let glow = CGGradient(
            colorsSpace: space,
            colors: [CGColor(red: 1, green: 0.85, blue: 0.6, alpha: 0.55), CGColor(red: 1, green: 0.85, blue: 0.6, alpha: 0)]
                as CFArray, locations: nil)!
        g.drawRadialGradient(glow, startCenter: sun, startRadius: 20, endCenter: sun, endRadius: 150, options: [])
        g.setFillColor(c(1, 0.90, 0.70)); g.fillEllipse(in: CGRect(x: sun.x - 30, y: sun.y - 30, width: 60, height: 60))
        for (base, height, stretch, shift, color) in [
            (205.0, 46.0, 118.0, 0.4, c(0.52, 0.30, 0.36)), (150, 40, 92, 2.1, c(0.32, 0.20, 0.30)),
            (88, 34, 140, 4.0, c(0.16, 0.12, 0.20)),
        ] {
            g.beginPath(); g.move(to: .zero)
            for x in stride(from: 0.0, through: Double(w), by: 6) {
                g.addLine(
                    to: CGPoint(x: x, y: base + height * (sin(x / stretch + shift) + 0.35 * sin(x / stretch * 2.7 + shift))))
            }
            g.addLine(to: CGPoint(x: w, y: 0)); g.closePath(); g.setFillColor(color); g.fillPath()
        }
        if let scene { g.draw(scene, in: CGRect(x: 0, y: 0, width: w, height: h)) }
        let label = CTLineCreateWithAttributedString(
            NSAttributedString(
                string: photo ? "SIMULATED PHOTO \(number ?? photosTaken)" : "SIMULATED CAMERA",
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(
                        "Helvetica" as CFString, 15, nil),
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 0.7),
                ]))
        g.textPosition = CGPoint(x: 18, y: 448); CTLineDraw(label, g)
        let out = NSMutableData(), dest = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, g.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        CGImageDestinationFinalize(dest)
        return out as Data
    }
}
