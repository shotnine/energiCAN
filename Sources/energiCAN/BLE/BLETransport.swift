import Foundation
import CoreBluetooth

/// Talks to a BLE ELM327-style dongle (e.g. Veepeak OBDCheck BLE+).
/// The dongle exposes a serial-over-BLE service: one characteristic we write
/// commands to, and one that notifies us with the response bytes.
@MainActor
final class BLETransport: NSObject, ObservableObject {
    enum State: Equatable {
        case unknown, poweredOff, unauthorized, unsupported
        case idle, scanning, connecting, discovering, ready
    }

    struct Discovered: Identifiable, Equatable {
        let id: UUID
        var name: String
        var rssi: Int
        var looksLikeOBD: Bool
    }

    @Published private(set) var state: State = .unknown
    @Published private(set) var discovered: [Discovered] = []
    @Published private(set) var connectedName: String?
    @Published var lastError: String?

    /// Raw bytes from the dongle. Called on the main actor.
    var onData: ((Data) -> Void)?
    var onReady: (() -> Void)?
    var onDisconnect: (() -> Void)?

    /// Serial service UUIDs used by common BLE OBD dongles.
    /// Veepeak BLE+ uses FFF0 (notify FFF1 / write FFF2).
    nonisolated static let preferredServices: [CBUUID] = [
        CBUUID(string: "FFF0"),
        CBUUID(string: "FFE0"),
        CBUUID(string: "18F0"),
        CBUUID(string: "E7810A71-73AE-499D-8C15-FAA9AEF0C3F2"),
    ]

    private var central: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var notifyChar: CBCharacteristic?
    private var servicesPending = 0
    private var wantScan = false
    private var autoReconnect = false

    private static let lastPeripheralKey = "lastPeripheralID"
    /// Lets iOS relaunch the app in the background when it was closed to free memory while connected
    /// (or while a reconnect was pending), and hand back the dongle link. Not after the user swipes it away.
    private static let restoreID = "energican.central"

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil,
                                   options: [CBCentralManagerOptionRestoreIdentifierKey: Self.restoreID])
    }

    var isReady: Bool { state == .ready }

    var hasRememberedDevice: Bool {
        UserDefaults.standard.string(forKey: Self.lastPeripheralKey) != nil
    }

    func startScan() {
        wantScan = true
        guard central.state == .poweredOn else { return }
        discovered.removeAll()
        // Many dongles do not advertise their service UUID, so scan for everything.
        central.scanForPeripherals(withServices: nil, options: nil)
        state = .scanning
    }

    func stopScan() {
        wantScan = false
        central.stopScan()
        if state == .scanning { state = .idle }
    }

    func connect(_ id: UUID) {
        guard let p = peripherals[id] else { return }
        central.stopScan()
        wantScan = false
        peripheral = p
        p.delegate = self
        state = .connecting
        lastError = nil
        autoReconnect = true
        UserDefaults.standard.set(id.uuidString, forKey: Self.lastPeripheralKey)
        central.connect(p, options: nil)
    }

    /// Reconnects to the last dongle used, if iOS still knows it.
    @discardableResult
    func reconnectLast() -> Bool {
        guard central.state == .poweredOn,
              let s = UserDefaults.standard.string(forKey: Self.lastPeripheralKey),
              let id = UUID(uuidString: s),
              let p = central.retrievePeripherals(withIdentifiers: [id]).first
        else { return false }
        peripherals[id] = p
        connect(id)
        return true
    }

    func disconnect() {
        autoReconnect = false
        if let p = peripheral {
            central.cancelPeripheralConnection(p)
        }
    }

    func forgetDevice() {
        disconnect()
        UserDefaults.standard.removeObject(forKey: Self.lastPeripheralKey)
    }

    func send(_ text: String) {
        guard let data = text.data(using: .ascii) else { return }
        send(data)
    }

    func send(_ data: Data) {
        guard let p = peripheral, let c = writeChar else { return }
        let type: CBCharacteristicWriteType =
            c.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        let mtu = max(20, p.maximumWriteValueLength(for: type))
        var i = 0
        while i < data.count {
            let end = min(i + mtu, data.count)
            p.writeValue(data.subdata(in: i..<end), for: c, type: type)
            i = end
        }
    }

    // MARK: - Internal helpers

    private func resetLink() {
        writeChar = nil
        notifyChar = nil
        servicesPending = 0
        connectedName = nil
    }

    private func chooseCharacteristics(in p: CBPeripheral) {
        let services = p.services ?? []
        // Prefer known serial services, then fall back to anything usable.
        let ordered = services.sorted { a, b in
            rank(a.uuid) < rank(b.uuid)
        }
        var notify: CBCharacteristic?
        var write: CBCharacteristic?
        for s in ordered {
            let chars = s.characteristics ?? []
            let n = chars.first { $0.properties.contains(.notify) || $0.properties.contains(.indicate) }
            let w = chars.first { $0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse) }
            if let n, let w {
                notify = n
                write = w
                break
            }
            if notify == nil { notify = n }
            if write == nil { write = w }
        }
        guard let notify, let write else {
            lastError = "This device doesn't expose a serial (notify + write) characteristic."
            disconnect()
            return
        }
        notifyChar = notify
        writeChar = write
        p.setNotifyValue(true, for: notify)
    }

    private func rank(_ uuid: CBUUID) -> Int {
        Self.preferredServices.firstIndex(of: uuid) ?? Self.preferredServices.count
    }
}

// MARK: - CBCentralManagerDelegate

extension BLETransport: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            switch central.state {
            case .poweredOn:
                if let p = peripheral, p.state == .connected || p.state == .connecting {
                    // Handed back by state restoration: carry on with that link.
                    if p.state == .connected, writeChar == nil {
                        state = .discovering
                        p.discoverServices(nil)
                    } else if p.state == .connecting {
                        state = .connecting
                    }
                    return
                }
                state = .idle
                if wantScan {
                    startScan()
                } else {
                    reconnectLast()
                }
            case .poweredOff: state = .poweredOff
            case .unauthorized: state = .unauthorized
            case .unsupported: state = .unsupported
            default: state = .unknown
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        let restored = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
        MainActor.assumeIsolated {
            let last = UserDefaults.standard.string(forKey: Self.lastPeripheralKey)
            guard let p = restored.first(where: { $0.identifier.uuidString == last }) ?? restored.first else { return }
            peripherals[p.identifier] = p
            peripheral = p
            p.delegate = self
            autoReconnect = true
            connectedName = p.name
            state = p.state == .connected ? .discovering : .connecting
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let advName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let advServices = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let rssi = RSSI.intValue
        MainActor.assumeIsolated {
            guard let name = advName ?? peripheral.name, !name.isEmpty else { return }
            let lower = name.lowercased()
            let obdish = advServices.contains { Self.preferredServices.contains($0) }
                || ["obd", "veepeak", "vlink", "elm", "obdlink", "ios-vlink", "ble"].contains { lower.contains($0) }
            peripherals[peripheral.identifier] = peripheral
            let entry = Discovered(id: peripheral.identifier, name: name, rssi: rssi, looksLikeOBD: obdish)
            if let i = discovered.firstIndex(where: { $0.id == entry.id }) {
                discovered[i] = entry
            } else {
                discovered.append(entry)
            }
            discovered.sort { ($0.looksLikeOBD ? 0 : 1, -$0.rssi) < ($1.looksLikeOBD ? 0 : 1, -$1.rssi) }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            state = .discovering
            connectedName = peripheral.name
            peripheral.discoverServices(nil)
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        let message = error?.localizedDescription
        MainActor.assumeIsolated {
            lastError = message ?? "Failed to connect."
            resetLink()
            state = .idle
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        let message = error?.localizedDescription
        MainActor.assumeIsolated {
            resetLink()
            state = .idle
            if let message { lastError = message }
            onDisconnect?()
            // Try to come back automatically (e.g. ignition cycled).
            if autoReconnect {
                state = .connecting
                central.connect(peripheral, options: nil)
            }
        }
    }
}

// MARK: - CBPeripheralDelegate

extension BLETransport: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            let services = peripheral.services ?? []
            servicesPending = services.count
            if services.isEmpty {
                lastError = "No services found on this device."
                disconnect()
            }
            for s in services {
                peripheral.discoverCharacteristics(nil, for: s)
            }
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        MainActor.assumeIsolated {
            servicesPending -= 1
            if servicesPending <= 0 {
                chooseCharacteristics(in: peripheral)
            }
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        let message = error?.localizedDescription
        MainActor.assumeIsolated {
            if let message {
                lastError = "Couldn't subscribe: \(message)"
                return
            }
            if characteristic.isNotifying, characteristic.uuid == notifyChar?.uuid {
                state = .ready
                onReady?()
            }
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard let data = characteristic.value else { return }
        MainActor.assumeIsolated {
            onData?(data)
        }
    }
}
