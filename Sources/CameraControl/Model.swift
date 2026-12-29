import AppKit
import CameraCore
import SwiftUI

@MainActor
final class Model: ObservableObject {
    enum Phase: Equatable {
        case start, searching, working(String), joinByHand(name: String), live, photos, bluetooth
    }
    /// Who chooses where to focus. Spot and Face take the photo only once the camera confirms focus.
    enum FocusWay: String, CaseIterable { case auto, spot, face }

    // Connection
    @Published var phase: Phase = .start
    @Published var stage = 0  // 0 Bluetooth, 1 Wi-Fi, 2 live view
    @Published var wantsLiveView = true
    @Published var wantsPhotos = false
    @Published var cameras: [FoundCamera] = []
    @Published var cameraName = ""
    @Published var isSimulated = false
    @Published private(set) var problem: String?

    // The camera
    @Published var frame: NSImage?
    @Published var values: [UInt16: UInt32] = [:]
    @Published var settings: [UInt16: SettingInfo] = [:]
    @Published var photos: [NSImage] = []
    @Published var reviewing: Int?
    @Published var busy = false
    private(set) var latestJPEG: Data?
    /// Clicks of a dial that the camera hasn't followed yet.
    @Published private(set) var turning: [Prop: Int] = [:]
    let album = Album()
    private var takenNow = 0  // since the photos were last opened
    private var voiceWaits = false

    // Focus
    @Published var focusWay: FocusWay = .auto { didSet { if focusWay != oldValue { focusWayChanged() } } }
    @Published var spot: CGPoint?
    @Published var face: CGRect?
    @Published var otherFaces: [CGRect] = []
    private let finder = FaceFinder()
    private var spotSettling: Task<Void, Never>?

    // Overlays
    /// The picture fills the window, with only the shutter button on it.
    @Published var enlarged = false
    @Published var histogram: [Double] = []
    @Published var showGrid = UserDefaults.standard.bool(forKey: "grid") {
        didSet { UserDefaults.standard.set(showGrid, forKey: "grid") }
    }
    @Published var showHistogram = UserDefaults.standard.bool(forKey: "histogram") {
        didSet { UserDefaults.standard.set(showHistogram, forKey: "histogram") }
    }

    // Voice and Claude
    let voice = Voice()
    @Published private(set) var claudeOn = false
    @Published var claudeTask: String?
    @Published var showClaudeSetup = false
    private lazy var claude = ControlServer { [weak self] tool, arguments, reply in
        Task { @MainActor in reply(await self?.answerClaude(tool, arguments) ?? .init("The app is closing.", failed: true)) }
    }

    private let bluetooth = CameraBluetooth()
    private let names = NetworkNames()
    private var session: RemoteSession?
    private var simulator: SimulatedCamera?
    private var password = "", networkName = ""
    private var onCameraWiFi = false
    private var attempt = 0
    private var leaving: Task<Void, Never>?
    private var problemClears: Task<Void, Never>?

    var remembered: UUID? {
        get { UserDefaults.standard.string(forKey: "camera").flatMap(UUID.init) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: "camera") }
    }
    var rememberedName: String { UserDefaults.standard.string(forKey: "cameraName") ?? "your camera" }

    init() {
        bluetooth.onFound = { [weak self] in self?.cameras = $0 }
        bluetooth.onDropped = { [weak self] in
            guard let self, self.phase == .bluetooth else { return }  // normal once Wi-Fi has taken over
            self.phase = .start; self.problem = BluetoothProblem.dropped.localizedDescription
        }
        voice.onCommand = { [weak self] in self?.shoot(announce: true) }
    }

    func text(_ p: Prop) -> String { values[p.rawValue].map { Show.value(p, $0) } ?? "–" }

    private func show(_ error: Error) {
        problem = error.localizedDescription
        problemClears?.cancel()
        problemClears = Task {
            try? await Task.sleep(for: .seconds(8)); if !Task.isCancelled, phase != .start { problem = nil }
        }
    }

    // MARK: Connecting

    func search() {
        problem = nil; phase = .searching
        Task {
            do { try await bluetooth.powerOn(); if phase == .searching { bluetooth.scan() } } catch { fail(error) }
        }
    }

    func connect(_ id: UUID, name: String, liveView: Bool, photos: Bool = false) {
        Task { try? await connectAndWait(id, name: name, liveView: liveView, photos: photos) }
    }

    /// Returns once connected. Any failure is also shown in the window.
    func connectAndWait(_ id: UUID, name: String, liveView: Bool, photos: Bool = false) async throws {
        await leaving?.value
        attempt += 1
        let mine = attempt
        problem = nil; stage = 0; wantsLiveView = liveView; wantsPhotos = photos; phase = .working("Connecting to \(name)")
        do {
            try await bluetooth.powerOn()
            if !bluetooth.isReady { try await reach(id, mine) }
            try still(mine)
            remembered = id; UserDefaults.standard.set(name, forKey: "cameraName"); cameraName = name
            guard liveView else { phase = .bluetooth; return }

            stage = 1; phase = .working("Allow Location, so the app can find the camera's Wi-Fi by name")
            let canSeeNames = await names.allow()
            try still(mine)
            phase = .working("Starting the camera's Wi-Fi")
            let network = try await bluetooth.network()
            try await bluetooth.startWiFi()
            try still(mine)
            phase = .working("Joining the camera's Wi-Fi")
            onCameraWiFi = true
            password = network.password; networkName = network.name
            let joined = canSeeNames ? await WiFi.join(name: network.name, password: network.password) : false
            try still(mine)
            stage = joined ? 2 : 1
            phase = joined ? .working("Opening the camera") : .joinByHand(name: network.name)
            try await open(
                RemoteSession(interface: WiFi.interfaceName, clientName: Hello.clientName), patience: joined ? 40 : 180, mine)
        } catch {
            if attempt == mine { fail(error) }
            throw error
        }
    }

    private func still(_ mine: Int) throws { if attempt != mine { throw CancellationError() } }

    /// The first Bluetooth try sometimes fails while the camera wakes up, so try twice.
    private func reach(_ id: UUID, _ mine: Int) async throws {
        func once() async throws {
            try await bluetooth.connect(to: id) { text in if self.attempt == mine { self.phase = .working(text) } }
        }
        do { try await once() } catch {
            try still(mine)
            note("Bluetooth, second try after: \(error)")
            bluetooth.disconnect(); try await Task.sleep(for: .seconds(1)); try still(mine)
            try await once()
        }
    }

    func copy(password wantsPassword: Bool) { copy(wantsPassword ? password : networkName) }
    func copy(_ text: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }

    func simulate(scene: CGImage? = nil) {
        attempt += 1; wantsPhotos = false
        let mine = attempt
        problem = nil; stage = 2; phase = .working("Starting the simulated camera")
        Task {
            do {
                let cam = SimulatedCamera(); cam.scene = scene; try cam.start()
                simulator = cam; isSimulated = true
                try await open(
                    RemoteSession(host: "127.0.0.1", ports: cam.ports, interface: nil, clientName: Hello.clientName), patience: 5,
                    mine)
            } catch { if attempt == mine { fail(error) } }
        }
    }

    private func open(_ s: RemoteSession, patience: TimeInterval, _ mine: Int) async throws {
        session = s
        let waiting = NSLock(); var pending = false, count = 0
        s.onFrame = { [weak self] jpeg in
            // Skip a frame rather than queue it when the screen is still busy with the last one.
            waiting.lock(); let skip = pending; pending = true; waiting.unlock()
            guard !skip else { return }
            count += 1
            let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
                image = source.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
            let light = count % 4 == 1 ? image.map(Histogram.of) : nil
            DispatchQueue.main.async {
                if let image, let self, self.session === s { self.showFrame(image, jpeg, light) }
                waiting.lock(); pending = false; waiting.unlock()
            }
        }
        s.onChange = { [weak self, weak s] in
            guard let s else { return }
            let v = s.values, i = s.settings
            DispatchQueue.main.async { if self?.session === s { self?.values = v; self?.settings = i } }
        }
        s.onLost = { [weak self] error in DispatchQueue.main.async { if self?.session === s { self?.fail(error) } } }
        let photosOnly = wantsPhotos
        try await onQueue(s) {
            try s.connect(patience: patience, photos: photosOnly) { text in
                DispatchQueue.main.async { if self.attempt == mine { self.stage = 2; self.phase = .working(text) } }
            }
        }
        try still(mine)
        cameraName = s.cameraName
        if !isSimulated { UserDefaults.standard.set(cameraName, forKey: "cameraName") }
        password = ""
        if wantsPhotos { album.open(s, justTaken: 0); phase = .photos } else { phase = .live }
    }

    private func showFrame(_ image: CGImage, _ jpeg: Data, _ light: [Double]?) {
        frame = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)); latestJPEG = jpeg
        if showHistogram, let light { histogram = light }
        guard focusWay == .face else { return }
        finder.look(at: image) { [weak self] face, others in
            DispatchQueue.main.async {
                if let self, self.focusWay == .face, self.phase == .live { self.face = face; self.otherFaces = others }
            }
        }
    }

    private func onQueue<T>(_ s: RemoteSession, _ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in s.queue.async { c.resume(with: Result(catching: work)) } }
    }

    /// Runs something on the open connection, or explains that there isn't one.
    func onSession<T>(_ work: @escaping (RemoteSession) throws -> T) async throws -> T {
        guard let s = session else { throw CameraError.closed }
        return try await onQueue(s) { try work(s) }
    }

    private func fail(_ error: Error) {
        note("Shown to the user: \(error.localizedDescription)")
        leave(message: error.localizedDescription)
    }

    func disconnect() { leave(message: nil) }

    /// Before quitting: say goodbye to the camera and give the Mac its own Wi-Fi back.
    func finish() async {
        voice.stop(); claude.stop()
        if phase != .start { leave(message: nil) }
        await leaving?.value
    }

    /// Waits for the Mac to have its usual network again, up to 40 seconds.
    func backOnline() async {
        await leaving?.value
        guard let name = WiFi.interfaceName else { return }
        for _ in 0..<40 where NetworkAddress.ipv4(of: name) == nil { try? await Task.sleep(for: .seconds(1)) }
        try? await Task.sleep(for: .seconds(2))
    }

    private func leave(message: String?) {
        attempt += 1; turning = [:]; takenNow = 0; voiceWaits = false; enlarged = false
        album.close()
        let old = session, sim = simulator, wasOnWiFi = onCameraWiFi, camera = networkName,
            wasLive = phase == .live || phase == .photos
        session = nil; simulator = nil; onCameraWiFi = false; isSimulated = false; password = ""
        voice.stop()  // never leave the microphone open with nothing to control
        bluetooth.stopScan(); bluetooth.disconnect()
        frame = nil; latestJPEG = nil; photos = []; reviewing = nil; values = [:]; settings = [:]; busy = false
        spotSettling?.cancel(); spot = nil; forgetFaces(); focusWay = .auto
        problem = message; phase = .start
        leaving = Task {
            if let old {
                if wasLive && message == nil { try? await onQueue(old) { old.disconnect() } } else { old.cancel() }
            }
            sim?.stop()
            if wasOnWiFi { await WiFi.goHome(from: camera) }
        }
    }

    // MARK: Taking photos

    /// `announce` plays a sound, for when the person is in front of the camera and not at the Mac.
    func shoot(announce: Bool = false) {
        guard !busy, phase == .live || phase == .bluetooth else { return }
        Task {
            do { _ = try await take(); if announce { NSSound(named: "Glass")?.play() } } catch {
                if announce { NSSound(named: "Basso")?.play() }
            }
        }
    }

    /// Takes one photo the way the focus choice says, and returns the camera's preview if there is one.
    func take() async throws -> Data? {
        guard !busy else { throw CameraError.rejected(0x2019) }
        busy = true; problem = nil; reviewing = nil
        defer { busy = false }
        do {
            if phase == .bluetooth { try await bluetooth.takePhoto(); return nil }
            guard let s = session else { throw CameraError.closed }
            spotSettling?.cancel()
            switch focusWay {
            case .auto: try await onQueue(s) { try s.takePhoto() }
            case .spot: let p = spot ?? CGPoint(x: 0.5, y: 0.5); try await onQueue(s) { try s.takePhoto(focusingAt: p.x, p.y) }
            case .face:
                let finder = finder
                try await onQueue(s) {
                    try s.takePhoto {
                        if let p = finder.aim { return p }; throw CameraError.noFace
                    }
                }
            }
            takenNow += 1
            guard let jpeg = try? await onQueue(s, { try s.lastPhoto() }) else { return nil }
            if session === s, let image = NSImage(data: jpeg) {
                photos.append(image); if photos.count > 30 { photos.removeFirst() }
            }
            return jpeg
        } catch { if phase == .live || phase == .bluetooth { show(error) }; throw error }
    }

    // MARK: Photos on the camera

    /// Pauses live view and opens the camera's photos, with the ones just taken already chosen.
    func openPhotos() {
        guard phase == .live, !busy, let s = session else { return }
        let mine = attempt
        busy = true; problem = nil; reviewing = nil; spotSettling?.cancel()
        Task {
            defer { if attempt == mine { busy = false } }
            do {
                try await onQueue(s) { try s.showPhotos() }
                try still(mine)
                voiceWaits = voice.isOn; voice.stop()
                spot = nil; forgetFaces(); focusWay = .auto; frame = nil
                album.open(s, justTaken: takenNow); takenNow = 0
                phase = .photos
            } catch {
                guard attempt == mine else { return }
                // Still connected, so go back to where we were.
                do {
                    try await onQueue(s) { try s.backToLive() }
                    problem = "The camera wouldn't open its photos from live view. Disconnect, then choose Photos."
                } catch { if attempt == mine { fail(error) } }
            }
        }
    }

    func closePhotos() {
        guard phase == .photos, let s = session else { return }
        let mine = attempt
        album.close()
        phase = .working("Opening live view"); stage = 2; wantsPhotos = false
        Task {
            do {
                try await onQueue(s) { try s.backToLive() }
                try still(mine)
                phase = .live
                if voiceWaits { voiceWaits = false; voice.toggle() }
            } catch { if attempt == mine { fail(error) } }
        }
    }

    // MARK: Focus

    /// 0 not focused, 1 in focus, 2 tried and failed.
    var focusState: UInt32 { values[Prop.focusLock.rawValue] ?? 0 }
    private var gridMaximum: UInt32? { settings[Prop.focusPoint.rawValue]?.maximum }
    var squareSize: CGSize {
        let n = FocusGrid.size(gridMaximum); return CGSize(width: 1 / Double(n.columns), height: 1 / Double(n.rows))
    }

    private func focusWayChanged() {
        spotSettling?.cancel(); forgetFaces()
        if phase == .live, focusState != 0, !busy { run { try $0.releaseFocus() } }
        spot = focusWay == .spot ? spot ?? CGPoint(x: 0.5, y: 0.5) : nil
    }
    private func forgetFaces() { finder.forget(); face = nil; otherFaces = [] }

    func clickPicture(x: Double, y: Double) {
        guard focusWay == .face else { return placeSpot(x: x, y: y) }
        if finder.choose(at: CGPoint(x: x, y: y)),
            let picked = otherFaces.first(where: { $0.insetBy(dx: -0.02, dy: -0.02).contains(CGPoint(x: x, y: y)) })
        {
            otherFaces = otherFaces.filter { $0 != picked } + [face].compactMap { $0 }; face = picked
        }
    }

    func placeSpot(x: Double, y: Double, right: Int = 0, down: Int = 0, focusNow: Bool = true) {
        let p = FocusGrid.snapped(x: x, y: y, right: right, down: down, maximum: gridMaximum)
        spot = CGPoint(x: p.x, y: p.y)
        spotSettling?.cancel()
        guard focusNow, !busy else { return }
        let moving = right != 0 || down != 0
        spotSettling = Task {  // while arrow keys are moving the square, wait for it to stop
            if moving { try? await Task.sleep(for: .milliseconds(400)) }
            if !Task.isCancelled { run { try $0.focus(x: p.x, y: p.y) } }
        }
    }

    func moveSpot(right: Int, down: Int) {
        guard phase == .live, focusWay != .face else { return }
        let from = spot ?? CGPoint(x: 0.5, y: 0.5)
        placeSpot(x: from.x, y: from.y, right: right, down: down)
    }

    func releaseFocus() { spotSettling?.cancel(); spot = nil; run { try $0.releaseFocus() } }

    // MARK: Settings

    /// In aperture priority the camera picks the shutter speed, and so on. It accepts a step then, but nothing moves.
    func isSetByCamera(_ p: Prop) -> Bool {
        switch (p, values[Prop.mode.rawValue]) {
        case (.shutter, 3), (.shutter, 6), (.aperture, 4), (.aperture, 6): return true
        default: return false
        }
    }

    private func run(_ work: @escaping (RemoteSession) throws -> Void) {
        guard session != nil else { return }
        problem = nil
        Task { do { try await onSession(work) } catch { if phase == .live { show(error) } } }
    }

    func scale(_ p: Prop) -> DialScale { DialScale(p, value: values[p.rawValue], choices: settings[p.rawValue]?.choices ?? []) }

    /// Turns a dial. Clicks wait their turn, and the ones that undo each other are never sent.
    func turn(_ p: Prop, by clicks: Int) {
        guard phase == .live, clicks != 0, !isSetByCamera(p) else { return }
        let alreadyMoving = turning[p] != nil
        turning[p, default: 0] += clicks
        guard !alreadyMoving else { return }
        problem = nil
        let mine = attempt
        Task {
            while let left = turning[p], left != 0 {
                do {
                    if p == .iso {
                        let scale = scale(p), choices = settings[p.rawValue]?.choices ?? []
                        guard let i = scale.index, choices.indices.contains(i + left) else { break }
                        try await onSession { try $0.set(p, to: choices[i + left]) }
                        guard attempt == mine else { return }
                        turning[p, default: 0] -= left
                    } else {
                        try await onSession { try $0.step(p, up: left > 0) }
                        guard attempt == mine else { return }
                        turning[p, default: 0] -= left > 0 ? 1 : -1
                    }
                } catch {
                    guard attempt == mine else { return }
                    if phase == .live { show(error) }
                    break
                }
            }
            turning[p] = nil
        }
    }
    func set(_ p: Prop, _ v: UInt32) { run { try $0.set(p, to: v) } }

    // MARK: Claude

    func setClaude(_ on: Bool) {
        if on {
            do { try claude.start(); claudeOn = true } catch { note("Claude link failed: \(error)"); claudeOn = false }
        } else {
            claude.stop(); claudeOn = false
        }
        note("Claude \(claudeOn ? "on" : "off")")
        UserDefaults.standard.set(claudeOn, forKey: "claude")
    }
    func restoreClaude() { if UserDefaults.standard.bool(forKey: "claude") { setClaude(true) } }
}
