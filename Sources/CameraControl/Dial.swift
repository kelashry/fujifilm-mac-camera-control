import AppKit
import CameraCore
import SwiftUI

/// One setting: its value, and under it a metal dial that slides to change it.
struct Dial: View {
    @ObservedObject var model: Model
    let title: String, prop: Prop
    var body: some View {
        let automatic = model.isSetByCamera(prop)
        let scale = model.scale(prop)
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 13)).foregroundStyle(Color.quiet)
                if automatic {
                    Text("Auto").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.quiet)
                        .padding(.horizontal, 5).padding(.vertical, 1).background(Color.raised, in: Capsule())
                        .help("The camera is choosing this itself")
                }
                Spacer(minLength: 2)
                value(scale)
            }.lineLimit(1).frame(height: 22).padding(.horizontal, 4)
            DialWheel(
                name: title, labels: scale.labels, index: scale.index.map { $0 + (model.turning[prop] ?? 0) }, locked: automatic
            ) { model.turn(prop, by: $0) }
        }
        .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 9).frame(maxWidth: .infinity)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: 10))
    }

    /// Where the dial is heading, straight away, rather than waiting for the camera to catch up.
    private func heading(_ scale: DialScale) -> String {
        guard let turn = model.turning[prop], let i = scale.index, scale.labels.indices.contains(i + turn) else {
            return model.text(prop)
        }
        return scale.labels[i + turn]
    }

    @ViewBuilder private func value(_ scale: DialScale) -> some View {
        let text = Text(heading(scale)).font(.system(size: 18, weight: .semibold)).monospacedDigit().minimumScaleFactor(0.7)
        if prop == .iso, let choices = model.settings[prop.rawValue]?.choices, !choices.isEmpty {
            // A long list, so it can also be picked from directly.
            Menu {
                ForEach(choices, id: \.self) { v in Button(Show.value(prop, v)) { model.set(prop, v) } }
            } label: {
                HStack(spacing: 4) {
                    text; Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.quiet)
                }.contentShape(Rectangle())
            }.menuStyle(.button).buttonStyle(Pressable()).menuIndicator(.hidden).accessibilityLabel("\(title), \(heading(scale))")
        } else {
            text
        }
    }
}

/// A knurled metal dial seen from its edge. Drag it, slide two fingers over it, or click either side for one step.
struct DialWheel: View {
    let name: String, labels: [String], index: Int?, locked: Bool
    let onTurn: (Int) -> Void

    @State private var hand: Double?  // where the dial is while a hand is on it
    @State private var grabbed = 0.0
    @State private var detent = 0
    @State private var over = false
    @State private var wheelMonitor: Any?
    @State private var letGo: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var stillness

    private static let spacing = 52.0  // points between two values at the front of the dial
    private var usable: Bool { !locked && index != nil }

    var body: some View {
        GeometryReader { g in
            WheelFace(
                position: hand ?? Double(index ?? 0), labels: index == nil ? [] : labels, spacing: Self.spacing, dimmed: !usable
            )
            .animation(hand != nil || stillness ? nil : .spring(duration: 0.22, bounce: 0.12), value: index)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { d in
                        guard usable, abs(d.translation.width) > 3 || hand != nil else { return }
                        if hand == nil { grab() }
                        slide(to: grabbed - d.translation.width / Self.spacing)
                    }
                    .onEnded { d in
                        if hand != nil { return release() }
                        // A plain click: the side it lands on is the way it turns.
                        let from = d.location.x - g.size.width / 2
                        if usable, abs(from) > 14 {
                            step(max(1, Int((abs(from) / Self.spacing).rounded())) * (from > 0 ? 1 : -1))
                        }
                    })
        }
        .frame(height: 50)
        .onHover { inside in
            over = inside; inside ? listenToTrackpad() : stopListening()
        }
        .onDisappear { stopListening() }
        .help(locked ? "The camera is choosing this itself" : "Slide to change")
        .accessibilityElement().accessibilityLabel(name)
        .accessibilityValue(index.flatMap { labels.indices.contains($0) ? labels[$0] : nil } ?? "")
        .accessibilityAdjustableAction { if usable { step($0 == .increment ? 1 : -1) } }
    }

    private func grab() {
        letGo?.cancel()
        grabbed = Double(index ?? 0); detent = index ?? 0; hand = grabbed
    }

    private func slide(to wanted: Double) {
        let last = Double(labels.count - 1)
        // Past either end the dial gives a little, then no more.
        let stretched =
            wanted < 0 ? max(-0.35, wanted * 0.3) : wanted > last ? min(last + 0.35, last + (wanted - last) * 0.3) : wanted
        hand = stretched
        let now = max(0, min(labels.count - 1, Int(stretched.rounded())))
        guard now != detent else { return }
        onTurn(now - detent); detent = now
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    private func release() { withAnimation(stillness ? nil : .spring(duration: 0.22, bounce: 0.12)) { hand = nil } }

    private func step(_ n: Int) {
        guard let index else { return }
        let to = max(0, min(labels.count - 1, index + n))
        if to != index { onTurn(to - index) }
    }

    // MARK: Two fingers on a trackpad, or a mouse wheel

    private func listenToTrackpad() {
        guard wheelMonitor == nil else { return }
        wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard over, usable else { return event }
            guard event.hasPreciseScrollingDeltas else {
                let turn = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : -event.scrollingDeltaX
                if turn != 0 { step(turn > 0 ? 1 : -1) }
                return nil
            }
            guard event.momentumPhase.isEmpty else { return nil }  // stop when the fingers do
            if hand == nil { grab() }
            let moved = abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
            grabbed -= moved / Self.spacing
            slide(to: grabbed)
            letGo?.cancel()
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                release()
            } else {
                letGo = Task {
                    try? await Task.sleep(for: .milliseconds(350)); if !Task.isCancelled { release() }
                }
            }
            return nil
        }
    }

    private func stopListening() {
        if let wheelMonitor { NSEvent.removeMonitor(wheelMonitor) }
        wheelMonitor = nil
        if letGo != nil { letGo?.cancel(); letGo = nil; release() }
    }
}

/// Draws the dial as a cylinder: values engraved on a satin band, with a knurled grip below.
private struct WheelFace: View, Animatable {
    var position: Double
    let labels: [String], spacing: Double, dimmed: Bool
    var animatableData: Double {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        Canvas { c, size in
            let slot = CGRect(origin: .zero, size: size)
            // The opening in the camera body that the dial sits in
            c.fill(Path(roundedRect: slot, cornerRadius: 7), with: .color(Color(white: 0.03)))
            let metal = slot.insetBy(dx: 2, dy: 2.5)
            c.clip(to: Path(roundedRect: metal, cornerRadius: 5))

            let radius = metal.width / 2 * 1.03, middle = metal.midX, turn = spacing / radius
            let band = CGRect(x: metal.minX, y: metal.minY, width: metal.width, height: metal.height * 0.56)
            let grip = CGRect(x: metal.minX, y: band.maxY, width: metal.width, height: metal.maxY - band.maxY)
            func across(_ stops: [(Double, Double)]) -> GraphicsContext.Shading {
                .linearGradient(
                    Gradient(stops: stops.map { .init(color: Color(white: $0.1), location: $0.0) }),
                    startPoint: CGPoint(x: metal.minX, y: 0), endPoint: CGPoint(x: metal.maxX, y: 0))
            }
            c.fill(
                Path(band),
                with: across([(0, 0.16), (0.16, 0.48), (0.36, 0.80), (0.5, 0.90), (0.64, 0.78), (0.84, 0.44), (1, 0.14)]))
            c.fill(Path(grip), with: across([(0, 0.08), (0.2, 0.30), (0.5, 0.56), (0.8, 0.28), (1, 0.07)]))

            // Knurling: each ridge catches light on one side and drops into shadow on the other
            let perStep = 8.0, ridge = turn / perStep
            let phase = (position * perStep).truncatingRemainder(dividingBy: 1) * ridge
            for k in -80...80 {
                let a = Double(k) * ridge - phase
                guard abs(a) < 1.45 else { continue }
                let x = middle + radius * sin(a), wide = max(0.4, radius * ridge * cos(a))
                c.fill(
                    Path(CGRect(x: x, y: grip.minY + 1, width: wide * 0.42, height: grip.height - 1)),
                    with: .color(.white.opacity(0.34 * cos(a))))
                c.fill(
                    Path(CGRect(x: x + wide * 0.5, y: grip.minY + 1, width: wide * 0.42, height: grip.height - 1)),
                    with: .color(.black.opacity(0.55)))
            }
            c.fill(
                Path(CGRect(x: metal.minX, y: grip.minY - 0.5, width: metal.width, height: 1.5)),
                with: .color(.black.opacity(0.5)))
            c.fill(
                Path(CGRect(x: metal.minX, y: grip.minY - 1.5, width: metal.width, height: 1)), with: .color(.white.opacity(0.35))
            )

            // Engraved values: dark, with a thin light edge below, squeezed as they turn away
            for (i, label) in labels.enumerated() where !label.isEmpty {
                let a = (Double(i) - position) * turn
                guard abs(a) < 1.3 else { continue }
                var t = c
                t.translateBy(x: middle + radius * sin(a), y: band.midY + 1.5)
                t.scaleBy(x: cos(a), y: 1)
                let near = max(0, 1 - abs(Double(i) - position))
                let font = Font.system(size: 13, weight: near > 0.5 ? .bold : .semibold, design: .rounded).monospacedDigit()
                t.opacity = pow(cos(a), 1.3)
                t.draw(Text(label).font(font).foregroundStyle(Color.white.opacity(0.55)), at: CGPoint(x: 0, y: 1))
                t.draw(Text(label).font(font).foregroundStyle(Color(white: 0.09)), at: .zero)
            }

            // Shading of the slot's lip over the top edge, and the light along it
            c.fill(
                Path(CGRect(x: metal.minX, y: metal.minY, width: metal.width, height: 5)),
                with: .linearGradient(
                    Gradient(colors: [.black.opacity(0.45), .clear]), startPoint: CGPoint(x: 0, y: metal.minY),
                    endPoint: CGPoint(x: 0, y: metal.minY + 5)))
            c.fill(
                Path(CGRect(x: metal.minX, y: metal.maxY - 7, width: metal.width, height: 7)),
                with: .linearGradient(
                    Gradient(colors: [.clear, .black.opacity(0.5)]), startPoint: CGPoint(x: 0, y: metal.maxY - 7),
                    endPoint: CGPoint(x: 0, y: metal.maxY)))

            // The mark the value lines up with
            if !labels.isEmpty {
                var mark = Path()
                mark.move(to: CGPoint(x: middle - 4.5, y: metal.minY)); mark.addLine(to: CGPoint(x: middle + 4.5, y: metal.minY))
                mark.addLine(to: CGPoint(x: middle, y: metal.minY + 5.5)); mark.closeSubpath()
                c.fill(mark, with: .color(.shutterRed))
            }
            if dimmed { c.fill(Path(metal), with: .color(Color.panel.opacity(0.55))) }
        }
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.07), lineWidth: 1) }
        .shadow(color: .white.opacity(0.06), radius: 0, y: 1)
    }
}
