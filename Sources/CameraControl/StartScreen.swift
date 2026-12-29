import CameraCore
import SwiftUI

struct StartScreen: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            switch model.phase {
            case .searching: searching
            case .working(let what): working(what)
            case .joinByHand(let name): joinByHand(name)
            default: welcome
            }
            if let p = model.problem {
                Label(p, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 14)).foregroundStyle(Color.warning).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: model.phase == .start && model.remembered != nil ? 700 : 480, alignment: .leading).padding(40).padding(
            .bottom, 48)
    }

    private func title(_ t: String) -> some View {
        Text(t).font(.system(size: 32, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
    }
    private func text(_ t: String) -> some View {
        Text(t).font(.system(size: 14)).foregroundStyle(Color.quiet).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var welcome: some View {
        if let id = model.remembered {
            title("Connect to \(model.rememberedName)")
            text("Turn the camera on and leave it on the shooting screen.")
            HStack(spacing: 12) {
                Choice(
                    title: "Live view", icon: "viewfinder",
                    text: "See the picture, choose the focus and change settings. This Mac's internet pauses while you shoot.",
                    prominent: true
                ) {
                    model.connect(id, name: model.rememberedName, liveView: true)
                }
                Choice(
                    title: "Shutter only", icon: "button.programmable", text: "Take photos over Bluetooth. This Mac stays online."
                ) {
                    model.connect(id, name: model.rememberedName, liveView: false)
                }
                Choice(
                    title: "Photos", icon: "square.and.arrow.down",
                    text: "Copy photos from the camera to this Mac. The internet pauses here too."
                ) {
                    model.connect(id, name: model.rememberedName, liveView: true, photos: true)
                }
            }.fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 18) {
                TextLink("Pair a different camera") { model.search() }
                TextLink("Try the simulated camera") { model.simulate() }
            }
        } else {
            title("Pair your camera")
            text(
                "On the camera, open MENU, Network/USB setting, Bluetooth/smartphone setting, then Pairing registration. You only do this once."
            )
            BigButton("Find camera", prominent: true) { model.search() }
            TextLink("Try the simulated camera") { model.simulate() }
        }
    }

    @ViewBuilder private var searching: some View {
        title("Looking for your camera")
        text("Keep the pairing screen open on the camera.")
        if model.cameras.isEmpty { ProgressView().controlSize(.small) }
        ForEach(model.cameras) { c in
            BigButton("Pair with \(c.name)", prominent: true) { model.connect(c.id, name: c.name, liveView: false) }
        }
        TextLink("Cancel") { model.disconnect() }
    }

    @ViewBuilder private func working(_ what: String) -> some View {
        title(what)
        if model.wantsLiveView && !model.isSimulated {
            VStack(alignment: .leading, spacing: 12) {
                Stage(name: "Reach the camera over Bluetooth", number: 0, now: model.stage)
                Stage(name: "Join the camera's Wi-Fi", number: 1, now: model.stage)
                Stage(name: model.wantsPhotos ? "Open the photos" : "Open live view", number: 2, now: model.stage)
            }
            text("This usually takes under a minute. If the camera asks, press OK on it.")
        } else {
            ProgressView().controlSize(.small)
        }
        TextLink("Cancel") { model.disconnect() }
    }

    @ViewBuilder private func joinByHand(_ name: String) -> some View {
        title("Join the camera's Wi-Fi")
        text(
            "macOS didn't join it automatically. In the Wi-Fi menu choose Other Networks, then Other. Enter the name and password below with WPA2/WPA3 Personal security. This window continues by itself."
        )
        Text(name).font(.system(size: 17, weight: .medium)).textSelection(.enabled)
        HStack(spacing: 10) {
            BigButton("Copy name") { model.copy(password: false) }
            BigButton("Copy password") { model.copy(password: true) }
        }
        TextLink("Cancel") { model.disconnect() }
    }
}

private struct Choice: View {
    let title: String, icon: String, text: String
    var prominent = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon).font(.system(size: 22)).frame(height: 28)
                Text(title).font(.system(size: 17, weight: .semibold))
                Text(text).font(.system(size: 13)).lineSpacing(2).foregroundStyle(prominent ? Color.black.opacity(0.7) : .quiet)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(prominent ? Color.black : .white).multilineTextAlignment(.leading)
            .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(prominent ? Color.white : .panel, in: RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle())
        }.buttonStyle(Pressable())
    }
}

private struct Stage: View {
    let name: String, number: Int, now: Int
    var body: some View {
        HStack(spacing: 10) {
            Group {
                if number < now {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.sharp)
                } else if number == now {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "circle").foregroundStyle(Color.edge)
                }
            }.frame(width: 18, height: 18)
            Text(name).font(.system(size: 14, weight: number == now ? .medium : .regular)).foregroundStyle(
                number > now ? Color.quiet : .white)
        }.accessibilityElement(children: .combine)
    }
}

struct ShutterOnlyScreen: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(spacing: 26) {
            ShutterButton(busy: model.busy, size: 148) { model.shoot() }
            Text("Click, or press the space bar. This Mac stays online.").font(.system(size: 14)).foregroundStyle(Color.quiet)
            if let what = model.claudeTask { Text("Claude: \(what)").font(.system(size: 14, weight: .medium)) }
            if let p = model.problem { Text(p).font(.system(size: 14)).foregroundStyle(Color.warning) }
            VoiceProblem(voice: model.voice)
            if let id = model.remembered {
                BigButton("Open live view") { model.connect(id, name: model.cameraName, liveView: true) }
            }
        }.padding(40).padding(.bottom, 48)
    }
}

struct VoiceProblem: View {
    @ObservedObject var voice: Voice
    var body: some View {
        if case .failed(let why) = voice.state {
            HStack(spacing: 10) {
                Text(why).font(.system(size: 14)).foregroundStyle(Color.warning).fixedSize(horizontal: false, vertical: true)
                Button {
                    voice.stop()
                } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 24, height: 24).contentShape(
                        Rectangle())
                }
                .buttonStyle(Pressable()).accessibilityLabel("Dismiss")
            }.frame(maxWidth: 440)
        }
    }
}
