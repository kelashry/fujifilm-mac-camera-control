import CoreGraphics
import Foundation
import Vision

/// Looks for faces in the live picture, on this Mac. Pictures are dropped, never queued, while it is busy.
public final class FaceFinder: @unchecked Sendable {
    private let lock = NSLock(), queue = DispatchQueue(label: "faces", qos: .userInitiated)
    private var tracker = FaceTracker(), busy = false, round = 0

    public init() {}

    public func look(at image: CGImage, done: @escaping (CGRect?, [CGRect]) -> Void) {
        lock.lock()
        if busy { lock.unlock(); return }
        busy = true; let mine = round
        lock.unlock()
        queue.async { [self] in
            let found = Self.faces(in: image)
            lock.lock()
            busy = false
            guard mine == round else { lock.unlock(); return }
            tracker.update(found)
            let (face, others) = (tracker.face, tracker.others)
            lock.unlock()
            done(face, others)
        }
    }

    public static func faces(in image: CGImage) -> [CGRect] {
        let ask = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: image).perform([ask])
        return (ask.results ?? []).map {
            let b = $0.boundingBox; return CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
        }
    }

    public func choose(at p: CGPoint) -> Bool { lock.lock(); defer { lock.unlock() }; return tracker.choose(at: p) }
    public func forget() { lock.lock(); tracker.forget(); round += 1; lock.unlock() }
    /// Where to focus right now, or nil with no face in view.
    public var aim: CGPoint? { lock.lock(); defer { lock.unlock() }; return tracker.face.map(FaceTracker.aim) }
}
