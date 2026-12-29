import AppKit
import CameraCore
import ImageIO

/// The photos on the camera's card: looking through them and copying them to this Mac.
@MainActor
final class Album: ObservableObject {
    struct Copying: Equatable { var number: Int, count: Int, fraction: Double }
    struct Small { let image: CGImage, orientation: Int }

    @Published private(set) var ids: [UInt32] = []
    @Published private(set) var small: [UInt32: Small] = [:]
    @Published private(set) var names: [UInt32: String] = [:]
    @Published private(set) var saved: [UInt32: URL] = [:]
    @Published var chosen: Set<UInt32> = []
    @Published private(set) var copying: Copying?
    @Published private(set) var result: String?
    @Published private(set) var problem: String?
    @Published private(set) var folder: URL
    @Published private(set) var looking = false

    private var session: RemoteSession?
    private var details: [UInt32: CardPhoto] = [:]
    private var inView: [UInt32] = [], failed: Set<UInt32> = []
    private var known: PhotoFolder

    static let usualFolder = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Camera Control", isDirectory: true)

    init() {
        let folder = UserDefaults.standard.string(forKey: "downloadFolder").map { URL(fileURLWithPath: $0, isDirectory: true) }
        self.folder = folder ?? Self.usualFolder
        known = PhotoFolder(folder ?? Self.usualFolder)
    }

    // MARK: The folder

    var folderName: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return folder.path.hasPrefix(home + "/") ? String(folder.path.dropFirst(home.count + 1)) : folder.path
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
        panel.message = "Choose where photos from the camera are saved"; panel.prompt = "Choose"
        panel.directoryURL = FileManager.default.fileExists(atPath: folder.path) ? folder : folder.deletingLastPathComponent()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        UserDefaults.standard.set(url.path, forKey: "downloadFolder")
        use(folder: url)
    }

    func use(folder url: URL) {
        folder = url; result = nil; problem = nil
        refresh()
    }

    func openFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    private func refresh() {
        known = PhotoFolder(folder)
        saved = details.compactMapValues { known.has($0) }
    }

    // MARK: Looking

    /// `justTaken` photos are the newest on the card, and are chosen ready to copy.
    func open(_ s: RemoteSession, justTaken: Int) {
        close(); session = s
        ids = s.photoIDs; chosen = Set(ids.prefix(justTaken))
        refresh()
    }

    func close() {
        session?.stopCopying(); session = nil
        ids = []; small = [:]; names = [:]; saved = [:]; details = [:]; chosen = []; inView = []; failed = []
        copying = nil; result = nil; problem = nil
    }

    func appeared(_ id: UInt32) { inView.append(id); look() }
    func disappeared(_ id: UInt32) { inView.removeAll { $0 == id } }

    /// Fetches the pictures that are on screen, one at a time, top to bottom.
    private func look() {
        guard !looking, copying == nil, let s = session else { return }
        guard let id = inView.first(where: { small[$0] == nil && !failed.contains($0) }) else { return }
        looking = true
        s.queue.async {
            let seen = try? s.glance(at: id)
            let image = seen?.thumbnail.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
                .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
            DispatchQueue.main.async { [self] in
                looking = false
                guard session === s else { return }
                if let photo = seen?.photo { details[id] = photo; names[id] = photo.name; saved[id] = known.has(photo) }
                if let image {
                    small[id] = Small(image: image, orientation: seen?.photo.orientation ?? 1)
                } else {
                    failed.insert(id)
                }
                look()
            }
        }
    }

    // MARK: Choosing and copying

    func toggle(_ id: UInt32) { if chosen.remove(id) == nil { chosen.insert(id) } }
    func chooseAll() { chosen = Set(ids) }

    func stop() { session?.stopCopying() }

    func copyChosen() {
        guard copying == nil, let s = session else { return }
        let wanted = ids.filter(chosen.contains)
        guard !wanted.isEmpty else { return }
        s.stopCopying(false)
        copying = Copying(number: 1, count: wanted.count, fraction: 0); result = nil; problem = nil
        refresh()
        let folder = known
        Task {
            var new = 0, had = 0, reduced = false
            for (i, id) in wanted.enumerated() {
                copying = Copying(number: i + 1, count: wanted.count, fraction: 0)
                do {
                    let done = try await withCheckedThrowingContinuation { c in
                        s.queue.async {
                            c.resume(
                                with: Result {
                                    try s.copy(id, to: folder) { f in
                                        DispatchQueue.main.async { if self.session === s { self.copying?.fraction = f } }
                                    }
                                })
                        }
                    }
                    guard session === s else { return }
                    done.isNew ? (new += 1) : (had += 1)
                    saved[id] = done.file; chosen.remove(id)
                    if done.isNew, let photo = details[id], Self.isReduced(done.file, comparedWith: photo) { reduced = true }
                } catch {
                    guard session === s else { return }
                    if error as? CameraError != .stopped { problem = error.localizedDescription }
                    break
                }
            }
            copying = nil
            result = Self.summary(new: new, had: had)
            if reduced, problem == nil {
                problem =
                    "The camera sent smaller copies. Look for a setting on it that resizes images for smartphones, and turn it off."
            }
            look()
        }
    }

    private static func summary(new: Int, had: Int) -> String? {
        let photos = { (n: Int) in n == 1 ? "1 photo" : "\(n) photos" }
        if new > 0 { return "Saved \(photos(new))" + (had > 0 ? ". \(photos(had)) already here." : ".") }
        return had > 0 ? "\(photos(had)) already here." : nil
    }

    private static func isReduced(_ file: URL, comparedWith photo: CardPhoto) -> Bool {
        guard photo.isJPEG, let source = CGImageSourceCreateWithURL(file as CFURL, nil),
            let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int
        else { return false }
        return Double(max(w, h)) < 0.9 * Double(max(photo.width, photo.height))
    }
}
