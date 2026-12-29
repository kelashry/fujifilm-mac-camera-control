import CameraCore
import SwiftUI

struct RootView: View {
    @ObservedObject var model: Model
    private var enlarged: Bool { model.phase == .live && model.enlarged }
    var body: some View {
        VStack(spacing: 0) {
            if !enlarged { Header(model: model, voice: model.voice) }
            Group {
                switch model.phase {
                case .live: if enlarged { EnlargedScreen(model: model) } else { LiveScreen(model: model) }
                case .photos: PhotosScreen(model: model, album: model.album)
                case .bluetooth: ShutterOnlyScreen(model: model)
                default: StartScreen(model: model)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.room).foregroundStyle(.white)
        .background { if model.phase == .live { Shortcuts(model: model) } }
        .ignoresSafeArea(edges: .top)
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: $model.showClaudeSetup) { ClaudeSheet(model: model) }
    }
}

struct Header: View {
    @ObservedObject var model: Model
    @ObservedObject var voice: Voice
    private var live: Bool { model.phase == .live }

    var body: some View {
        HStack(spacing: 14) {
            if model.isConnected {
                ModeSwitch(model: model, album: model.album)
                ViewThatFits(in: .horizontal) {
                    status(shots: true); status(shots: false); batteryLevel; Color.clear.frame(width: 0, height: 0)
                }
            }
            Spacer(minLength: 4)
            if live || model.phase == .bluetooth || voice.isOn {
                HeaderSwitch(
                    title: voice.isOn ? "Voice on" : "Voice off", icon: voice.isOn ? "mic.fill" : "mic.slash", on: voice.isOn,
                    help: "When on, say “take picture”. When off, the microphone is closed. (V)"
                ) { voice.toggle() }
            }
            HeaderSwitch(
                title: model.claudeOn ? "Claude on" : "Claude off", icon: "sparkle", on: model.claudeOn,
                help: "Let Claude use the camera"
            ) { model.showClaudeSetup = true }
            if model.isConnected {
                Button {
                    model.disconnect()
                } label: {
                    Text("Disconnect").font(.system(size: 13, weight: .medium)).fixedSize().padding(.horizontal, 10).frame(
                        height: 28
                    )
                    .background(Color.panel, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
                }.buttonStyle(Pressable())
            }
        }
        .font(.system(size: 13)).foregroundStyle(Color.quiet, Color.quiet)
        .padding(.leading, 84).padding(.trailing, 14).frame(height: 48)  // room for the window's own buttons
    }

    private func status(shots: Bool) -> some View {
        HStack(spacing: 14) {
            Text(model.isSimulated ? "Simulated camera" : model.cameraName).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(model.isSimulated ? Color.warning : .white).fixedSize()
            if live {
                batteryLevel
                if shots { Text("\(model.text(.shotsLeft)) shots left").fixedSize() }
            }
        }
    }

    private var batteryLevel: some View {
        HStack(spacing: 5) {
            if live { Image(systemName: battery); Text(model.text(.battery)) }
        }.accessibilityElement(children: .combine).accessibilityLabel("Battery \(model.text(.battery))").fixedSize()
    }

    private var battery: String {
        switch model.values[Prop.battery.rawValue] {
        case 4, 11: return "battery.100percent"
        case 9, 10: return "battery.75percent"
        case 3, 8: return "battery.50percent"
        case 2, 7: return "battery.25percent"
        default: return "battery.0percent"
        }
    }
}

extension Model.Mode {
    var title: String { [.live: "Live view", .shutter: "Shutter only", .photos: "Photos"][self]! }
    var icon: String { [.live: "viewfinder", .shutter: "button.programmable", .photos: "square.and.arrow.down"][self]! }
}

/// The three ways to use the camera, always in reach once connected.
private struct ModeSwitch: View {
    @ObservedObject var model: Model
    @ObservedObject var album: Album
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(Model.Mode.allCases.enumerated()), id: \.element) { i, mode in
                let on = model.mode == mode
                Button {
                    model.change(to: mode)
                } label: {
                    Label(mode.title, systemImage: mode.icon).font(.system(size: 13, weight: .semibold)).fixedSize()
                        .foregroundStyle(on ? Color.black : .white).padding(.horizontal, 10).frame(height: 26)
                        .background(on ? Color.white : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
                }
                .buttonStyle(Pressable()).keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                .disabled(!on && (!model.canChangeMode || mode == .shutter && model.isSimulated))
                .help(
                    mode == .shutter && model.isSimulated
                        ? "Needs a real camera, over Bluetooth" : "\(mode.title) (⌘\(i + 1)). Changing takes about half a minute."
                )
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }.padding(2).background(Color.panel, in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Keys that work anywhere in the live view.
struct Shortcuts: View {
    @ObservedObject var model: Model
    var body: some View {
        ZStack {
            key("1") { model.focusWay = .auto }; key("2") { model.focusWay = .spot }; key("3") { model.focusWay = .face }
            key("g") { model.showGrid.toggle() }; key("h") { model.showHistogram.toggle() }; key("v") { model.voice.toggle() }
            key(.leftArrow) { arrow(-1, 0) }; key(.rightArrow) { arrow(1, 0) }; key(.upArrow) { arrow(0, -1) };
            key(.downArrow) { arrow(0, 1) }
            key("f") { model.enlarged.toggle() }
            key(.escape) { if model.reviewing != nil { model.reviewing = nil } else { model.enlarged = false } }
        }.opacity(0).accessibilityHidden(true)
    }
    private func key(_ k: KeyEquivalent, _ action: @escaping () -> Void) -> some View {
        Button("", action: action).keyboardShortcut(k, modifiers: [])
    }
    private func arrow(_ x: Int, _ y: Int) {
        if let i = model.reviewing {
            if x != 0, model.photos.indices.contains(i + x) { model.reviewing = i + x }
        } else {
            model.moveSpot(right: x, down: y)
        }
    }
}
