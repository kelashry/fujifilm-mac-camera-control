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
    private var photos: Bool { model.phase == .photos }

    var body: some View {
        HStack(spacing: 14) {
            if live || photos || model.phase == .bluetooth {
                Text(model.isSimulated ? "Simulated camera" : model.cameraName).font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(model.isSimulated ? Color.warning : .white).fixedSize()
            }
            if live {
                HStack(spacing: 5) {
                    Image(systemName: battery); Text(model.text(.battery))
                }.accessibilityElement(children: .combine).accessibilityLabel("Battery \(model.text(.battery))").fixedSize()
                Text("\(model.text(.shotsLeft)) shots left").fixedSize()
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
            if live {
                HStack(spacing: 2) {
                    IconSwitch(icon: "grid", name: "Grid", key: "G", on: model.showGrid) { model.showGrid.toggle() }
                    IconSwitch(icon: "chart.bar.fill", name: "Histogram", key: "H", on: model.showHistogram) {
                        model.showHistogram.toggle()
                    }
                }
            }
            if photos {
                HeaderSwitch(title: "Live view", icon: "viewfinder", on: false, help: "Go to live view") { model.closePhotos() }
            }
            if live || photos || model.phase == .bluetooth {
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
