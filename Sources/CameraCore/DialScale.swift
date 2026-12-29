import Foundation

/// What is engraved on a dial, in order, and where the camera's present value sits on it.
public struct DialScale: Equatable {
    public let labels: [String]
    /// Nil when the camera gives a value that isn't on the dial, such as Auto or Bulb.
    public let index: Int?

    public init(_ prop: Prop, value: UInt32?, choices: [UInt32] = []) {
        switch prop {
        case .shutter:
            labels = Self.shutterLabels
            index = value.flatMap(Self.seconds).flatMap { s in
                Self.shutterSeconds.indices.min { abs(log(Self.shutterSeconds[$0] / s)) < abs(log(Self.shutterSeconds[$1] / s)) }
            }
        case .aperture:
            labels = Show.stops.map(Show.aperture)
            index = value.flatMap { v in
                let v = Int(v & 0xffff)
                guard v != 0, v != 0xffff else { return nil }
                return Show.stops.indices.min { abs(Int(Show.stops[$0]) - v) < abs(Int(Show.stops[$1]) - v) }
            }
        case .exposureBias:
            labels = (-9...9).map { Show.exposure(thirds: $0) }
            index = value.map { max(0, min(18, Show.exposureThirds($0) + 9)) }
        default:
            labels = choices.map { Show.value(prop, $0) }
            index = value.flatMap(choices.firstIndex)
        }
    }

    /// In aperture priority the camera picks the shutter speed, and so on. It accepts a step then, but nothing moves.
    public static func isSetByCamera(_ p: Prop, mode: UInt32?) -> Bool {
        switch (p, mode) {
        case (.shutter, 3), (.shutter, 6), (.aperture, 4), (.aperture, 6): return true
        default: return false
        }
    }

    // Slow to fast, in thirds of a stop.
    private static let long: [Double] = [30, 25, 20, 15, 13, 10, 8, 6.5, 5, 4, 3, 2.5, 2, 1.6, 1.3, 1]
    private static let parts: [Double] = [1.3, 1.6] + Show.nominal.reversed()
    private static let shutterSeconds = long + parts.map { 1 / $0 }
    private static let shutterLabels =
        long.map { Show.shutter(UInt32($0 * 1000)) }
        + parts.map { $0 == $0.rounded() ? "1/\(Int($0))" : "1/\($0)" }

    private static func seconds(_ raw: UInt32) -> Double? {
        guard raw != 0, raw != 0xffff_ffff else { return nil }
        let v = Double(raw & 0x0fff_ffff) / 1000
        guard v > 0 else { return nil }
        return raw & 0x8000_0000 != 0 ? 1 / v : v
    }
}
