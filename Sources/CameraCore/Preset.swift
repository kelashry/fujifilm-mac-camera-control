import Foundation

/// A named set of camera settings. Kept by the app on this Mac, not by the camera.
public struct Preset: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    /// Raw camera values by setting.
    public let values: [UInt16: UInt32]

    /// What a preset holds, in the order it is applied.
    public static let settings: [Prop] = [
        .filmSimulation, .whiteBalance, .flash, .selfTimer, .iso, .shutter, .aperture, .exposureBias,
    ]

    /// Takes the camera's present settings, leaving out any the camera is choosing by itself.
    public init(id: UUID = UUID(), name: String, from now: [UInt16: UInt32]) {
        self.id = id; self.name = name
        let mode = now[Prop.mode.rawValue]
        values = Dictionary(
            uniqueKeysWithValues: Self.settings.compactMap { p in
                guard !DialScale.isSetByCamera(p, mode: mode), let v = now[p.rawValue] else { return nil }
                if Self.dials.contains(p), DialScale(p, value: v).index == nil { return nil }  // Auto or Bulb
                return (p.rawValue, v)
            })
    }

    static let dials: Set<Prop> = [.shutter, .aperture, .exposureBias]

    /// Whether the camera is already where this preset wants this setting. True for settings it doesn't hold.
    public func matches(_ p: Prop, _ now: [UInt16: UInt32]) -> Bool {
        guard let wanted = values[p.rawValue] else { return true }
        guard let v = now[p.rawValue] else { return false }
        // The camera may describe the same click of a dial with a slightly different number.
        return Self.dials.contains(p) ? DialScale(p, value: v).index == DialScale(p, value: wanted).index : v == wanted
    }

    public func matches(_ now: [UInt16: UInt32]) -> Bool {
        !values.isEmpty && Self.settings.allSatisfy { matches($0, now) }
    }

    /// For example "Classic Neg., Daylight, Flash On, ISO 800, 1/500, ƒ/8, +⅓".
    public var summary: String {
        Self.settings.compactMap { p in
            guard let v = values[p.rawValue] else { return nil }
            let text = Show.value(p, v)
            switch p {
            case .flash: return "Flash \(text)"
            case .selfTimer: return "Timer \(text)"
            case .iso: return "ISO \(text)"
            case .exposureBias: return "Exposure \(text)"
            case .whiteBalance: return "WB \(text)"
            default: return text
            }
        }.joined(separator: ", ")
    }
}
