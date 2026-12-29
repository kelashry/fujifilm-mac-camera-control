import Foundation

/// One file per launch in ~/Library/Logs/CameraControl. Never given the Wi-Fi name or password.
public final class Log {
    public static let shared = Log()
    public let url: URL
    private let queue = DispatchQueue(label: "log")
    private var handle: FileHandle?
    private let stamp: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"; return f
    }()

    private init() {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/CameraControl")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd-HH-mm-ss"
        url = dir.appendingPathComponent("session-\(f.string(from: Date())).log")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try? FileHandle(forWritingTo: url)
    }
    public func callAsFunction(_ text: String) {
        let now = Date()
        queue.async { [self] in handle?.write(Data("\(stamp.string(from: now))  \(text)\n".utf8)) }
    }
}
public let note = Log.shared
