import CameraCore
import CoreBluetooth
import Foundation

struct FoundCamera: Identifiable, Equatable {
    let id: UUID
    var name: String
}

enum BluetoothProblem: LocalizedError {
    case off, notAllowed, timedOut(String), dropped, olderPairing, pairingRefused, wifiNotReady

    var errorDescription: String? {
        switch self {
        case .off: return "Bluetooth is off on this Mac."
        case .notAllowed: return "Allow Camera Control in System Settings, Privacy & Security, Bluetooth."
        case .timedOut(let what): return "The camera didn't answer while \(what)."
        case .dropped: return "The Bluetooth connection dropped."
        case .olderPairing: return "This camera uses an older pairing method that this app doesn't support."
        case .pairingRefused:
            return "Pairing didn't finish. On the camera, delete this Mac from the Bluetooth pairing list, then pair again."
        case .wifiNotReady: return "The camera didn't start its Wi-Fi. Leave any menu, go to the shooting screen and try again."
        }
    }
}

/// Pairs with the camera, fires its shutter, and asks it to turn on its Wi-Fi.
/// Everything here happens on the main queue.
@MainActor
final class CameraBluetooth: NSObject {
    private enum ID {
        static let company: [UInt8] = [0xd8, 0x04]
        static let pairing = CBUUID(string: "123d8f06-62a1-4935-9322-833c531ee225")
        static let status = CBUUID(string: "f557d96b-8284-4667-8793-b971c1deca2a")
        static let clientName = CBUUID(string: "85b9163e-62d1-49ff-a6f5-054b4630d4a1")
        static let networkName = CBUUID(string: "bf6dc9cf-3606-4ec9-a4c8-d77576e93ea4")
        static let networkPassword = CBUUID(string: "e809256a-915c-4967-92e8-53b7d4cad213")
        static let shutter = CBUUID(string: "7fcf49c6-4ff0-4777-a03d-1a79166af7a8")
        static let wifiTrigger = CBUUID(string: "600655e6-3637-42f1-8fb2-44efc5c63b13")
        static let wifiStatus = CBUUID(string: "a68e3f66-0fcc-4395-8d4c-aa980b5877fa")
        static let subscriptions = [
            "a68e3f66-0fcc-4395-8d4c-aa980b5877fa", "bd17ba04-b76b-4892-a545-b73ba1f74dae",
            "f9150137-5d40-4801-a8dc-f7fc5b01da50", "ad06c7b7-f41a-46f4-a29a-712055319122",
            "7170fd5a-56d9-4c19-b043-7a7047d8e1a0", "bf6dc9cf-3606-4ec9-a4c8-d77576e93ea4",
            "75823784-fbb7-4b71-abae-cd9a34072e3c", "e6692c5c-b7cd-44f4-95fc-eda07ce32560",
            "aab609c4-94dd-4d89-bc60-665d5090b828", "2a125640-706d-4dd1-b420-c0f4ab93c361",
            "82a9f452-c5ce-4ef5-8203-3fc9a47f8171", "deef7187-3f43-4364-9e22-11a8c8a15951",
            "c95d91ae-b247-4d6d-8661-7dd5d6a0f85b",
        ].map { CBUUID(string: $0) }
    }

    var onFound: (([FoundCamera]) -> Void)?
    var onDropped: (() -> Void)?
    private(set) var isReady = false

    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var found: [FoundCamera] = []
    private var active: CBPeripheral?
    private var characteristics: [CBUUID: CBCharacteristic] = [:]
    private var servicesLeft = 0
    private var latest: [CBUUID: Data] = [:]
    private var waiters: [String: CheckedContinuation<Data, Error>] = [:]
    private var tickets: [String: Int] = [:]
    private var nextTicket = 0

    // MARK: Waiting for answers

    private func wait(_ key: String, _ seconds: Double, doing what: String, start: () -> Void) async throws -> Data {
        finish(key, .failure(BluetoothProblem.dropped))
        nextTicket += 1
        let ticket = nextTicket
        return try await withCheckedThrowingContinuation { c in
            waiters[key] = c; tickets[key] = ticket
            start()
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard let self, self.tickets[key] == ticket else { return }
                self.finish(key, .failure(BluetoothProblem.timedOut(what)))
            }
        }
    }
    private func finish(_ key: String, _ result: Result<Data, Error>) {
        tickets[key] = nil
        waiters.removeValue(forKey: key)?.resume(with: result)
    }

    private func read(_ id: CBUUID, _ seconds: Double = 10, doing what: String) async throws -> Data {
        guard let p = active, let c = characteristics[id] else { throw BluetoothProblem.dropped }
        return try await wait("r" + id.uuidString, seconds, doing: what) { p.readValue(for: c) }
    }
    private func write(_ id: CBUUID, _ bytes: Data, _ seconds: Double = 10, doing what: String) async throws {
        guard let p = active, let c = characteristics[id] else { throw BluetoothProblem.dropped }
        _ = try await wait("w" + id.uuidString, seconds, doing: what) { p.writeValue(bytes, for: c, type: .withResponse) }
    }

    // MARK: Steps

    func powerOn() async throws {
        if central == nil {
            _ = try await wait("power", 60, doing: "starting Bluetooth") {
                central = CBCentralManager(delegate: self, queue: .main)
            }
        }
        switch central?.state {
        case .poweredOn: return
        case .unauthorized: throw BluetoothProblem.notAllowed
        default: throw BluetoothProblem.off
        }
    }

    func scan() {
        found = []; onFound?([])
        central?.scanForPeripherals(withServices: nil)
    }
    func stopScan() { central?.stopScan() }

    func connect(to id: UUID, step: (String) -> Void) async throws {
        guard let central else { throw BluetoothProblem.off }
        stopScan()
        guard let p = peripherals[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first else {
            throw BluetoothProblem.timedOut("connecting")
        }
        peripherals[id] = p; active = p; p.delegate = self; characteristics = [:]; latest = [:]
        do {
            _ = try await wait("connect", 25, doing: "connecting. Check it's on and Bluetooth is enabled") { central.connect(p) }
            note("Bluetooth connected")
            _ = try await wait("discover", 20, doing: "listing its features") { p.discoverServices(nil) }
            guard characteristics[ID.status] != nil else { throw BluetoothProblem.olderPairing }

            step("Accept pairing on this Mac and on the camera")
            var status: Data
            do { status = try await read(ID.status, 90, doing: "pairing") } catch let e as CBATTError
                where [.insufficientAuthentication, .insufficientEncryption].contains(e.code)
            { throw BluetoothProblem.pairingRefused }
            guard status.count == 4 else { throw BluetoothProblem.pairingRefused }
            status[status.startIndex + 3] = 0x20
            try await write(ID.status, status, doing: "pairing")
            let name = Data(Hello.clientName.utf8)
            try await write(ID.clientName, name, doing: "introducing this Mac")
            step("Setting up")
            for id in ID.subscriptions {
                guard let c = characteristics[id] else { continue }
                do { _ = try await wait("n" + id.uuidString, 5, doing: "subscribing") { p.setNotifyValue(true, for: c) } } catch {
                    note("Subscription \(id.uuidString.prefix(8)) skipped: \(error.localizedDescription)")
                }
                guard active != nil else { throw BluetoothProblem.dropped }
            }
            isReady = true
            note("Bluetooth ready")
        } catch {
            note("Bluetooth setup failed: \(error)")
            disconnect(); throw error
        }
    }

    /// Name and password of the camera's own network. Kept in memory only and never logged.
    func network() async throws -> (name: String, password: String) {
        let name = try await read(ID.networkName, doing: "sharing its Wi-Fi name")
        let password =
            characteristics[ID.networkPassword] == nil
            ? Data() : try await read(ID.networkPassword, doing: "sharing its Wi-Fi password")
        func text(_ d: Data) -> String { String(decoding: d.prefix { $0 != 0 }, as: UTF8.self) }
        return (text(name), text(password))
    }

    func startWiFi() async throws {
        try await press([0, 0])
        try await Task.sleep(for: .seconds(1))
        latest[ID.wifiStatus] = nil
        try await write(ID.wifiTrigger, Data([4, 0]), doing: "starting its Wi-Fi")
        for _ in 0..<100 {  // the camera needs 6 to 8 seconds
            if latest[ID.wifiStatus]?.first == 1 { note("Camera Wi-Fi is up"); return }
            guard active != nil else { throw BluetoothProblem.dropped }
            try await Task.sleep(for: .milliseconds(200))
        }
        note("Wi-Fi status stayed at \(latest[ID.wifiStatus]?.hex ?? "nothing")")
        throw BluetoothProblem.wifiNotReady
    }

    private func press(_ state: [UInt8]) async throws {
        try await write(ID.shutter, Data([1, 0]), doing: "using the shutter")
        try await write(ID.shutter, Data(state), doing: "using the shutter")
    }

    func takePhoto() async throws {
        do {
            try await press([3, 0])  // half press, so autofocus has time
            try await Task.sleep(for: .milliseconds(400))
            try await press([2, 0])
            try await Task.sleep(for: .milliseconds(150))
        } catch { try? await press([0, 0]); throw error }
        try await press([0, 0])
        note("Photo by Bluetooth")
    }

    func disconnect() {
        isReady = false
        if let p = active { active = nil; central?.cancelPeripheralConnection(p) }
        characteristics = [:]
        for key in Array(waiters.keys) { finish(key, .failure(BluetoothProblem.dropped)) }
    }
}

extension CameraBluetooth: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ c: CBCentralManager) {
        MainActor.assumeIsolated { if c.state != .unknown && c.state != .resetting { finish("power", .success(Data())) } }
    }
    nonisolated func centralManager(
        _ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData ad: [String: Any], rssi: NSNumber
    ) {
        MainActor.assumeIsolated {
            guard let maker = ad[CBAdvertisementDataManufacturerDataKey] as? Data, Array(maker.prefix(2)) == ID.company else {
                return
            }
            peripherals[p.identifier] = p
            let name = ad[CBAdvertisementDataLocalNameKey] as? String ?? p.name ?? "Fujifilm camera"
            if let i = found.firstIndex(where: { $0.id == p.identifier }) {
                guard found[i].name != name, name != "Fujifilm camera" else { return }
                found[i].name = name
            } else {
                found.append(.init(id: p.identifier, name: name))
            }
            onFound?(found)
        }
    }
    nonisolated func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        MainActor.assumeIsolated { finish("connect", .success(Data())) }
    }
    nonisolated func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { finish("connect", .failure(error ?? BluetoothProblem.dropped)) }
    }
    nonisolated func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            guard p == active else { return }
            note("Bluetooth dropped: \(error?.localizedDescription ?? "no reason")")
            let wasReady = isReady
            active = nil; disconnect()
            if wasReady { onDropped?() }
        }
    }
    nonisolated func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard let services = p.services, !services.isEmpty else {
                finish("discover", .failure(error ?? BluetoothProblem.dropped)); return
            }
            servicesLeft = services.count
            services.forEach { p.discoverCharacteristics(nil, for: $0) }
        }
    }
    nonisolated func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        MainActor.assumeIsolated {
            s.characteristics?.forEach { characteristics[$0.uuid] = $0 }
            servicesLeft -= 1
            if servicesLeft == 0 { finish("discover", .success(Data())) }
        }
    }
    nonisolated func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            let value = c.value ?? Data()
            latest[c.uuid] = value
            if c.uuid == ID.wifiStatus { note("Wi-Fi status \(value.hex)") }
            finish("r" + c.uuid.uuidString, error.map { .failure($0) } ?? .success(value))
        }
    }
    nonisolated func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated { finish("w" + c.uuid.uuidString, error.map { .failure($0) } ?? .success(Data())) }
    }
    nonisolated func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated { finish("n" + c.uuid.uuidString, error.map { .failure($0) } ?? .success(Data())) }
    }
}
