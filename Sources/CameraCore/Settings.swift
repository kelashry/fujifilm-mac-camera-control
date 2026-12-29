import Foundation

/// What the camera says about one setting: its value and, if it can be changed, the choices.
public struct SettingInfo: Equatable {
    public var code: UInt16
    public var width: Int
    public var signed: Bool
    public var writable: Bool
    public var current: UInt32
    public var choices: [UInt32]
    public var maximum: UInt32?

    public static func parseList(_ data: Data) -> [SettingInfo] {
        var r = Reader(data)
        guard r.u32() != nil else { return [] }
        var out: [SettingInfo] = []
        while let length = r.u32(), length > 4, let chunk = r.take(Int(length) - 4) {
            if let s = SettingInfo(chunk) { out.append(s) }
        }
        return out
    }

    init?(_ chunk: Data) {
        var r = Reader(chunk)
        guard let code = r.u16(), let type = r.u16() else { return nil }
        let widths: [UInt16: Int] = [1: 1, 2: 1, 3: 2, 4: 2, 5: 4, 6: 4]
        guard let w = widths[type], let access = r.u8(), r.uint(w) != nil, let current = r.uint(w) else { return nil }
        self.code = code; width = w; signed = type % 2 == 1; writable = access == 1; self.current = current
        choices = []; maximum = nil
        switch r.u8() {
        case 1: _ = r.uint(w); maximum = r.uint(w)
        case 2:
            guard let n = r.u16() else { return }
            for _ in 0..<n { guard let v = r.uint(w) else { break }; choices.append(v) }
        default: break
        }
    }

    public func encode(_ value: UInt32) -> Data {
        Data((0..<width).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) })
    }
}

/// Turns the camera's raw numbers into what a photographer expects to read.
public enum Show {
    static let nominal: [Double] = [
        32000, 25600, 20000, 16000, 12800, 10000, 8000, 6400, 5000, 4000, 3200, 2500, 2000, 1600, 1250, 1000,
        800, 640, 500, 400, 320, 250, 200, 160, 125, 100, 80, 60, 50, 40, 30, 25, 20, 15, 13, 10, 8, 6, 5, 4, 3, 2.5, 2,
    ]

    public static func shutter(_ raw: UInt32) -> String {
        if raw == 0xffff_ffff || raw == 0 { return "Auto" }
        let v = Double(raw & 0x0fff_ffff) / 1000
        guard raw & 0x8000_0000 != 0 else { return v == v.rounded() ? "\(Int(v))″" : String(format: "%.1f″", v) }
        let near = nominal.min { abs(log($0 / v)) < abs(log($1 / v)) }!
        let n = abs(log(near / v)) < 0.09 ? near : v.rounded()
        return n == n.rounded() ? "1/\(Int(n))" : "1/\(n)"
    }

    public static func aperture(_ raw: UInt32) -> String {
        if raw == 0 || raw & 0xffff == 0xffff { return "Auto" }
        let f = Double(raw & 0xffff) / 100
        return f >= 10 ? "ƒ/\(Int(f.rounded()))" : String(format: "ƒ/%.1f", f).replacingOccurrences(of: ".0", with: "")
    }

    /// The values either side on the dial, for showing what the next step will be.
    public static func shutterNeighbours(_ raw: UInt32) -> (slower: String, faster: String) {
        guard raw & 0x8000_0000 != 0, raw != 0xffff_ffff else { return ("", "") }
        let v = Double(raw & 0x0fff_ffff) / 1000
        let i = nominal.indices.min { abs(log(nominal[$0] / v)) < abs(log(nominal[$1] / v)) }!
        func name(_ j: Int) -> String { nominal.indices.contains(j) ? shutter(0x8000_0000 | UInt32(nominal[j] * 1000)) : "" }
        return (name(i + 1), name(i - 1))
    }
    static let stops: [UInt32] = [
        200, 220, 250, 280, 320, 350, 400, 450, 500, 560, 640, 710, 800, 900, 1000, 1100, 1300, 1400, 1600,
    ]
    public static func apertureNeighbours(_ raw: UInt32) -> (wider: String, narrower: String) {
        guard raw != 0, raw & 0xffff != 0xffff else { return ("", "") }
        let i = stops.indices.min { abs(Int(stops[$0]) - Int(raw & 0xffff)) < abs(Int(stops[$1]) - Int(raw & 0xffff)) }!
        func name(_ j: Int) -> String { stops.indices.contains(j) ? aperture(stops[j]) : "" }
        return (name(i - 1), name(i + 1))
    }
    public static func exposureThirds(_ raw: UInt32) -> Int { Int((Double(Int16(truncatingIfNeeded: raw)) / 1000 * 3).rounded()) }
    public static func exposure(thirds: Int) -> String {
        abs(thirds) > 9 ? "" : exposure(UInt32(UInt16(bitPattern: Int16((Double(thirds) * 1000 / 3).rounded()))))
    }

    public static func iso(_ raw: UInt32) -> String {
        if raw == 0xffff_ffff { return "Auto" }
        let v = raw & 0x00ff_ffff
        return raw & 0x8000_0000 != 0 ? "Auto ≤\(v)" : "\(v)"
    }

    public static func exposure(_ raw: UInt32) -> String {
        let thirds = (Double(Int16(truncatingIfNeeded: raw)) / 1000 * 3).rounded()
        if thirds == 0 { return "0" }
        let whole = Int(abs(thirds)) / 3, part = Int(abs(thirds)) % 3
        let sign = thirds < 0 ? "−" : "+"
        return sign + (whole > 0 || part == 0 ? "\(whole)" : "") + ["", "⅓", "⅔"][part]
    }

    static let names: [Prop: [UInt32: String]] = [
        .filmSimulation: [
            1: "Provia", 2: "Velvia", 3: "Astia", 4: "Pro Neg. Hi", 5: "Pro Neg. Std", 6: "Monochrome",
            7: "Monochrome + Ye", 8: "Monochrome + R", 9: "Monochrome + G", 10: "Sepia",
            11: "Classic Chrome", 12: "Acros", 13: "Acros + Ye", 14: "Acros + R", 15: "Acros + G",
            16: "Eterna", 17: "Classic Neg.", 18: "Bleach Bypass", 19: "Nostalgic Neg.", 20: "Reala Ace",
        ],
        .whiteBalance: [
            2: "Auto", 4: "Daylight", 6: "Incandescent", 0x8001: "Fluorescent 1", 0x8002: "Fluorescent 2",
            0x8003: "Fluorescent 3", 0x8006: "Shade", 0x800a: "Underwater", 0x800b: "Kelvin", 0x800c: "Custom 1",
            0x800d: "Custom 2", 0x800e: "Custom 3",
            0x8020: "Auto, white priority", 0x8021: "Auto, ambience",
        ],
        .flash: [
            1: "Auto", 2: "Off", 3: "Fill", 6: "External sync", 0x8001: "On", 0x8006: "Slow sync",
            0x8007: "Rear sync", 0x8008: "Commander", 0x8009: "Off", 0x800a: "On",
        ],
        .selfTimer: [0: "Off", 1: "1 s", 2: "2 s", 3: "5 s", 4: "10 s"],
        .mode: [1: "Manual", 2: "Program", 3: "Aperture priority", 4: "Shutter priority", 6: "Auto"],
        .focusMode: [1: "Manual focus", 0x8001: "Single AF", 0x8002: "Continuous AF"],
        .battery: [
            1: "Critical", 2: "Low", 3: "Half", 4: "Full", 6: "Critical", 7: "20%", 8: "40%", 9: "60%", 10: "80%", 11: "Full",
        ],
    ]

    public static func value(_ prop: Prop, _ raw: UInt32) -> String {
        switch prop {
        case .shutter: return shutter(raw)
        case .aperture: return aperture(raw)
        case .iso: return iso(raw)
        case .exposureBias: return exposure(raw)
        case .shotsLeft: return "\(raw)"
        default: return names[prop]?[raw] ?? String(format: "Code %X", raw)
        }
    }
}

/// The focus grid. The camera packs column, row and picture shape into one number.
public enum FocusGrid {
    public static func size(_ maximum: UInt32?) -> (columns: Int, rows: Int) {
        (Int(max(1, (maximum ?? 0x0707) >> 8 & 0xff)), Int(max(1, (maximum ?? 0x0707) & 0xff)))
    }
    /// The middle of the camera's focus square under this point, moved by whole squares if asked.
    public static func snapped(x: Double, y: Double, right: Int = 0, down: Int = 0, maximum: UInt32?) -> (x: Double, y: Double) {
        let n = size(maximum)
        func snap(_ v: Double, _ count: Int, _ by: Int) -> Double {
            let cell = min(count - 1, max(0, min(count - 1, Int(max(0, min(1, v)) * Double(count))) + by))
            return (Double(cell) + 0.5) / Double(count)
        }
        return (snap(x, n.columns, right), snap(y, n.rows, down))
    }

    public static func point(x: Double, y: Double, current: UInt32?, maximum: UInt32?) -> UInt32 {
        let columns = max(1, (maximum ?? 0x0707) >> 8 & 0xff), rows = max(1, (maximum ?? 0x0707) & 0xff)
        let shape = (current ?? 0) >> 16 == 0 ? 0x0302 : (current ?? 0) >> 16
        func cell(_ v: Double, _ n: UInt32) -> UInt32 { min(n, UInt32(max(0, min(1, v)) * Double(n)) + 1) }
        return shape << 16 | cell(x, columns) << 8 | cell(y, rows)
    }
}
