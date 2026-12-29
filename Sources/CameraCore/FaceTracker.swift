import CoreGraphics
import Foundation

/// Keeps hold of one face from picture to picture. Rectangles run 0 to 1 from the top left.
public struct FaceTracker {
    public private(set) var face: CGRect?
    public private(set) var others: [CGRect] = []
    private var lastSeen = Date.distantPast
    static let memory: TimeInterval = 0.7

    public init() {}

    public mutating func update(_ found: [CGRect], at now: Date = Date()) {
        if let old = face {
            let near = found.min { Self.distance($0, old) < Self.distance($1, old) }
            if let near, Self.distance(near, old) < max(0.12, old.width * 1.2) {
                face = Self.blend(old, near); lastSeen = now
                others = found.filter { $0 != near }
                return
            }
            // Blinks and turned heads drop out for a moment, so hold on briefly before moving to someone else.
            if now.timeIntervalSince(lastSeen) < Self.memory { others = found; return }
        }
        face = found.max { $0.width * $0.height < $1.width * $1.height }
        others = found.filter { $0 != face }
        if face != nil { lastSeen = now }
    }

    /// Follow the face under this point. False if there is none there.
    public mutating func choose(at p: CGPoint) -> Bool {
        let all = ([face].compactMap { $0 } + others)
        guard let hit = all.first(where: { $0.insetBy(dx: -0.02, dy: -0.02).contains(p) }) else { return false }
        others = all.filter { $0 != hit }; face = hit
        return true
    }

    public mutating func forget() { self = FaceTracker() }

    /// Where to focus: level with the eyes, a little above the middle.
    public static func aim(_ f: CGRect) -> CGPoint { CGPoint(x: f.midX, y: f.minY + f.height * 0.42) }

    private static func distance(_ a: CGRect, _ b: CGRect) -> CGFloat { hypot(a.midX - b.midX, a.midY - b.midY) }
    private static func blend(_ a: CGRect, _ b: CGRect) -> CGRect {
        func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * 0.6 }
        return CGRect(
            x: mix(a.minX, b.minX), y: mix(a.minY, b.minY), width: mix(a.width, b.width), height: mix(a.height, b.height))
    }
}

/// Brightness of a picture in 64 steps, tallest bar at 1.
public enum Histogram {
    public static func of(_ image: CGImage) -> [Double] {
        let w = 160, h = 107
        guard
            let g = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return [] }
        g.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = g.data else { return [] }
        let px = data.bindMemory(to: UInt8.self, capacity: w * h)
        var bins = [Double](repeating: 0, count: 64)
        for i in 0..<w * h { bins[Int(px[i]) / 4] += 1 }
        let top = bins.max() ?? 1
        return bins.map { sqrt($0 / max(top, 1)) }
    }
}
