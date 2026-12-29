import AppKit
import CameraCore

/// What Claude can do through the app. Every request goes through the same functions as the buttons.
extension Model {
    struct Refusal: LocalizedError {
        let errorDescription: String?
        /// What the log says instead, when the message holds something private.
        let forLog: String?
        init(_ s: String, forLog: String? = nil) { errorDescription = s; self.forLog = forLog }
    }

    static let claudeSettings: [(name: String, prop: Prop)] = [
        ("film_simulation", .filmSimulation), ("white_balance", .whiteBalance), ("iso", .iso), ("flash", .flash),
        ("self_timer", .selfTimer),
    ]

    func answerClaude(_ tool: String, _ a: [String: Any]) async -> ControlLink.Reply {
        guard claudeTask == nil else { return .init("The camera is still busy with Claude's last request.", failed: true) }
        note("Claude asked for \(tool)")
        do {
            switch tool {
            case "camera_status": return .init(statusForClaude)
            case "see_live_view":
                guard phase == .live, let jpeg = latestJPEG else {
                    throw Refusal("Live view isn't open. Use photo_session, or ask the user to open live view.")
                }
                return .init("What the camera sees now.", images: [Self.small(jpeg)])
            case "change_settings":
                claudeTask = "Changing settings"; defer { claudeTask = nil }
                let missed = try await change(a)
                return .init((missed ?? "Done.") + "\n" + statusForClaude)
            case "take_photo":
                claudeTask = "Taking a photo"; defer { claudeTask = nil }
                return try await onePhoto(a)
            case "photo_session":
                claudeTask = "Taking photos"; defer { claudeTask = nil }
                return try await photoSession(a["shots"] as? [[String: Any]] ?? [])
            default: throw Refusal("There is no such tool.")
            }
        } catch {
            note("Claude was told: \((error as? Refusal)?.forLog ?? error.localizedDescription)")
            return .init(error.localizedDescription, failed: true)
        }
    }

    private var statusForClaude: String {
        switch phase {
        case .live:
            var lines = [
                "Live view is open on \(cameraName)\(isSimulated ? " (simulated, not a real camera)" : "").",
                "Focus choice: \(focusWay.rawValue).\(focusWay == .face ? (face == nil ? " No face in view." : " A face is in view.") : "")",
                "Battery \(text(.battery)), \(text(.shotsLeft)) shots left, mode \(text(.mode)), shutter \(text(.shutter)), aperture \(text(.aperture)), exposure \(text(.exposureBias)).",
            ]
            for (name, prop) in Self.claudeSettings {
                guard let info = settings[prop.rawValue], info.writable, !info.choices.isEmpty else { continue }
                lines.append(
                    "\(name): \(text(prop)). Accepts: \(info.choices.map { Show.value(prop, $0) }.joined(separator: ", "))")
            }
            if !presets.isEmpty {
                lines.append("Presets: " + presets.map { "\($0.name) (\($0.summary))" }.joined(separator: "; "))
            }
            return lines.joined(separator: "\n")
        case .photos:
            return "The user is copying photos from \(cameraName). Shooting has to wait until they go back to live view."
        case .bluetooth:
            return
                "\(cameraName) is connected over Bluetooth. take_photo works and the Mac stays online. Settings, focus choices and previews need photo_session."
        case .start:
            return remembered == nil
                ? "No camera is paired yet. The user needs to pair one in the app first."
                : "Not connected. \(rememberedName) is paired: take_photo will connect over Bluetooth, and photo_session will open live view. The camera must be switched on."
                    + (presets.isEmpty ? "" : " Presets: \(presets.map(\.name).joined(separator: ", ")).")
        default: return "The app is connecting to the camera."
        }
    }

    /// Applies a preset first, then anything asked for on top of it. Returns what the preset couldn't set.
    private func change(_ a: [String: Any]) async throws -> String? {
        let wanted = Self.claudeSettings.filter { a[$0.name] != nil }
        guard phase == .live else {
            throw Refusal("Settings can only change while live view is open. Use photo_session instead.")
        }
        var missed: String?
        if let name = a["preset"] as? String {
            guard let p = preset(named: name) else {
                throw Refusal(
                    presets.isEmpty
                        ? "There are no presets yet. The user can save one in the app's live view."
                        : "There's no preset called \(name). There are: \(presets.map(\.name).joined(separator: ", ")).",
                    forLog: "There's no such preset.")
            }
            missed = try await apply(p)
        }
        for (name, prop) in wanted {
            let said = "\(a[name]!)"
            func plain(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
            let choices = settings[prop.rawValue]?.choices ?? []
            guard let v = choices.first(where: { plain(Show.value(prop, $0)) == plain(said) }) else {
                throw Refusal(
                    "\(name) can't be \(said). It accepts: \(choices.map { Show.value(prop, $0) }.joined(separator: ", ")).")
            }
            if values[prop.rawValue] != v { try await onSession { try $0.set(prop, to: v) } }
        }
        if let stops = a["exposure"] as? Double {
            try await onSession { try $0.setExposure(thirds: Int((max(-3, min(3, stops)) * 3).rounded())) }
        }
        return missed
    }

    private func applyFocus(_ a: [String: Any]) throws {
        if let name = a["focus"] as? String {
            guard let way = FocusWay(rawValue: name) else { throw Refusal("focus must be auto, spot or face.") }
            focusWay = way
        }
        if let x = a["x"] as? Double, let y = a["y"] as? Double {
            guard focusWay == .spot else { throw Refusal("x and y only work with focus set to spot.") }
            placeSpot(x: x, y: y, focusNow: false)
        }
    }

    private func onePhoto(_ a: [String: Any]) async throws -> ControlLink.Reply {
        if phase == .live {
            try applyFocus(a)
            if focusWay == .face { try await waitForFace() }
            let jpeg = try await take()
            return .init(
                "Photo taken\(focusWay == .auto ? "" : ", in focus"). It's on the memory card."
                    + (jpeg == nil ? " No preview came back." : ""), images: jpeg.map { [Self.small($0)] } ?? [])
        }
        if let f = a["focus"] as? String, f != "auto" {
            throw Refusal("Choosing the focus needs live view. Use photo_session, or leave focus out to shoot over Bluetooth.")
        }
        if phase == .start {
            guard let id = remembered else {
                throw Refusal("No camera is paired yet. The user needs to pair one in the app first.")
            }
            try await connectAndWait(id, name: rememberedName, mode: .shutter)
        }
        guard phase == .bluetooth else { throw Refusal("The app is still connecting. Try again in a moment.") }
        _ = try await take()
        return .init("Shutter pressed over Bluetooth. There's no preview or confirmation this way.")
    }

    private func photoSession(_ shots: [[String: Any]]) async throws -> ControlLink.Reply {
        guard (1...10).contains(shots.count) else { throw Refusal("Give between 1 and 10 shots.") }
        let wasOpen = phase == .live
        if !wasOpen {
            guard phase != .photos else {
                throw Refusal("The user is copying photos. Ask them to choose Live view in the app first.")
            }
            guard phase == .start || phase == .bluetooth else { throw Refusal("The app is busy connecting.") }
            guard let id = remembered else {
                throw Refusal("No camera is paired yet. The user needs to pair one in the app first.")
            }
            try await connectAndWait(id, name: rememberedName, mode: .live)
        }
        var lines: [String] = [], pictures: [Data] = [], taken = 0
        for (i, shot) in shots.enumerated() {
            claudeTask = "Taking photo \(i + 1) of \(shots.count)"
            do {
                if let s = shot["wait_seconds"] as? Double { try await Task.sleep(for: .seconds(max(0, min(60, s)))) }
                if let missed = try await change(shot) { lines.append("Photo \(i + 1): \(missed)") }
                try applyFocus(shot)
                if focusWay == .face { try await waitForFace() }
                if let jpeg = try await take() {
                    pictures.append(Self.small(jpeg)); lines.append("Photo \(i + 1): taken, preview \(pictures.count) below.")
                } else {
                    lines.append("Photo \(i + 1): taken, no preview came back.")
                }
                taken += 1
            } catch { lines.append("Photo \(i + 1): not taken. \(error.localizedDescription)") }
            if phase != .live { lines.append("The connection to the camera ended."); break }
        }
        if !wasOpen { claudeTask = "Going back online"; if phase != .start { disconnect() }; await backOnline() }
        return .init(lines.joined(separator: "\n"), images: pictures, failed: taken == 0)
    }

    /// Faces take a moment to be found after live view opens.
    private func waitForFace() async throws {
        for _ in 0..<30 where face == nil { try await Task.sleep(for: .milliseconds(100)) }
        if face == nil { throw CameraError.noFace }
    }

    /// Small enough that ten previews fit in one answer.
    static func small(_ jpeg: Data) -> Data {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 800,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                ] as CFDictionary)
        else { return jpeg }
        return NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.6]) ?? jpeg
    }
}

/// Getting Claude connected: its desktop app installs a small extension that ships inside this app.
enum ClaudeSetup {
    static var app: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") }
    static var extensionFile: URL? { Bundle.main.url(forResource: "Camera Control", withExtension: "mcpb") }
    static var command: String { "claude mcp add camera-control -- '\(Bundle.main.bundlePath)/Contents/MacOS/camera-mcp'" }

    static func install() async -> Bool {
        guard let app, let file = extensionFile else { return false }
        return (try? await NSWorkspace.shared.open([file], withApplicationAt: app, configuration: .init())) != nil
    }
}
