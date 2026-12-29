import Foundation

/// The conversation with the camera once the Mac is on its Wi-Fi.
/// All methods block, so call them from `queue`, never from the main thread.
public final class RemoteSession {
    public struct Ports {
        public var control: UInt16, events: UInt16, video: UInt16
        public init(control: UInt16 = 55740, events: UInt16 = 55741, video: UInt16 = 55742) {
            self.control = control; self.events = events; self.video = video
        }
    }

    public let queue = DispatchQueue(label: "camera.session")
    public private(set) var cameraName = ""
    public var greetingPatience: TimeInterval = 90
    public private(set) var values: [UInt16: UInt32] = [:]
    public private(set) var settings: [UInt16: SettingInfo] = [:]

    public var onFrame: ((Data) -> Void)?
    public var onChange: (() -> Void)?
    public var onLost: ((Error) -> Void)?

    private let host: String, ports: Ports, interface: String?, clientName: String
    private var events: Socket?, video: Socket?
    private var _control: Socket?
    private var control: Socket? {  // also touched by `cancel`, from another thread
        get { stateLock.lock(); defer { stateLock.unlock() }; return _control }
        set { stateLock.lock(); _control = newValue; stateLock.unlock() }
    }
    private var transaction: UInt32 = 0
    private var remoteTransaction: UInt32?
    private let previewReady = DispatchSemaphore(value: 0)
    private var poller: DispatchSourceTimer?
    private let stateLock = NSLock()
    private var _closing = false
    private var closing: Bool {
        get { stateLock.lock(); defer { stateLock.unlock() }; return _closing }
        set { stateLock.lock(); _closing = newValue; stateLock.unlock() }
    }

    public init(host: String = "192.168.0.1", ports: Ports = Ports(), interface: String?, clientName: String) {
        self.host = host; self.ports = ports; self.interface = interface; self.clientName = clientName
    }

    // MARK: Talking

    @discardableResult
    private func send(_ order: Order, timeout: TimeInterval = 10) throws -> Data {
        guard let control else { throw CameraError.closed }
        transaction += 1
        let id = transaction
        var body = Data(); order.params.forEach { body.u32($0) }
        var packets = [Packet(kind: .command, code: order.code, transaction: id, body: body)]
        if let payload = order.payload { packets.append(Packet(kind: .data, code: order.code, transaction: id, body: payload)) }
        guard packets.allSatisfy(Gate.allows) else { throw CameraError.notAllowed }
        let quiet = order == .read(.events)
        if !quiet { note("→ \(order)") }
        for p in packets { try control.write(p.encoded) }

        let deadline = Date().addingTimeInterval(timeout)
        var received = Data()
        while true {
            let raw = try control.readMessage(deadline: deadline)
            if raw == Hello.goodbye.dropFirst(4) { note("The camera said goodbye"); throw CameraError.endedByCamera }
            guard let p = Packet(afterLength: raw) else { throw CameraError.badReply(raw.prefix(16).hex) }
            guard p.transaction == id else { note("  skipped a late reply, transaction \(p.transaction)"); continue }
            switch p.kind {
            case .data: received = p.body
            case .response:
                if !quiet || p.code != 0x2001 {
                    note(
                        "← \(String(format: "%04x", p.code)), \(received.count) bytes"
                            + (received.isEmpty || received.count > 512 ? "" : ": \(received.hex)"))
                }
                guard p.code == 0x2001 else { throw CameraError.rejected(p.code) }
                return received
            default: continue
            }
        }
    }

    /// For steps some models don't have: a "no" is noted and the connection goes on.
    private func attempt(_ order: Order, timeout: TimeInterval = 10) throws -> Data? {
        do { return try send(order, timeout: timeout) } catch CameraError.rejected { return nil }
    }

    private func write16(_ prop: Prop, _ v: UInt16, timeout: TimeInterval = 10) throws {
        var d = Data(); d.u16(v); try send(.write(prop, d), timeout: timeout)
    }

    private func readEvents() throws {
        guard let data = try attempt(.read(.events)) else { return }
        var r = Reader(data); var changed = false
        for _ in 0..<(r.u16() ?? 0) {
            guard let code = r.u16(), let value = r.u32() else { break }
            if values[code] != value {
                changed = true; values[code] = value
                note("  \(String(format: "%04x = %x", code, value))")
            }
        }
        if changed { onChange?() }
    }

    // MARK: Connecting

    /// Opens the control connection, trying until `patience` runs out: the Mac may still be joining.
    public func connect(patience: TimeInterval, step: @escaping (String) -> Void) throws {
        let deadline = Date().addingTimeInterval(patience)
        while control == nil {
            if closing { throw CameraError.closed }
            do {
                if let interface { try waitForSteadyAddress(on: interface, until: deadline) }
                control = try Socket(host: host, port: ports.control, interface: interface, timeout: 3)
            } catch {
                note("No connection yet: \(error)")
                if Date() > deadline { throw error }
                Thread.sleep(forTimeInterval: 0.7)
            }
        }
        step("Press OK on the camera if it asks")
        try greet()
        note("Connected to \(cameraName)")

        Thread.sleep(forTimeInterval: 0.06)  // the camera ignores an instant follow-up
        try send(.openSession)

        try readEvents()
        if (values[Prop.cameraState.rawValue] ?? 0) == 0 {
            step("Press OK on the camera if it asks")
            let limit = Date().addingTimeInterval(90)
            while (values[Prop.cameraState.rawValue] ?? 0) == 0 {
                if closing { throw CameraError.closed }
                guard Date() < limit else { throw CameraError.timedOut }
                Thread.sleep(forTimeInterval: 0.1)
                try readEvents()
            }
        }

        step("Starting live view")
        _ = try attempt(.read(.imageViewVersion))
        _ = try attempt(.read(.remoteVersion))
        // Same order as Fujifilm's own app after a Bluetooth handover: gallery first, then remote.
        try write16(.clientState, 20, timeout: 90)
        try readEvents()
        if let v = try attempt(.read(.photoViewExVersion)), (1...4).contains(v.count) {
            _ = try attempt(.write(.photoViewExVersion, v))
        }
        try write16(.cameraState, 6)
        try write16(.clientState, 22, timeout: 90)
        if let v = try attempt(.read(.remoteExVersion)), (1...4).contains(v.count) {
            _ = try attempt(.write(.remoteExVersion, v))
        }

        try refreshSettings()
        try send(.startRemote, timeout: 20)
        remoteTransaction = transaction
        try readEvents()
        events = try openExtra(ports.events)
        video = try openExtra(ports.video)
        listen()
        try readEvents()
        startPolling()
    }

    /// Introduces this Mac. The camera may hold its answer until someone presses OK on it, so this waits
    /// on one connection: a second one would only queue up behind the first. A refusal is asked again there too.
    private func greet() throws {
        guard let control else { throw CameraError.closed }
        for attempt in 1...3 {
            note("Greeting \(attempt) sent as \"\(clientName)\"")
            try control.write(Hello.request(name: clientName))
            let reply: Data
            do { reply = try control.readMessage(deadline: Date().addingTimeInterval(greetingPatience)) } catch {
                note("No answer to the greeting: \(error)"); throw error
            }
            if let name = Hello.cameraName(afterLength: reply) { cameraName = name; return }
            note("Greeting refused: \(reply.prefix(16).hex)")
            Thread.sleep(forTimeInterval: 0.5)
        }
        throw CameraError.refusedConnection
    }

    /// Right after joining, macOS may try an old address before the camera gives a new one.
    /// A connection opened in that moment goes dead, so wait for one that stays for two seconds.
    private func waitForSteadyAddress(on interface: String, until deadline: Date) throws {
        var last: String?, since = Date()
        while Date() < deadline {
            if closing { throw CameraError.closed }
            let now = NetworkAddress.ipv4(of: interface)
            if now != last { last = now; since = Date() }
            if let now, Date().timeIntervalSince(since) >= 2 { note("This Mac's address is \(now)"); return }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw CameraError.unreachable
    }

    private func openExtra(_ port: UInt16) throws -> Socket {
        for _ in 0..<10 {
            if let s = try? Socket(host: host, port: port, interface: interface, timeout: 1) { return s }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw CameraError.unreachable
    }

    private func refreshSettings() throws {
        guard let data = try attempt(.describeSettings) else { return }
        for s in SettingInfo.parseList(data) {
            settings[s.code] = s
            if values[s.code] == nil { values[s.code] = s.current }
        }
        note("\(settings.count) adjustable settings described")
        onChange?()
    }

    private func listen() {
        let never = Date.distantFuture
        if let events {
            Thread.detachNewThread { [weak self] in
                while let raw = try? events.readMessage(deadline: never) {
                    guard let self else { return }
                    note("Event \(raw.prefix(32).hex)")
                    if let p = Packet(afterLength: raw), p.code == 0xc001 { self.previewReady.signal() }
                }
            }
        }
        if let video {
            Thread.detachNewThread { [weak self] in
                var frames = 0
                defer { note("Live view: \(frames) pictures received") }
                do {
                    while true {
                        let raw = try video.readMessage(limit: 16 << 20, deadline: never)
                        guard let self else { return }
                        if let jpeg = LiveFrame.jpeg(in: raw) {
                            frames += 1
                            if frames == 1 { note("First live picture, \(jpeg.count) bytes, header \(raw.count - jpeg.count)") }
                            self.onFrame?(jpeg)
                        }
                    }
                } catch { if let self, !self.closing { note("Live view ended: \(error)") } }
            }
        }
    }

    private func startPolling() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.25, repeating: 0.25)
        t.setEventHandler { [weak self] in
            guard let self, !self.closing else { return }
            do { try self.readEvents() } catch { self.lost(error) }
        }
        t.resume(); poller = t
    }

    private func lost(_ error: Error) {
        guard !closing else { return }
        note("Lost: \(error)")
        tearDown()
        onLost?(error)
    }

    // MARK: What the buttons do

    /// Any failure other than a plain "no" means the two sides are out of step, so the connection ends.
    private func guarded<T>(_ work: () throws -> T) throws -> T {
        do { return try work() } catch let e as CameraError {
            if case .rejected = e { throw e }
            if [.notAllowed, .notOnCard, .noFocus, .manualFocus, .noFace, .keptMoving].contains(e) { throw e }
            lost(e); throw e
        }
    }

    public func takePhoto() throws { try guarded { try fire() } }

    private func fire() throws {
        while previewReady.wait(timeout: .now()) == .success {}  // forget older signals
        try send(.takePhoto, timeout: 90)
    }

    /// Focuses where `aim` points and takes the photo only once the camera says it is in focus.
    /// `aim` is asked again after focusing: if what it follows has moved to another square, focus again.
    public func takePhoto(patience: TimeInterval = 6, aim: () throws -> CGPoint) throws {
        try guarded {
            guard values[Prop.focusMode.rawValue] != 1 else { throw CameraError.manualFocus }
            for _ in 1...3 {
                let target = try aim()
                try focusFirst(on: target, patience: patience)
                if isNear(target, try aim()) { try fire(); return }
                note("The subject moved while focusing")
            }
            _ = try attempt(.releaseFocus)
            throw CameraError.keptMoving
        }
    }

    public func takePhoto(focusingAt x: Double, _ y: Double, patience: TimeInterval = 6) throws {
        try takePhoto(patience: patience) { CGPoint(x: x, y: y) }
    }

    /// An "in focus" left over from before must not count, so the camera has to be seen unfocused first.
    private func focusFirst(on p: CGPoint, patience: TimeInterval) throws {
        if focusState != 0 {
            _ = try attempt(.releaseFocus)
            try watchFocus(for: 1.5) { $0 == 0 }
        }
        var fresh = focusState == 0
        try send(.focus(gridPoint(p.x, p.y)))
        try watchFocus(for: patience) {
            if $0 == 0 { fresh = true }; return fresh && $0 != 0
        }
        note("Focus result \(focusState)\(fresh ? "" : ", left over from before")")
        guard fresh, focusState == 1 else { _ = try attempt(.releaseFocus); try readEvents(); throw CameraError.noFocus }
    }

    private func isNear(_ a: CGPoint, _ b: CGPoint) -> Bool {
        let n = FocusGrid.size(settings[Prop.focusPoint.rawValue]?.maximum)
        return abs(a.x - b.x) * Double(n.columns) <= 1 && abs(a.y - b.y) * Double(n.rows) <= 1
    }

    /// 0 not focused, 1 in focus, anything else means it tried and failed.
    private var focusState: UInt32 { values[Prop.focusLock.rawValue] ?? 0 }

    private func watchFocus(for seconds: TimeInterval, until done: (UInt32) -> Bool) throws {
        let end = Date().addingTimeInterval(seconds)
        repeat { try readEvents(); if done(focusState) { return }; Thread.sleep(forTimeInterval: 0.05) } while Date() < end
    }

    private func gridPoint(_ x: Double, _ y: Double) -> UInt32 {
        FocusGrid.point(
            x: x, y: y, current: values[Prop.focusPoint.rawValue], maximum: settings[Prop.focusPoint.rawValue]?.maximum)
    }

    /// The camera's own small picture of the photo just taken, once it says one is ready.
    public func lastPhoto(wait: TimeInterval = 10) throws -> Data {
        try guarded {
            guard previewReady.wait(timeout: .now() + wait) == .success else { throw CameraError.notOnCard }
            let d = try send(.lastPhotoPreview, timeout: 20)
            guard let jpeg = LiveFrame.jpeg(in: d) else { throw CameraError.notOnCard }
            return jpeg
        }
    }

    public func focus(x: Double, y: Double) throws { _ = try guarded { try send(.focus(gridPoint(x, y))) } }
    public func releaseFocus() throws { _ = try guarded { try send(.releaseFocus) } }

    public func step(_ prop: Prop, up: Bool) throws {
        try guarded {
            switch prop {
            case .shutter: try send(.stepShutter(up: up))
            case .aperture: try send(.stepAperture(up: up))
            case .exposureBias: try send(.stepExposure(up: up))
            default: throw CameraError.notAllowed
            }
            try readEvents()
        }
    }

    /// Steps exposure compensation to a value in thirds of a stop, checking each step really moved it.
    public func setExposure(thirds goal: Int) throws {
        try guarded {
            func now() -> Int { Show.exposureThirds(values[Prop.exposureBias.rawValue] ?? 0) }
            var flipped = false
            for _ in 0..<20 where now() != goal {
                let before = now()
                try send(.stepExposure(up: (goal > before) != flipped))
                let end = Date().addingTimeInterval(1)
                repeat { try readEvents() } while now() == before && Date() < end
                if now() == before { break }
                if abs(goal - now()) > abs(goal - before) { if flipped { break }; flipped = true }
            }
            guard now() == goal else { throw CameraError.rejected(0x201c) }
        }
    }

    public func set(_ prop: Prop, to value: UInt32) throws {
        try guarded {
            guard let info = settings[prop.rawValue], info.writable, info.choices.contains(value) else {
                throw CameraError.notAllowed
            }
            try send(.write(prop, info.encode(value)))
            try readEvents()
        }
    }

    // MARK: Leaving

    /// Stops a connection attempt that is still in progress.
    public func cancel() { closing = true; control?.shutdown() }

    public func disconnect() {
        guard control != nil, !closing else { return }
        closing = true
        poller?.cancel()
        if let id = remoteTransaction { _ = try? send(.stopRemote(id), timeout: 3) }
        _ = try? send(.closeSession, timeout: 3)
        try? control?.write(Hello.goodbye)
        tearDown()
        note("Disconnected")
    }

    private func tearDown() {
        closing = true
        poller?.cancel(); poller = nil
        [control, events, video].forEach { $0?.shutdown() }
        control = nil; events = nil; video = nil
    }
}

public enum LiveFrame {
    /// The JPEG inside a live view message. Header size differs between models, so look for its start.
    public static func jpeg(in message: Data) -> Data? {
        let bytes = [UInt8](message.prefix(1024))
        guard bytes.count > 3 else { return nil }
        for i in 0..<bytes.count - 2 where bytes[i] == 0xff && bytes[i + 1] == 0xd8 && bytes[i + 2] == 0xff {
            return Data(message.dropFirst(i))
        }
        return nil
    }
}
