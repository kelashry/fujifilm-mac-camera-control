import Foundation

/// A photo or film on the camera's memory card.
public struct CardPhoto: Equatable, Identifiable {
    public let id: UInt32
    public let name: String
    /// The length of the file. Only known when the camera was asked for it.
    public let size: Int?
    public let width: Int, height: Int
    /// When it was taken, as the camera writes it: 20261229T121712.
    public let taken: String
    /// How the camera was held, in EXIF's numbers.
    public let orientation: Int

    /// The same photo has the same key each time, even if the camera has given it another number.
    public var key: String { "\(name)|\(taken)" }
    public var isJPEG: Bool { ["JPG", "JPEG"].contains((name as NSString).pathExtension.uppercased()) }

    /// Reads the camera's description of a file (PTP's ObjectInfo).
    public init?(id: UInt32, info: Data, sized: Bool) {
        let b = [UInt8](info)
        guard b.count > 52 else { return nil }
        func number(_ at: Int) -> Int { (0..<4).reduce(0) { $0 | Int(b[at + $1]) << (8 * $1) } }
        var r = Reader(Data(b[52...]))
        func text() -> String? {
            guard let n = r.u8() else { return nil }
            let units = (0..<Int(n)).compactMap { _ in r.u16() }
            return units.count == Int(n) ? String(decoding: units.filter { $0 != 0 }, as: UTF16.self) : nil
        }
        guard let given = text() else { return nil }
        self.id = id
        name = Self.safe(given) ?? "photo-\(id)"
        // Some models put 0 or 1 MiB here as a placeholder and the length five bytes later.
        let said = number(8)
        size = !sized ? nil : said == 0 || (said == 1 << 20 && b[12] == 0) ? number(13) : said
        width = number(26); height = number(30)
        taken = text() ?? ""
        _ = text()  // when it was last changed: left empty
        let words = text() ?? ""
        let held = words.hasPrefix("Orientation:") ? Int(words.dropFirst(12)) : nil
        orientation = held.flatMap { (1...8).contains($0) ? $0 : nil } ?? 1
    }

    /// Only a plain file name is used, so that nothing the camera says can lead to another folder.
    static func safe(_ s: String) -> String? {
        let plain = s.unicodeScalars.allSatisfy {
            $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "_-.".unicodeScalars.contains($0))
        }
        return plain && !s.isEmpty && !s.hasPrefix(".") && s.count <= 64 ? s : nil
    }

    /// A PTP list: how many, then each one.
    static func list(_ data: Data) -> [UInt32]? {
        var r = Reader(data)
        guard let n = r.u32(), r.remaining >= Int(n) * 4 else { return nil }
        return (0..<n).compactMap { _ in r.u32() }
    }
}

/// The folder photos are copied to. Never replaces a file, and recognises photos it already has, even renamed ones.
public final class PhotoFolder: @unchecked Sendable {
    public let url: URL
    private static let mark = "local.cameracontrol.photo"
    private var known: [String: URL] = [:]
    private let lock = NSLock()  // the window asks while a copy is being saved

    public init(_ url: URL) {
        self.url = url
        for file in (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [] {
            var bytes = [UInt8](repeating: 0, count: 256)
            let n = getxattr(file.path, Self.mark, &bytes, bytes.count, 0, 0)
            if n > 0 { known[String(decoding: bytes[..<n], as: UTF8.self)] = file }
        }
    }

    public func has(_ photo: CardPhoto) -> URL? {
        lock.lock(); defer { lock.unlock() }
        return known[photo.key].flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    /// `fill` writes the photo. It gets its name only once it is complete.
    public func save(_ photo: CardPhoto, fill: ((Data) throws -> Void) throws -> Void) throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: url, withIntermediateDirectories: true)
        let unfinished = url.appendingPathComponent(".\(photo.name)-\(UUID().uuidString.prefix(8)).partial")
        guard files.createFile(atPath: unfinished.path, contents: nil) else { throw CameraError.cannotSave }
        defer { try? files.removeItem(at: unfinished) }
        let out = try FileHandle(forWritingTo: unfinished)
        var start = Data(), length = 0
        do {
            defer { try? out.close() }
            try fill { piece in
                if start.count < 3 { start.append(piece.prefix(3)) }
                length += piece.count
                try out.write(contentsOf: piece)
            }
            try out.synchronize()
        }
        guard length == photo.size, !photo.isJPEG || start.prefix(3) == Data([0xff, 0xd8, 0xff]) else {
            throw CameraError.badPhoto
        }
        let key = Array(photo.key.utf8)
        setxattr(unfinished.path, Self.mark, key, key.count, 0, 0)
        let base = (photo.name as NSString).deletingPathExtension, ending = (photo.name as NSString).pathExtension
        for n in 1...999 {
            let final = url.appendingPathComponent(n == 1 ? photo.name : "\(base) \(n).\(ending)")
            // A move that refuses to replace: safe even if a file with that name appears at this moment.
            if renamex_np(unfinished.path, final.path, UInt32(RENAME_EXCL)) == 0 {
                lock.lock(); known[photo.key] = final; lock.unlock()
                return final
            }
            guard errno == EEXIST else { throw CameraError.cannotSave }
        }
        throw CameraError.cannotSave
    }
}
