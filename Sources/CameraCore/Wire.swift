import Foundation

// Fujifilm's Wi-Fi packets: PTP containers in little-endian, each starting with its total length.

public extension Data {
    mutating func u8(_ v: UInt8) { append(v) }
    mutating func u16(_ v: UInt16) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
    mutating func u32(_ v: UInt32) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
    var hex: String { map { String(format: "%02x", $0) }.joined(separator: " ") }
}

/// Reads forward through bytes and returns nil instead of running off the end.
public struct Reader {
    private let bytes: [UInt8]
    public private(set) var offset = 0
    public init(_ data: Data) { bytes = [UInt8](data) }
    public var remaining: Int { bytes.count - offset }

    public mutating func uint(_ width: Int) -> UInt32? {
        guard width <= 4, remaining >= width else { return nil }
        var v: UInt32 = 0
        for i in 0..<width { v |= UInt32(bytes[offset + i]) << (8 * i) }
        offset += width
        return v
    }
    public mutating func u8() -> UInt8? { uint(1).map(UInt8.init) }
    public mutating func u16() -> UInt16? { uint(2).map(UInt16.init) }
    public mutating func u32() -> UInt32? { uint(4) }
    public mutating func take(_ n: Int) -> Data? {
        guard n >= 0, remaining >= n else { return nil }
        defer { offset += n }
        return Data(bytes[offset..<offset + n])
    }
}

public struct Packet: Equatable {
    public enum Kind: UInt16 { case command = 1, data = 2, response = 3, event = 4 }
    public var kind: Kind
    public var code: UInt16
    public var transaction: UInt32
    public var body: Data

    public init(kind: Kind, code: UInt16, transaction: UInt32, body: Data = Data()) {
        self.kind = kind; self.code = code; self.transaction = transaction; self.body = body
    }

    public var encoded: Data {
        var d = Data()
        d.u32(UInt32(12 + body.count)); d.u16(kind.rawValue); d.u16(code); d.u32(transaction)
        d.append(body)
        return d
    }

    /// `rest` is everything after the four length bytes.
    public init?(afterLength rest: Data) {
        var r = Reader(rest)
        guard let k = r.u16(), let kind = Kind(rawValue: k), let code = r.u16(), let t = r.u32() else { return nil }
        self.init(kind: kind, code: code, transaction: t, body: r.take(r.remaining) ?? Data())
    }

    public var params: [UInt32] {
        var r = Reader(body); var out: [UInt32] = []
        while let v = r.u32() { out.append(v) }
        return out
    }
}

public enum Hello {
    /// The camera hears this over Bluetooth and again over Wi-Fi, and it must be the same both times.
    public static let clientName = "Camera Control"

    /// First packet on the control connection: who is calling.
    public static func request(name: String) -> Data {
        var d = Data()
        d.u32(82); d.u32(1); d.u32(0x8f53_e4f2)
        d.u32(0x5d48_a5ad); d.u32(0x0b7f_b287); d.u32(0xd0de_d5d3); d.u32(0)
        for unit in name.utf16.prefix(26) { d.u16(unit) }
        while d.count < 82 { d.u8(0) }
        return d
    }

    /// Camera name from the acknowledgement, or nil if the camera refused.
    public static func cameraName(afterLength rest: Data) -> String? {
        var r = Reader(rest)
        guard r.u32() == 2, r.take(20) != nil else { return nil }
        var units: [UInt16] = []
        while let u = r.u16(), u != 0 { units.append(u) }
        return String(decoding: units, as: UTF16.self)
    }

    public static let goodbye = Data([8, 0, 0, 0, 0xff, 0xff, 0xff, 0xff])
}
