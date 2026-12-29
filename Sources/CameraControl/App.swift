import CameraCore
import SwiftUI

@main
struct CameraControlApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    var body: some Scene {
        Window("Camera Control", id: "main") {
            RootView(model: delegate.model).frame(minWidth: 900, minHeight: 580)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1160, height: 740)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Choose Download Folder…") { delegate.model.album.chooseFolder() }
                Button("Open Download Folder") { delegate.model.album.openFolder() }
            }
            CommandGroup(replacing: .help) {
                Button("Show Log in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Log.shared.url]) }
            }
        }
    }
}

@MainActor
final class Delegate: NSObject, NSApplicationDelegate {
    let model = Model()

    func applicationDidFinishLaunching(_ n: Notification) {
        note("Camera Control started on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), CommandLine.arguments.count > i + 1 {
            let scene = CommandLine.arguments.count > i + 2 ? CommandLine.arguments[i + 2] : nil
            Task {
                await Snapshot.run(into: URL(fileURLWithPath: CommandLine.arguments[i + 1]), scene: scene); exit(0)
            }
        } else if CommandLine.arguments.contains("--simulate") {  // for development: no camera needed
            model.setClaude(true); model.simulate()
        } else {
            model.restoreClaude()
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await model.finish(); s.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
