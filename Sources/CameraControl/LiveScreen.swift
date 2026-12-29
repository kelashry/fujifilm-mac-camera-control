import CameraCore
import SwiftUI

struct LiveScreen: View {
    @ObservedObject var model: Model
    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 12) {
                Viewfinder(model: model).frame(maxWidth: .infinity, maxHeight: .infinity)
                FocusBar(model: model)
                HStack(spacing: 8) {
                    Dial(model: model, title: "Shutter", prop: .shutter)
                    Dial(model: model, title: "Aperture", prop: .aperture)
                    Dial(model: model, title: "Exposure", prop: .exposureBias)
                    Picked(model: model, title: "ISO", prop: .iso, large: true)
                }
            }.padding(.horizontal, 14).padding(.bottom, 14)
            side
        }
    }

    private var side: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picked(model: model, title: "Film simulation", prop: .filmSimulation)
            Picked(model: model, title: "White balance", prop: .whiteBalance)
            HStack(spacing: 8) {
                Picked(model: model, title: "Flash", prop: .flash)
                Picked(model: model, title: "Self-timer", prop: .selfTimer)
            }
            Spacer(minLength: 0)
            if let last = model.photos.last {
                Button {
                    model.reviewing = model.reviewing == nil ? model.photos.count - 1 : nil
                } label: {
                    Image(nsImage: last).resizable().aspectRatio(contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }.buttonStyle(Pressable()).help("See your photos larger").accessibilityLabel("Last photo. Open to see it larger.")
            }
            ShutterButton(busy: model.busy, size: 88) { model.shoot() }.frame(maxWidth: .infinity).help("Take photo (space bar)")
        }
        .padding(.trailing, 14).padding(.bottom, 14).frame(width: 214)
    }
}

// MARK: The picture

struct Viewfinder: View {
    @ObservedObject var model: Model
    var body: some View {
        if let i = model.reviewing, model.photos.indices.contains(i) {
            Review(model: model, photo: model.photos[i], index: i)
        } else if let frame = model.frame {
            Image(nsImage: frame).resizable().aspectRatio(contentMode: .fit)
                .overlay { if model.showGrid { Thirds().stroke(.white.opacity(0.4), lineWidth: 1) } }
                .overlay { marks }
                .overlay(alignment: .bottomLeading) {
                    if model.showHistogram, !model.histogram.isEmpty { HistogramView(bars: model.histogram).padding(12) }
                }
                .overlay(alignment: .bottom) { Message(model: model, voice: model.voice).padding(12) }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .accessibilityLabel("Live view. Click to choose where to focus.")
        } else {
            VStack(spacing: 12) {
                ProgressView()
                Text("Waiting for the first picture").font(.system(size: 14)).foregroundStyle(Color.quiet)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var marks: some View {
        GeometryReader { g in
            Color.clear.contentShape(Rectangle()).onTapGesture { p in
                model.clickPicture(x: p.x / g.size.width, y: p.y / g.size.height)
            }
            Group {
                ForEach(Array(model.otherFaces.enumerated()), id: \.offset) { _, f in
                    box(f, in: g.size).stroke(.white.opacity(0.55), lineWidth: 1.5)
                }
                if let f = model.face { box(f, in: g.size).stroke(focusColor, style: StrokeStyle(lineWidth: 3, lineCap: .round)) }
                if let s = model.spot {
                    let size = model.squareSize
                    box(
                        CGRect(x: s.x - size.width / 2, y: s.y - size.height / 2, width: size.width, height: size.height),
                        in: g.size
                    )
                    .stroke(focusColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                }
            }.shadow(color: .black.opacity(0.6), radius: 1.5).allowsHitTesting(false)
        }
    }
    private func box(_ r: CGRect, in s: CGSize) -> Path {
        Corners().path(
            in: CGRect(x: r.minX * s.width, y: r.minY * s.height, width: r.width * s.width, height: r.height * s.height))
    }
    private var focusColor: Color { model.focusState == 1 ? .sharp : model.focusState > 1 ? .shutterRed : .white }
}

private struct Corners: Shape {
    func path(in r: CGRect) -> Path {
        let n = min(r.width, r.height) * 0.28
        return Path { p in
            for (x, y, dx, dy) in [
                (r.minX, r.minY, n, n), (r.maxX, r.minY, -n, n), (r.maxX, r.maxY, -n, -n), (r.minX, r.maxY, n, -n),
            ] {
                p.move(to: .init(x: x + dx, y: y)); p.addLine(to: .init(x: x, y: y)); p.addLine(to: .init(x: x, y: y + dy))
            }
        }
    }
}

private struct Thirds: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            for f in [1.0 / 3, 2.0 / 3] {
                p.move(to: .init(x: r.width * f, y: 0)); p.addLine(to: .init(x: r.width * f, y: r.height))
                p.move(to: .init(x: 0, y: r.height * f)); p.addLine(to: .init(x: r.width, y: r.height * f))
            }
        }
    }
}

private struct HistogramView: View {
    let bars: [Double]
    var body: some View {
        Canvas { c, size in
            let w = size.width / Double(bars.count)
            for (i, b) in bars.enumerated() {
                c.fill(
                    Path(CGRect(x: Double(i) * w, y: size.height * (1 - b), width: w + 0.5, height: size.height * b)),
                    with: .color(.white.opacity(0.85)))
            }
        }
        .frame(width: 128, height: 48).padding(8).background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
        .accessibilityLabel("Histogram")
    }
}

/// One line over the picture: what is happening, or what went wrong.
private struct Message: View {
    @ObservedObject var model: Model
    @ObservedObject var voice: Voice
    var body: some View {
        if let (text, icon, color) = content {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(color)
                Text(text).fixedSize(horizontal: false, vertical: true)
                if case .failed = voice.state, model.problem == nil, !model.busy {
                    Button {
                        voice.stop()
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(Pressable()).accessibilityLabel("Dismiss")
                }
            }
            .font(.system(size: 14, weight: .medium)).padding(.horizontal, 14).padding(.vertical, 9)
            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 8)).frame(maxWidth: 440)
        }
    }
    private var content: (String, String, Color)? {
        if let p = model.problem { return (p, "exclamationmark.triangle.fill", .warning) }
        if model.busy {
            if model.focusWay != .auto, model.focusState != 1 { return ("Focusing", "viewfinder", .white) }
            return ("Taking the photo", "camera.fill", .white)
        }
        if let task = model.claudeTask { return ("Claude: \(task)", "sparkle", .white) }
        if case .failed(let why) = voice.state { return (why, "mic.slash", .warning) }
        if model.focusState > 1, model.spot != nil { return ("Couldn't focus there", "exclamationmark.triangle.fill", .warning) }
        return nil
    }
}

private struct Review: View {
    @ObservedObject var model: Model
    let photo: NSImage, index: Int  // given the photo, since the list empties on disconnect
    var body: some View {
        Image(nsImage: photo).resizable().aspectRatio(contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(alignment: .bottom) {
                HStack(spacing: 10) {
                    arrow("chevron.left", "Previous photo", index - 1)
                    Text("Photo \(index + 1) of \(model.photos.count)").font(.system(size: 14, weight: .medium)).monospacedDigit()
                        .padding(.horizontal, 12).frame(height: 38).background(
                            .black.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
                    arrow("chevron.right", "Next photo", index + 1)
                    BigButton("Back to live view", prominent: true) { model.reviewing = nil }
                }.padding(12)
            }
    }
    private func arrow(_ icon: String, _ name: String, _ to: Int) -> some View {
        Button {
            model.reviewing = to
        } label: {
            Image(systemName: icon).font(.system(size: 13, weight: .bold)).frame(width: 38, height: 38).background(
                Color.raised, in: RoundedRectangle(cornerRadius: 8)
            ).contentShape(Rectangle())
        }.buttonStyle(Pressable()).disabled(!model.photos.indices.contains(to)).accessibilityLabel(name)
    }
}

// MARK: Focus

struct FocusBar: View {
    @ObservedObject var model: Model
    private let names: [Model.FocusWay: (String, String)] = [
        .auto: ("Auto", "camera.metering.center.weighted"), .spot: ("Spot", "viewfinder"), .face: ("Face", "face.smiling"),
    ]
    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 2) {
                ForEach(Array(Model.FocusWay.allCases.enumerated()), id: \.element) { i, way in
                    let on = model.focusWay == way
                    Button {
                        model.focusWay = way
                    } label: {
                        Label(names[way]!.0, systemImage: names[way]!.1).font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(on ? Color.black : .white).frame(width: 78, height: 30)
                            .background(on ? Color.white : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(
                                Rectangle())
                    }.buttonStyle(Pressable()).help("\(names[way]!.0) focus (\(i + 1))").accessibilityAddTraits(
                        on ? .isSelected : []
                    ).disabled(model.busy)
                }
            }.padding(3).background(Color.panel, in: RoundedRectangle(cornerRadius: 8))
            Text(hint).font(.system(size: 13)).foregroundStyle(Color.quiet).lineLimit(2).fixedSize(
                horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if model.focusWay == .auto, model.spot != nil {
                Button {
                    model.releaseFocus()
                } label: {
                    Text("Release focus").font(.system(size: 13, weight: .medium)).fixedSize().padding(.horizontal, 12).frame(
                        height: 30
                    )
                    .background(Color.raised, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
                }.buttonStyle(Pressable())
            }
        }.frame(height: 36)
    }
    private var hint: String {
        switch model.focusWay {
        case .auto: return "The camera decides. Click the picture to focus on something yourself."
        case .spot: return "Click to place the square. A photo is taken only once the square is in focus."
        case .face:
            if model.face == nil { return "Looking for a face. No photo is taken until there is one to focus on." }
            return model.otherFaces.isEmpty
                ? "Following this face. A photo is taken only once it's in focus."
                : "Following the bold face. Click another one to follow it instead."
        }
    }
}

// MARK: Settings

struct ShutterButton: View {
    let busy: Bool, size: CGFloat, action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(.white, lineWidth: size * 0.045)
                Circle().fill(busy ? Color.edge : Color.shutterRed).padding(size * 0.085)
                if busy { ProgressView().controlSize(.small) }
            }.frame(width: size, height: size).contentShape(Circle())
        }
        .buttonStyle(Pressable()).disabled(busy).keyboardShortcut(.space, modifiers: []).accessibilityLabel("Take photo")
    }
}

/// Shows the value with its neighbours, like the mark on a camera dial. Click a neighbour to move to it.
struct Dial: View {
    @ObservedObject var model: Model
    let title: String, prop: Prop
    var body: some View {
        let raw = model.values[prop.rawValue]
        let (before, after) = raw.map(neighbours) ?? ("", "")
        VStack(spacing: 3) {
            Text(title).font(.system(size: 13)).foregroundStyle(Color.quiet)
            HStack(spacing: 0) {
                side(before, "chevron.left", up: false)
                Text(model.text(prop)).font(.system(size: 21, weight: .semibold)).monospacedDigit().lineLimit(1)
                    .minimumScaleFactor(0.6).frame(maxWidth: .infinity)
                    .contentTransition(.numericText())
                side(after, "chevron.right", up: true)
            }.frame(height: 30)
        }
        .padding(.vertical, 8).padding(.horizontal, 4).frame(maxWidth: .infinity).background(
            Color.panel, in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay(alignment: .bottom) {
            if prop == .exposureBias, let raw { ExposureScale(thirds: Show.exposureThirds(raw)).padding(.horizontal, 14) }
        }
    }
    private func neighbours(_ raw: UInt32) -> (String, String) {
        switch prop {
        case .shutter: let n = Show.shutterNeighbours(raw); return (n.slower, n.faster)
        case .aperture: let n = Show.apertureNeighbours(raw); return (n.wider, n.narrower)
        default: let t = Show.exposureThirds(raw); return (Show.exposure(thirds: t - 1), Show.exposure(thirds: t + 1))
        }
    }
    private func side(_ text: String, _ icon: String, up: Bool) -> some View {
        Button {
            model.step(prop, up: up)
        } label: {
            Group {
                if text.isEmpty {
                    Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                } else {
                    Text(text).font(.system(size: 13)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .foregroundStyle(Color.quiet).frame(width: 46, height: 30).contentShape(Rectangle())
        }.buttonStyle(Pressable()).accessibilityLabel("\(title), \(up ? "next" : "previous") value \(text)")
    }
}

private struct ExposureScale: View {
    let thirds: Int
    var body: some View {
        Canvas { c, size in
            for t in -9...9 {
                let x = size.width * (Double(t) + 9) / 18, whole = t % 3 == 0
                c.fill(
                    Path(CGRect(x: x - 0.5, y: size.height - (whole ? 5 : 3), width: 1, height: whole ? 5 : 3)),
                    with: .color(.edge))
            }
            let x = size.width * (Double(max(-9, min(9, thirds))) + 9) / 18
            c.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height)), with: .color(.white))
        }.frame(height: 7).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// A menu of exactly the choices the camera reported for this setting.
struct Picked: View {
    @ObservedObject var model: Model
    let title: String, prop: Prop
    var large = false
    var body: some View {
        let info = model.settings[prop.rawValue]
        let usable = info?.writable == true && info?.choices.isEmpty == false
        VStack(alignment: large ? .center : .leading, spacing: large ? 3 : 5) {
            Text(title).font(.system(size: 13)).foregroundStyle(Color.quiet)
            Menu {
                ForEach(info?.choices ?? [], id: \.self) { v in
                    Button {
                        model.set(prop, v)
                    } label: {
                        if model.values[prop.rawValue] == v {
                            Label(Show.value(prop, v), systemImage: "checkmark")
                        } else {
                            Text(Show.value(prop, v))
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(model.text(prop)).font(.system(size: large ? 21 : 14, weight: large ? .semibold : .medium))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    if !large { Spacer(minLength: 0) }
                    if usable {
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.quiet)
                    }
                }
                .padding(.horizontal, large ? 0 : 10).frame(maxWidth: .infinity).frame(height: large ? 30 : 34)
                .background(large ? Color.clear : .raised, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(Pressable()).menuIndicator(.hidden).disabled(!usable)
            .accessibilityLabel("\(title), \(model.text(prop))")
        }
        .padding(.vertical, large ? 8 : 0).frame(maxWidth: .infinity)
        .background(large ? Color.panel : .clear, in: RoundedRectangle(cornerRadius: 8))
    }
}
