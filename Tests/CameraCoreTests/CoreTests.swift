import XCTest
@testable import CameraCore

final class CoreTests: XCTestCase {
    // Bytes published by other projects from real cameras, not produced by this code.
    func testGreetingMatchesKnownBytes() {
        let d = Hello.request(name: "Mac")
        XCTAssertEqual(d.count, 82)
        XCTAssertEqual(d.prefix(28).hex, "52 00 00 00 01 00 00 00 f2 e4 53 8f ad a5 48 5d 87 b2 7f 0b d3 d5 de d0 00 00 00 00")
        XCTAssertEqual(d.dropFirst(28).prefix(8).hex, "4d 00 61 00 63 00 00 00")
    }

    func testGreetingLongNameStaysTerminated() {
        let d = Hello.request(name: String(repeating: "x", count: 90))
        XCTAssertEqual(d.count, 82); XCTAssertEqual(d.suffix(2).hex, "00 00")
    }

    func testRefusedGreeting() {
        XCTAssertNil(Hello.cameraName(afterLength: Data([5, 0, 0, 0, 0x19, 0x20, 0, 0])))
    }

    func testParsesCapturedSettingDescriptions() {
        var d = Data(); d.u32(3)
        let iso: [UInt8] = [
            6, 0, 1, 0xff, 0xff, 0xff, 0xff, 0, 0x19, 0, 0x80, 2, 3, 0, 0x90, 1, 0, 0x80, 0, 0x19, 0, 0x80, 0x90, 1, 0, 0,
        ]
        let ev: [UInt8] = [3, 0, 1, 0, 0, 0, 0, 2, 3, 0, 0xb3, 0xfe, 0, 0, 0x4d, 1]
        let focus: [UInt8] = [6, 0, 1, 0, 0, 0, 0, 4, 4, 2, 3, 1, 0, 0, 0, 0, 7, 7, 9, 0x10, 1, 0, 0, 0]
        for (code, b) in [(UInt16(0xd02a), iso), (0x5010, ev), (0xd17c, focus)] {
            d.u32(UInt32(b.count + 6)); d.u16(code); d.append(contentsOf: b)
        }
        let s = SettingInfo.parseList(d)
        XCTAssertEqual(s.map(\.code), [0xd02a, 0x5010, 0xd17c])
        XCTAssertEqual(s[0].choices.map(Show.iso), ["Auto ≤400", "Auto ≤6400", "400"])
        XCTAssertEqual(Show.iso(s[0].current), "Auto ≤6400")
        XCTAssertEqual(s[1].choices.map(Show.exposure), ["−⅓", "0", "+⅓"])
        XCTAssertEqual(s[2].maximum, 0x1009_0707)
    }

    func testDamagedDescriptionsDoNotCrash() {
        for n in 0..<400 {
            var g = SystemRandomNumberGenerator()
            _ = SettingInfo.parseList(Data((0..<n).map { _ in UInt8.random(in: 0...255, using: &g) }))
        }
    }

    func testReadableValues() {
        XCTAssertEqual(Show.shutter(0x8000_0000 | 256_000), "1/250")
        XCTAssertEqual(Show.shutter(0x8000_0000 | 60_000), "1/60")
        XCTAssertEqual(Show.shutter(2000), "2″")
        XCTAssertEqual(Show.shutter(0xffff_ffff), "Auto")
        XCTAssertEqual(Show.aperture(800), "ƒ/8"); XCTAssertEqual(Show.aperture(560), "ƒ/5.6");
        XCTAssertEqual(Show.aperture(1600), "ƒ/16")
        XCTAssertEqual(Show.exposure(UInt32(UInt16(bitPattern: -1667))), "−1⅔")
        XCTAssertEqual(Show.exposure(3000), "+3")
    }

    func testFocusGrid() {
        XCTAssertEqual(FocusGrid.point(x: 0, y: 0, current: 0x0302_0404, maximum: 0x1009_0707), 0x0302_0101)
        XCTAssertEqual(FocusGrid.point(x: 1, y: 1, current: 0x0302_0404, maximum: 0x1009_0707), 0x0302_0707)
        XCTAssertEqual(FocusGrid.point(x: 0.5, y: 0.5, current: 0x0302_0404, maximum: 0x1009_0707), 0x0302_0404)
        XCTAssertEqual(FocusGrid.point(x: 0.9, y: 0.1, current: nil, maximum: nil), 0x0302_0701)
    }

    func testGateRefusesEverythingElse() {
        let allowed = (0...UInt16.max).filter {
            Gate.allows(Packet(kind: .command, code: $0, transaction: 1, body: Data([0x01, 0xdf, 0, 0])))
        }
        // Pieces of a photo need a length as well: see testGateLimitsPieces.
        XCTAssertEqual(Set(allowed), Gate.commands.subtracting([0x101b]))
        for forbidden: UInt16 in [0x100b, 0x100c, 0x100d, 0x100f, 0x900c, 0x900d, 0x901d, 0x9040, 0x9041] {
            XCTAssertFalse(allowed.contains(forbidden))
        }
        let writable = (0...UInt32(UInt16.max)).filter { p in
            var b = Data(); b.u32(p); return Gate.allows(Packet(kind: .command, code: 0x1016, transaction: 1, body: b))
        }
        XCTAssertEqual(Set(writable), Gate.writable)
    }
}

final class VoiceTests: XCTestCase {
    func testOnlyTheOneCommand() {
        for yes in ["take picture", "Take a picture.", "okay smile, take the picture", "TAKE PICTURE please"] {
            XCTAssertTrue(VoicePhrase.heard(in: yes), yes)
        }
        for no in [
            "", "take", "picture", "nice picture", "take that picture frame down", "don't take a picture", "do not take picture",
            "take a photo", "we take a long time, picture this", "retake picture",
        ] {
            XCTAssertFalse(VoicePhrase.heard(in: no), no)
        }
    }
}

final class LinkTests: XCTestCase {
    func testAskAndAnswer() throws {
        let path = NSTemporaryDirectory() + "cc-\(getpid()).sock"
        XCTAssertThrowsError(try ControlLink.ask("status", [:], path: path))
        let server = ControlServer(path: path) { tool, args, reply in
            reply(.init("\(tool) \(args["x"] ?? "")", images: [Data(count: 300_000)]))
        }
        try server.start()
        var info = stat(); stat(path, &info); XCTAssertEqual(info.st_mode & 0o777, 0o600)
        for _ in 0..<3 {
            XCTAssertEqual(try ControlLink.ask("look", ["x": 5], path: path), .init("look 5", images: [Data(count: 300_000)]))
        }
        server.stop()
        XCTAssertThrowsError(try ControlLink.ask("status", [:], path: path))
    }
}

final class FaceTests: XCTestCase {
    let ann = CGRect(x: 0.2, y: 0.2, width: 0.1, height: 0.15), bob = CGRect(x: 0.7, y: 0.2, width: 0.2, height: 0.3)

    func testStartsWithTheBiggestFaceAndKeepsTheOneChosen() {
        var t = FaceTracker(); t.update([ann, bob])
        XCTAssertEqual(t.face, bob)
        XCTAssertFalse(t.choose(at: CGPoint(x: 0.5, y: 0.9)))
        XCTAssertTrue(t.choose(at: CGPoint(x: 0.25, y: 0.27)))
        for _ in 0..<20 { t.update([bob, ann]) }
        XCTAssertEqual(t.face!.midX, ann.midX, accuracy: 0.001)
    }

    func testFollowsMovementAndSurvivesABlink() {
        var t = FaceTracker(); let start = Date(); t.update([ann, bob], at: start)
        for i in 1...10 {
            t.update([ann, bob.offsetBy(dx: -0.03 * CGFloat(i), dy: 0)], at: start.addingTimeInterval(Double(i) * 0.1))
        }
        XCTAssertEqual(t.face!.midX, 0.5, accuracy: 0.05)
        t.update([ann], at: start.addingTimeInterval(1.2)); XCTAssertEqual(t.face!.midX, 0.5, accuracy: 0.05)
        t.update([ann], at: start.addingTimeInterval(3)); XCTAssertEqual(t.face, ann)
        t.update([], at: start.addingTimeInterval(5)); XCTAssertNil(t.face)
    }

    func testSnapping() {
        let max: UInt32 = 0x1009_0d09
        XCTAssertEqual(FocusGrid.snapped(x: 0.5, y: 0.5, maximum: max).x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(FocusGrid.snapped(x: 0.99, y: 0, right: 3, down: -2, maximum: max).x, 12.5 / 13, accuracy: 0.0001)
        for c in 0..<13 {
            for r in 0..<9 {  // the square drawn is always the square sent
                let p = FocusGrid.snapped(x: (Double(c) + 0.5) / 13, y: (Double(r) + 0.5) / 9, maximum: max)
                XCTAssertEqual(
                    FocusGrid.point(x: p.x, y: p.y, current: 0x0302_0705, maximum: max),
                    0x0302_0000 | UInt32(c + 1) << 8 | UInt32(r + 1))
            }
        }
    }

    func testDialNeighbours() {
        func around(_ d: DialScale) -> [String] { d.index.map { i in (i - 1...i + 1).map { d.labels[$0] } } ?? [] }
        XCTAssertEqual(around(DialScale(.shutter, value: 0x8000_0000 | 250_000)), ["1/200", "1/250", "1/320"])
        XCTAssertEqual(around(DialScale(.shutter, value: 1000)), ["1.3″", "1″", "1/1.3"])
        XCTAssertEqual(around(DialScale(.aperture, value: 800)), ["ƒ/7.1", "ƒ/8", "ƒ/9"])
        XCTAssertEqual(around(DialScale(.exposureBias, value: 0)), ["−⅓", "0", "+⅓"])
        XCTAssertEqual(DialScale(.iso, value: 400, choices: [200, 400]).index, 1)
        XCTAssertNil(DialScale(.shutter, value: 0xffff_ffff).index); XCTAssertNil(DialScale(.aperture, value: 0).index)
        XCTAssertNil(DialScale(.iso, value: 123, choices: [200, 400]).index)
        XCTAssertEqual(Show.exposure(thirds: -4), "−1⅓")
    }
}

final class SessionTests: XCTestCase {
    func connected() throws -> (SimulatedCamera, RemoteSession) {
        let cam = SimulatedCamera(); try cam.start()
        let s = RemoteSession(host: "127.0.0.1", ports: cam.ports, interface: nil, clientName: "Test")
        addTeardownBlock {
            s.queue.sync { s.disconnect() }; cam.stop()
        }
        try s.queue.sync { try s.connect(patience: 3) { _ in } }
        return (cam, s)
    }

    func testConnectsAndReadsSettings() throws {
        let (_, s) = try connected()
        XCTAssertEqual(s.cameraName, "SIMULATED")
        XCTAssertEqual(Show.value(.filmSimulation, s.values[0xd001]!), "Classic Neg.")
        XCTAssertEqual(s.settings[0xd001]?.choices.count, 20)
    }

    func testLiveViewFrames() throws {
        let (_, s) = try connected()
        let got = expectation(description: "frames"); got.expectedFulfillmentCount = 5; got.assertForOverFulfill = false
        s.onFrame = {
            XCTAssertEqual($0.prefix(3).hex, "ff d8 ff"); got.fulfill()
        }
        wait(for: [got], timeout: 5)
    }

    func testPhotoAndPreview() throws {
        let (cam, s) = try connected()
        for n in 1...3 {
            let jpeg = try s.queue.sync { () -> Data in
                try s.takePhoto(); return try s.lastPhoto()
            }
            XCTAssertGreaterThan(jpeg.count, 1000); XCTAssertEqual(cam.photosTaken, n)
        }
    }

    func testChangingSettings() throws {
        let (_, s) = try connected()
        try s.queue.sync {
            try s.set(.iso, to: 800); XCTAssertEqual(s.values[0xd02a], 800)
            try s.set(.filmSimulation, to: 11); XCTAssertEqual(s.values[0xd001], 11)
            try s.step(.shutter, up: true); XCTAssertEqual(Show.shutter(s.values[0xd240]!), "1/320")
            try s.step(.aperture, up: false); XCTAssertEqual(Show.aperture(s.values[0x5007]!), "ƒ/7.1")
            try s.step(.exposureBias, up: false); XCTAssertEqual(Show.exposure(s.values[0x5010]!), "−⅓")
            try s.focus(x: 0.9, y: 0.1); try s.releaseFocus()
            XCTAssertThrowsError(try s.set(.iso, to: 123)) { XCTAssertEqual($0 as? CameraError, .notAllowed) }
        }
    }

    func testLockedDialIsRefusedButConnectionSurvives() throws {
        let (cam, s) = try connected()
        cam.locked = [0xd240]
        try s.queue.sync { () throws -> Void in
            XCTAssertThrowsError(try s.step(.shutter, up: true)) { XCTAssertEqual($0 as? CameraError, .rejected(0x201c)) }
        }
        try s.queue.sync { try s.takePhoto() }
    }

    func testLostCameraIsReportedOnce() throws {
        let cam = SimulatedCamera(); try cam.start()
        let s = RemoteSession(host: "127.0.0.1", ports: cam.ports, interface: nil, clientName: "Test")
        XCTAssertNoThrow(try s.queue.sync { try s.connect(patience: 3) { _ in } })
        let gone = expectation(description: "lost"); s.onLost = { _ in gone.fulfill() }
        cam.dropClient()
        wait(for: [gone], timeout: 5); cam.stop()
    }

    func testRefusedThenAcceptedOnTheSameConnection() throws {
        let cam = SimulatedCamera(); cam.refusals = 2; try cam.start(); defer { cam.stop() }
        let s = RemoteSession(host: "127.0.0.1", ports: cam.ports, interface: nil, clientName: "Test")
        try s.queue.sync {
            try s.connect(patience: 3) { _ in }; s.disconnect()
        }
        XCTAssertEqual(cam.connections, 1)
    }

    func testWaitsForOKOnTheCamera() throws {
        let cam = SimulatedCamera(); cam.secondsUntilOK = 4; try cam.start(); defer { cam.stop() }
        let s = RemoteSession(host: "127.0.0.1", ports: cam.ports, interface: nil, clientName: "Test")
        try s.queue.sync {
            try s.connect(patience: 1) { _ in }; s.disconnect()
        }
        XCTAssertEqual(cam.connections, 1)
    }

    func testSilentCameraGivesUp() throws {
        let cam = SimulatedCamera(); cam.secondsUntilOK = 5; try cam.start(); defer { cam.stop() }
        let s = RemoteSession(host: "127.0.0.1", ports: cam.ports, interface: nil, clientName: "Test")
        s.greetingPatience = 1
        XCTAssertThrowsError(try s.queue.sync { try s.connect(patience: 3) { _ in } }) {
            XCTAssertEqual($0 as? CameraError, .timedOut)
        }
    }

    func testCameraEndingTheSessionIsNotShownAsAnError() throws {
        let (cam, s) = try connected()
        let gone = expectation(description: "ended")
        s.onLost = {
            XCTAssertEqual($0 as? CameraError, .endedByCamera); gone.fulfill()
        }
        cam.sayGoodbye()
        wait(for: [gone], timeout: 5)
    }

    func testPhotoWaitsForFocus() throws {
        let (cam, s) = try connected()
        try s.queue.sync {
            try s.takePhoto(focusingAt: 0.5, 0.5); try s.takePhoto(focusingAt: 0.2, 0.2)
        }
        XCTAssertEqual(cam.log, ["focus", "result 1", "photo", "release", "focus", "result 1", "photo"])
    }

    func testNoPhotoWhenFocusFails() throws {
        let (cam, s) = try connected()
        cam.focusResult = 2
        try s.queue.sync { () throws -> Void in
            XCTAssertThrowsError(try s.takePhoto(focusingAt: 0.5, 0.5)) { XCTAssertEqual($0 as? CameraError, .noFocus) }
        }
        XCTAssertEqual(cam.photosTaken, 0)
        cam.focusResult = 1
        try s.queue.sync { try s.takePhoto(focusingAt: 0.5, 0.5) }  // and it still works afterwards
        XCTAssertEqual(cam.photosTaken, 1)
    }

    func testNoPhotoWhenFocusNeverAnswers() throws {
        let (cam, s) = try connected()
        cam.focusResult = 0
        try s.queue.sync { () throws -> Void in
            XCTAssertThrowsError(try s.takePhoto(focusingAt: 0.5, 0.5, patience: 0.8)) {
                XCTAssertEqual($0 as? CameraError, .noFocus)
            }
        }
        XCTAssertEqual(cam.photosTaken, 0)
    }

    func testFocusesAgainWhenTheFaceMoves() throws {
        let (cam, s) = try connected()
        var places = [CGPoint(x: 0.3, y: 0.4), CGPoint(x: 0.6, y: 0.4)]  // moves once, then stays
        try s.queue.sync { try s.takePhoto { places.count > 1 ? places.removeFirst() : places[0] } }
        XCTAssertEqual(cam.log.filter { $0 == "focus" }.count, 2)
        XCTAssertEqual(cam.log.last, "photo"); XCTAssertEqual(cam.photosTaken, 1)
    }

    func testNoPhotoWithoutAFaceOrIfItKeepsMoving() throws {
        let (cam, s) = try connected()
        try s.queue.sync { () throws -> Void in
            XCTAssertThrowsError(try s.takePhoto { throw CameraError.noFace }) { XCTAssertEqual($0 as? CameraError, .noFace) }
        }
        var x = 0.0
        try s.queue.sync { () throws -> Void in
            XCTAssertThrowsError(
                try s.takePhoto {
                    x += 0.15; return CGPoint(x: x, y: 0.5)
                }
            ) { XCTAssertEqual($0 as? CameraError, .keptMoving) }
        }
        XCTAssertEqual(cam.photosTaken, 0)
    }

    func testExposureGoesToAChosenValue() throws {
        let (_, s) = try connected()
        for goal in [4, -5, 0] {
            try s.queue.sync { try s.setExposure(thirds: goal) }
            XCTAssertEqual(Show.exposureThirds(s.values[Prop.exposureBias.rawValue]!), goal)
        }
    }

    func testPresetComesBackAfterChanges() throws {
        let (_, s) = try connected()
        Thread.sleep(forTimeInterval: 0.6)
        try s.queue.sync {
            let saved = Preset(name: "A", from: s.values)
            XCTAssertEqual(saved.values.count, 8); XCTAssertTrue(saved.matches(s.values))
            try s.set(.filmSimulation, to: 12); try s.set(.iso, to: 3200); try s.set(.flash, to: 0x8009)
            for _ in 0..<4 { try s.step(.shutter, up: true); try s.step(.aperture, up: false) }
            try s.setExposure(thirds: -5)
            XCTAssertFalse(saved.matches(s.values))
            XCTAssertEqual(try s.apply(saved), [])
            XCTAssertTrue(saved.matches(s.values))
            XCTAssertEqual(try s.apply(saved), [])  // already there
        }
    }

    func testPresetSaysWhatItCouldNotSet() throws {
        let (cam, s) = try connected()
        Thread.sleep(forTimeInterval: 0.6)
        try s.queue.sync {
            let saved = Preset(name: "A", from: s.values)
            try s.step(.aperture, up: true); try s.set(.filmSimulation, to: 12)
            cam.locked = [Prop.aperture.rawValue]
            XCTAssertEqual(try s.apply(saved), [.aperture])
            XCTAssertTrue(saved.matches(.filmSimulation, s.values))
        }
    }

    func testPresetLeavesOutWhatTheCameraDecides() throws {
        var now: [UInt16: UInt32] = [0x500e: 3, 0xd240: 0x8000_ea60, 0x5007: 280, 0xd02a: 400]
        XCTAssertNil(Preset(name: "", from: now).values[0xd240]); XCTAssertEqual(Preset(name: "", from: now).values[0x5007], 280)
        now[0x500e] = 1; now[0xd240] = 0xffff_ffff
        XCTAssertNil(Preset(name: "", from: now).values[0xd240])
        let p = Preset(name: "Été", from: now)
        XCTAssertEqual(try JSONDecoder().decode([Preset].self, from: JSONEncoder().encode([p])), [p])
        XCTAssertFalse(Preset(name: "", from: [:]).matches(now))
    }

    func testManualFocusIsExplained() throws {
        let (cam, s) = try connected()
        cam.setManualFocus(); Thread.sleep(forTimeInterval: 0.6)
        try s.queue.sync { () throws -> Void in
            XCTAssertThrowsError(try s.takePhoto(focusingAt: 0.5, 0.5)) { XCTAssertEqual($0 as? CameraError, .manualFocus) }
        }
        XCTAssertEqual(cam.photosTaken, 0)
    }

    func testNoCamera() {
        let s = RemoteSession(
            host: "127.0.0.1", ports: .init(control: 1, events: 1, video: 1), interface: nil, clientName: "Test")
        XCTAssertThrowsError(try s.queue.sync { try s.connect(patience: 1) { _ in } })
    }

    func testReconnect() throws {
        let (cam, s) = try connected()
        s.queue.sync { s.disconnect() }
        let again = RemoteSession(host: "127.0.0.1", ports: cam.ports, interface: nil, clientName: "Test")
        try again.queue.sync {
            try again.connect(patience: 3) { _ in }; try again.takePhoto(); again.disconnect()
        }
    }
}

final class PhotoTests: XCTestCase {
    private func setUpAll(photos: Bool) throws -> (SimulatedCamera, RemoteSession, URL) {
        let cam = SimulatedCamera(); try cam.start()
        let s = RemoteSession(host: "127.0.0.1", ports: cam.ports, interface: nil, clientName: "Test")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("photos-\(UUID().uuidString)")
        addTeardownBlock {
            s.queue.sync { s.disconnect() }; cam.stop(); try? FileManager.default.removeItem(at: folder)
        }
        try s.queue.sync { try s.connect(patience: 5, photos: photos) { _ in } }
        return (cam, s, folder)
    }

    func testCopiesWholePhotosOnce() throws {
        let (cam, s, folder) = try setUpAll(photos: true)
        try s.queue.sync {
            XCTAssertEqual(s.photoIDs.count, 11)
            let seen = try XCTUnwrap(try s.glance(at: 1))
            XCTAssertEqual(seen.photo.name, "DSCF0011.JPG"); XCTAssertNotNil(seen.thumbnail); XCTAssertNil(seen.photo.size)
            var steps: [Double] = []
            let first = try s.copy(1, to: PhotoFolder(folder)) { steps.append($0) }
            XCTAssertTrue(first.isNew); XCTAssertEqual(steps.count, 3); XCTAssertEqual(steps.last, 1)
            XCTAssertEqual(try Data(contentsOf: first.file), cam.wholeFile(1))
            // Known again later, even under another name.
            let renamed = folder.appendingPathComponent("mine.jpg")
            try FileManager.default.moveItem(at: first.file, to: renamed)
            let second = try s.copy(1, to: PhotoFolder(folder)) { _ in }
            XCTAssertFalse(second.isNew); XCTAssertEqual(second.file.lastPathComponent, "mine.jpg")
        }
    }

    func testOddPiecesStillFitTogether() throws {
        let (cam, s, folder) = try setUpAll(photos: true)
        cam.pieceLimit = 300_001
        try s.queue.sync {
            XCTAssertEqual(try Data(contentsOf: s.copy(2, to: PhotoFolder(folder)) { _ in }.file), cam.wholeFile(2))
        }
    }

    func testNeverReplacesAFile() throws {
        let (_, s, folder) = try setUpAll(photos: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let mine = folder.appendingPathComponent("DSCF0011.JPG"); try Data("mine".utf8).write(to: mine)
        try s.queue.sync {
            XCTAssertEqual(try s.copy(1, to: PhotoFolder(folder)) { _ in }.file.lastPathComponent, "DSCF0011 2.JPG")
        }
        XCTAssertEqual(try Data(contentsOf: mine), Data("mine".utf8))
    }

    func testStoppingLeavesNothingBehind() throws {
        let (_, s, folder) = try setUpAll(photos: true)
        try s.queue.sync {
            XCTAssertThrowsError(try s.copy(1, to: PhotoFolder(folder)) { _ in s.stopCopying() }) {
                XCTAssertEqual($0 as? CameraError, .stopped)
            }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
            s.stopCopying(false); XCTAssertTrue(try s.copy(1, to: PhotoFolder(folder)) { _ in }.isNew)
        }
    }

    /// Each mode has its own connection, one after another to the same camera.
    func testLiveViewThenPhotosThenLiveView() throws {
        let (cam, live, folder) = try setUpAll(photos: false)
        try live.queue.sync {
            try live.takePhoto(); live.disconnect()
        }
        func again(photos: Bool, _ use: (RemoteSession) throws -> Void) throws {
            let s = RemoteSession(host: "127.0.0.1", ports: cam.ports, interface: nil, clientName: "Test")
            try s.queue.sync {
                try s.connect(patience: 5, photos: photos) { _ in }; defer { s.disconnect() }
                try use(s)
            }
        }
        try again(photos: true) {
            XCTAssertEqual($0.photoIDs.count, 12)
            XCTAssertEqual(try $0.copy(1, to: PhotoFolder(folder)) { _ in }.file.lastPathComponent, "DSCF0012.JPG")
        }
        try again(photos: false) { try $0.takePhoto() }
        XCTAssertEqual(cam.photosTaken, 2)
    }

    func testNamesCannotLeaveTheFolder() {
        for bad in ["../x.jpg", "/etc/x", ".hidden", "", "a b.jpg", "a\u{0}/b"] { XCTAssertNil(CardPhoto.safe(bad), bad) }
        XCTAssertEqual(CardPhoto.safe("_DSF0001.JPG"), "_DSF0001.JPG")
    }

    func testDamagedPhotoDetailsDoNotCrash() {
        for n in 0..<400 {
            var g = SystemRandomNumberGenerator()
            let d = Data((0..<n).map { _ in UInt8.random(in: 0...255, using: &g) })
            _ = CardPhoto(id: 1, info: d, sized: true); _ = CardPhoto.list(d)
        }
    }

    func testGateLimitsPieces() {
        func piece(_ length: UInt32) -> Packet {
            var b = Data(); [1, 0, length].forEach { b.u32($0) }
            return Packet(kind: .command, code: 0x101b, transaction: 1, body: b)
        }
        XCTAssertTrue(Gate.allows(piece(1 << 20))); XCTAssertFalse(Gate.allows(piece(1 << 20 + 1)))
        for code: UInt16 in [0x100b, 0x100c, 0x100d, 0x100f] {
            XCTAssertFalse(Gate.allows(Packet(kind: .command, code: code, transaction: 1)))
        }
    }
}
