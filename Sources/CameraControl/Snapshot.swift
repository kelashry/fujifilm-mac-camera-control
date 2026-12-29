import AppKit
import CameraCore
import SwiftUI

/// Draws the app's own screens to files, using the simulated camera. For checking the layout:
/// `CameraControl --snapshot <folder> [picture to use as the scene]`
@MainActor
enum Snapshot {
    nonisolated static let normal = CGSize(width: 1160, height: 740), smallest = CGSize(width: 900, height: 580)

    static func run(into folder: URL, scene: String?) async {
        let model = Model(keepsPresets: false), view = NSHostingView(rootView: RootView(model: model))
        let window = NSWindow(
            contentRect: .init(origin: .zero, size: normal), styleMask: [.titled, .fullSizeContentView], backing: .buffered,
            defer: false)
        window.contentView = view
        func draw(_ v: NSView, _ name: String) {
            guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
        }
        func save(_ name: String, _ size: CGSize = normal) async {
            window.setContentSize(size)
            try? await Task.sleep(for: .milliseconds(400))
            draw(view, name)
        }
        await save("start")
        model.step = .wifi; model.phase = .working("Joining the camera's Wi-Fi"); await save("connecting")
        model.leavingMode = .live; model.mode = .photos; await save("switching"); model.leavingMode = nil; model.mode = .shutter
        model.phase = .joinByHand(name: "X100VI-EXAMPLE"); await save("join")
        model.cameraName = "X100VI"; model.phase = .bluetooth; await save("shutter-only"); model.phase = .start
        let sheet = NSHostingView(rootView: ClaudeSheet(model: model)); sheet.frame.size = sheet.fittingSize
        let side = NSWindow(contentRect: sheet.frame, styleMask: [.titled], backing: .buffered, defer: false);
        side.contentView = sheet
        try? await Task.sleep(for: .milliseconds(300)); draw(sheet, "claude")

        let picture = scene.flatMap { CGImageSourceCreateWithURL(URL(fileURLWithPath: $0) as CFURL, nil) }.flatMap {
            CGImageSourceCreateImageAtIndex($0, 0, nil)
        }
        model.simulate(scene: picture)
        for _ in 0..<50 where model.frame == nil { try? await Task.sleep(for: .milliseconds(100)) }
        let (grid, histogram) = (model.showGrid, model.showHistogram)
        model.showGrid = false; model.showHistogram = false
        await save("live")
        model.showHistogram = true; model.showGrid = true
        model.focusWay = .spot; model.placeSpot(x: 0.42, y: 0.35)
        model.set(.filmSimulation, 11); model.turn(.shutter, by: 3); model.turn(.exposureBias, by: 1); model.turn(.iso, by: 1)
        try? await Task.sleep(for: .seconds(1))
        _ = try? await model.take()
        await save("no-presets")
        model.savePreset(named: "Evening")
        model.set(.filmSimulation, 12); try? await Task.sleep(for: .seconds(1));
        model.savePreset(named: "Street, black and white")
        model.set(.filmSimulation, 11); try? await Task.sleep(for: .seconds(1))
        await save("spot"); await save("spot-small", smallest)
        let presetSheet = NSHostingView(rootView: PresetSheet(model: model, job: .new));
        presetSheet.frame.size = presetSheet.fittingSize
        side.setContentSize(presetSheet.fittingSize); side.contentView = presetSheet
        try? await Task.sleep(for: .milliseconds(300)); draw(presetSheet, "save-preset")
        model.enlarged = true; await save("enlarged"); model.enlarged = false
        model.focusWay = .face; try? await Task.sleep(for: .seconds(1))
        _ = try? await model.take()
        await save("face")
        model.reviewing = 0; await save("review")
        model.reviewing = nil
        let photos = FileManager.default.temporaryDirectory.appendingPathComponent("Camera Control")
        try? FileManager.default.removeItem(at: photos); model.album.use(folder: photos)
        model.change(to: .photos); await save("changing"); try? await Task.sleep(for: .seconds(3)); await save("photos")
        model.album.copyChosen(); try? await Task.sleep(for: .seconds(2)); await save("photos-saved");
        await save("photos-small", smallest)
        model.change(to: .live); try? await Task.sleep(for: .seconds(3)); await save("live-again")
        try? FileManager.default.removeItem(at: photos)
        model.showGrid = grid; model.showHistogram = histogram
        await model.finish()
    }
}
