import CameraCore
import CoreLocation
import CoreWLAN
import Foundation

/// macOS only shows network names to apps with Location permission, and without a name
/// there is no safe way to tell the camera's network from the Mac's own.
@MainActor
final class NetworkNames: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<Void, Never>?

    override init() { super.init(); manager.delegate = self }

    func allow() async -> Bool {
        if manager.authorizationStatus == .notDetermined {
            await withCheckedContinuation { c in
                waiting = c
                manager.requestWhenInUseAuthorization()
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(60)); self?.answered()
                }
            }
        }
        let status = manager.authorizationStatus
        note("Location permission status \(status.rawValue)")
        return status == .authorizedAlways
    }
    private func answered() { waiting?.resume(); waiting = nil }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        MainActor.assumeIsolated { if manager.authorizationStatus != .notDetermined { answered() } }
    }
}

/// Moves the Mac onto the camera's network and back. Nothing is saved to the known networks list.
enum WiFi {
    static var interfaceName: String? { CWWiFiClient.shared().interface()?.interfaceName }

    /// Joins only a network whose name is exactly the camera's. Returns false if that wasn't possible.
    static func join(name: String, password: String) async -> Bool {
        await Task.detached {
            guard let wifi = CWWiFiClient.shared().interface() else { return false }
            for round in 1...5 {
                do {
                    let seen = try wifi.scanForNetworks(withSSID: Data(name.utf8), includeHidden: true)
                    if let network = seen.filter({ $0.ssid == name }).max(by: { $0.rssiValue < $1.rssiValue }) {
                        try wifi.associate(to: network, password: password.isEmpty ? nil : password)
                        note("Joined the camera's Wi-Fi on try \(round)")
                        return true
                    }
                    note(
                        "Camera's Wi-Fi not found on try \(round): \(seen.count) answers, \(seen.filter { $0.ssid == nil }.count) without a name"
                    )
                } catch { note("Join try \(round) failed: \((error as NSError).domain) \((error as NSError).code)") }
                try? await Task.sleep(for: .seconds(1.5))
            }
            return false
        }.value
    }

    /// Leaves the camera's network. Restarting Wi-Fi makes macOS return to the usual one.
    static func goHome(from camera: String) async {
        await Task.detached {
            guard let wifi = CWWiFiClient.shared().interface() else { return }
            if let now = wifi.ssid(), now != camera { note("Already on another network, Wi-Fi left alone"); return }
            wifi.disassociate()
            try? wifi.setPower(false)
            try? await Task.sleep(for: .seconds(1))
            do { try wifi.setPower(true); note("Wi-Fi handed back") } catch { note("Couldn't turn Wi-Fi back on: \(error)") }
        }.value
    }
}
