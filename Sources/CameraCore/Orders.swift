import Foundation

public enum Prop: UInt16, CaseIterable {
    case whiteBalance = 0x5005, aperture = 0x5007, focusMode = 0x500a, flash = 0x500c, mode = 0x500e
    case exposureBias = 0x5010, selfTimer = 0x5012
    case filmSimulation = 0xd001, quality = 0xd018, dials = 0xd028, iso = 0xd02a
    case focusPoint = 0xd17c, focusLock = 0xd209, events = 0xd212, error = 0xd21b
    case shotsLeft = 0xd229, shutter = 0xd240, battery = 0xd242
    case cameraState = 0xdf00, clientState = 0xdf01
    // The camera's own gallery, for copying photos
    case photoCount = 0xd222, galleryState = 0xd22b, filteredCount = 0xd620, filteredPhotos = 0xd621
    case wholePhotos = 0xd226, realSizes = 0xd227
    case remoteVersion = 0xdf24, imageViewVersion = 0xdf25, photoViewExVersion = 0xdf28, remoteExVersion = 0xdf2a
}

/// Everything this app is able to say to the camera. Deleting, formatting, uploading,
/// firmware and clock commands do not exist here, and `Gate` refuses them again below.
public enum Order: Equatable {
    case openSession, closeSession
    case read(Prop)
    case write(Prop, Data)
    case describeSettings
    case startRemote, stopRemote(UInt32)
    case takePhoto, lastPhotoPreview
    case focus(UInt32), releaseFocus
    case stepShutter(up: Bool), stepAperture(up: Bool), stepExposure(up: Bool)
    // Copying photos. These only read.
    case photoList, photoInfo(UInt32), photoThumbnail(UInt32), photoPiece(UInt32, offset: UInt32, length: UInt32)
    case galleryFilters, galleryDates, galleryFirstInfo, galleryFirstThumbnail

    /// The most of a photo that is asked for at once.
    public static let largestPiece = 1 << 20

    public var code: UInt16 {
        switch self {
        case .openSession: return 0x1002
        case .closeSession: return 0x1003
        case .takePhoto: return 0x100e
        case .read: return 0x1015
        case .write: return 0x1016
        case .stopRemote: return 0x1018
        case .startRemote: return 0x101c
        case .lastPhotoPreview: return 0x9022
        case .focus: return 0x9026
        case .releaseFocus: return 0x9027
        case .describeSettings: return 0x902b
        case .stepShutter: return 0x902c
        case .stepAperture: return 0x902d
        case .stepExposure: return 0x902e
        case .photoList: return 0x1007
        case .photoInfo: return 0x1008
        case .photoThumbnail: return 0x100a
        case .photoPiece: return 0x101b
        case .galleryFilters: return 0x9050
        case .galleryDates: return 0x9053
        case .galleryFirstInfo: return 0x9054
        case .galleryFirstThumbnail: return 0x9055
        }
    }

    public var params: [UInt32] {
        switch self {
        case .openSession: return [1]
        case .read(let p), .write(let p, _): return [UInt32(p.rawValue)]
        case .takePhoto, .startRemote: return [0, 0]
        case .stopRemote(let id): return [id]
        case .focus(let point): return [point]
        case .stepShutter(let up), .stepAperture(let up), .stepExposure(let up): return [up ? 1 : 0]
        case .photoList: return [0xffff_ffff, 0, 0]
        case .photoInfo(let photo), .photoThumbnail(let photo): return [photo]
        case .photoPiece(let photo, let offset, let length): return [photo, offset, length]
        case .galleryDates: return [0, 30000]
        case .galleryFirstInfo, .galleryFirstThumbnail: return [0x1000_0001]
        default: return []
        }
    }

    /// Asked many times over, so not worth a line each in the log.
    var isRoutine: Bool {
        switch self {
        case .read(.events), .photoInfo, .photoThumbnail, .photoPiece: return true
        default: return false
        }
    }

    public var payload: Data? { if case .write(_, let d) = self { return d }; return nil }
}

/// Second, independent check on the finished bytes, just before they leave the Mac.
public enum Gate {
    static let commands: Set<UInt16> = [
        0x1002, 0x1003, 0x100e, 0x1015, 0x1016, 0x1018, 0x101c,
        0x9022, 0x9026, 0x9027, 0x902b, 0x902c, 0x902d, 0x902e,
        0x1007, 0x1008, 0x100a, 0x101b, 0x9050, 0x9053, 0x9054, 0x9055,
    ]
    static let writable: Set<UInt32> = [
        0x5005, 0x500c, 0x5012, 0xd001, 0xd02a, 0xd226, 0xd227,
        0xdf00, 0xdf01, 0xdf28, 0xdf2a,
    ]

    public static func allows(_ packet: Packet) -> Bool {
        switch packet.kind {
        case .command:
            guard commands.contains(packet.code) else { return false }
            if packet.code == 0x1016 { return packet.params.count == 1 && writable.contains(packet.params[0]) }
            if packet.code == 0x101b { return packet.params.count == 3 && packet.params[2] <= 1 << 20 }
            return true
        case .data:
            return packet.code == 0x1016 && (1...4).contains(packet.body.count)
        case .response, .event:
            return false
        }
    }
}
