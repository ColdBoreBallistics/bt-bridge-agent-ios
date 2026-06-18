import Foundation
import CoreBluetooth
import BTBridgeCore
import os

// MARK: - Thread-safe name filter holder

/// Wraps an optional String behind an os_unfair_lock so the value can be written
/// on the main actor (startScan) and read from any thread (CB delegate queue)
/// without asserting actor isolation.
private final class NameFilterHolder: @unchecked Sendable {
    private var _value: String?
    private var lock = os_unfair_lock()

    var value: String? {
        get {
            os_unfair_lock_lock(&lock)
            defer { os_unfair_lock_unlock(&lock) }
            return _value
        }
        set {
            os_unfair_lock_lock(&lock)
            defer { os_unfair_lock_unlock(&lock) }
            _value = newValue
        }
    }
}

// MARK: - Sendable box for CBPeripheral

/// CBPeripheral is not Sendable, but we transfer it to @MainActor for storage in
/// the peripherals map. Ownership is handed off at that point — the box prevents
/// the compiler from treating a concurrent access as a race.
private struct PeripheralBox: @unchecked Sendable {
    let peripheral: CBPeripheral
}

// MARK: - BleCentral

/// CoreBluetooth central. Mirrors the Android BleManager's protocol-event
/// output but uses CBPeripheral.identifier UUIDs as the `address` (iOS exposes
/// no MAC). All commands look the peripheral up in `peripherals` and operate on
/// the object. setNotifyValue replaces Android's manual CCCD write.
@MainActor
final class BleCentral: NSObject {
    var onEvent: ((String) -> Void)?
    var advertisedName: (String) -> String? = { _ in nil }

    private var central: CBCentralManager!
    private let bleQueue = DispatchQueue(label: "btbridge.ble")
    private var peripherals: [String: CBPeripheral] = [:]
    private let nameFilterHolder = NameFilterHolder()
    private var nameFilter: String? {
        get { nameFilterHolder.value }
        set { nameFilterHolder.value = newValue }
    }
    private var scanTimer: Timer?

    // req_id correlation (serialized by CoreBluetooth's per-peripheral ordering).
    private var pendingReadReqId: [String: String] = [:]    // char uuid → reqId
    private var pendingWriteReqId: [String: String] = [:]
    private var discovering: [String: Int] = [:]            // peripheral id → outstanding services

    var isPoweredOn: Bool { central?.state == .poweredOn }

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: bleQueue)
    }

    private func emit(_ json: String) { Task { @MainActor in self.onEvent?(json) } }

    // MARK: - Commands (called on main actor; hop to CB via the manager which is queue-backed)

    func startScan(timeoutMs: Int, nameFilter: String?) {
        guard isPoweredOn else {
            emit(AgentEvent.error(code: "ble_unavailable", message: "Bluetooth not powered on"))
            return
        }
        self.nameFilter = nameFilter
        central.scanForPeripherals(withServices: nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        scanTimer?.invalidate()
        if timeoutMs > 0 {
            scanTimer = Timer.scheduledTimer(withTimeInterval: Double(timeoutMs) / 1000.0,
                                             repeats: false) { [weak self] _ in
                Task { @MainActor in self?.stopScan() }
            }
        }
    }

    func stopScan() {
        scanTimer?.invalidate(); scanTimer = nil
        if isPoweredOn { central.stopScan() }
    }

    func connect(address: String) {
        guard isPoweredOn else {
            emit(AgentEvent.error(code: "ble_unavailable", message: "off"))
            return
        }
        guard let p = resolve(address) else {
            emit(AgentEvent.error(code: "connect_failed", message: "unknown peripheral \(address)"))
            return
        }
        central.connect(p, options: nil)
    }

    func disconnect(address: String) {
        guard let p = peripherals[address] else { return }
        central.cancelPeripheralConnection(p)
    }

    func discover(address: String) {
        guard let p = peripherals[address] else {
            emit(AgentEvent.error(code: "gatt_error", message: "not connected"))
            return
        }
        p.discoverServices(nil)
    }

    func subscribe(address: String, char: String) {
        guard let p = peripherals[address], let c = characteristic(p, char) else {
            emit(AgentEvent.error(code: "gatt_error", message: "char not found"))
            return
        }
        p.setNotifyValue(true, for: c)
    }

    func unsubscribe(address: String, char: String) {
        guard let p = peripherals[address], let c = characteristic(p, char) else { return }
        p.setNotifyValue(false, for: c)
    }

    func read(address: String, char: String, reqId: String) {
        guard let p = peripherals[address], let c = characteristic(p, char) else {
            emit(AgentEvent.error(code: "gatt_error", message: "char not found"))
            return
        }
        pendingReadReqId[c.uuid.uuidString.lowercased()] = reqId
        p.readValue(for: c)
    }

    func write(address: String, char: String, value: [UInt8], rsp: Bool, reqId: String) {
        guard let p = peripherals[address], let c = characteristic(p, char) else {
            emit(AgentEvent.error(code: "gatt_error", message: "char not found"))
            return
        }
        let data = Data(value)
        if rsp {
            pendingWriteReqId[c.uuid.uuidString.lowercased()] = reqId
            p.writeValue(data, for: c, type: .withResponse)
        } else {
            p.writeValue(data, for: c, type: .withoutResponse)
            // No callback for .withoutResponse; emit nothing (Android's broker ignores it too).
        }
    }

    // MARK: - Lookup helpers

    private func resolve(_ address: String) -> CBPeripheral? {
        if let p = peripherals[address] { return p }
        if let uuid = UUID(uuidString: address) {
            let known = central.retrievePeripherals(withIdentifiers: [uuid])
            if let p = known.first { peripherals[address] = p; return p }
        }
        return nil
    }

    private func characteristic(_ p: CBPeripheral, _ uuid: String) -> CBCharacteristic? {
        let target = uuid.lowercased()
        for svc in p.services ?? [] {
            for ch in svc.characteristics ?? []
                where Hex.expandUUID(ch.uuid.uuidString) == Hex.expandUUID(target) {
                return ch
            }
        }
        return nil
    }

    private func props(_ c: CBCharacteristic) -> [String] {
        propsFromRaw(c.properties)
    }

    /// Called from nonisolated delegate context (bleQueue) — takes the raw
    /// CBCharacteristicProperties value (a OptionSet struct, Sendable) rather
    /// than the CBCharacteristic object itself (not Sendable).
    nonisolated private func propsFromRaw(_ p: CBCharacteristicProperties) -> [String] {
        var out: [String] = []
        if p.contains(.read) { out.append("read") }
        if p.contains(.write) { out.append("write") }
        if p.contains(.writeWithoutResponse) { out.append("write_no_response") }
        if p.contains(.notify) { out.append("notify") }
        if p.contains(.indicate) { out.append("indicate") }
        return out
    }
}

// MARK: - CBCentralManagerDelegate

extension BleCentral: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        Task { @MainActor in
            switch state {
            case .poweredOff:
                self.onEvent?(AgentEvent.error(code: "ble_unavailable", message: "powered off"))
            case .unauthorized:
                self.onEvent?(AgentEvent.error(code: "permission_denied", message: "unauthorized"))
            case .unsupported:
                self.onEvent?(AgentEvent.error(code: "ble_unavailable", message: "unsupported"))
            default:
                break
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any],
                                    rssi RSSI: NSNumber) {
        let id = peripheral.identifier.uuidString.lowercased()
        let advName = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        let rssi = RSSI.intValue
        // Read nameFilter through the lock — safe from any thread; no actor assertion.
        let filter = nameFilterHolder.value
        let box = PeripheralBox(peripheral: peripheral)
        Task { @MainActor in
            self.peripherals[id] = box.peripheral
            guard let name = advName else { return }   // Android drops nameless ads
            if let f = filter, !name.hasPrefix(f) { return }
            self.onEvent?(AgentEvent.scanResult(address: id, name: name, rssi: rssi))
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didConnect peripheral: CBPeripheral) {
        peripheral.delegate = self
        let id = peripheral.identifier.uuidString.lowercased()
        let box = PeripheralBox(peripheral: peripheral)
        Task { @MainActor in
            self.peripherals[id] = box.peripheral
            self.onEvent?(AgentEvent.connected(address: id))
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didFailToConnect peripheral: CBPeripheral,
                                    error: Error?) {
        let id = peripheral.identifier.uuidString.lowercased()
        Task { @MainActor in
            self.pendingReadReqId.removeAll()
            self.pendingWriteReqId.removeAll()
            self.onEvent?(AgentEvent.disconnected(address: id,
                code: (error as NSError?)?.code ?? 1))
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didDisconnectPeripheral peripheral: CBPeripheral,
                                    error: Error?) {
        let id = peripheral.identifier.uuidString.lowercased()
        let code = (error == nil) ? 0 : ((error as NSError?)?.code ?? 1)
        Task { @MainActor in
            self.pendingReadReqId.removeAll()
            self.pendingWriteReqId.removeAll()
            self.onEvent?(AgentEvent.disconnected(address: id, code: code))
        }
    }
}

// MARK: - CBPeripheralDelegate

extension BleCentral: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didDiscoverServices error: Error?) {
        let id = peripheral.identifier.uuidString.lowercased()
        let serviceCount = (peripheral.services ?? []).count
        // Kick off characteristic discovery on bleQueue before hopping to MainActor.
        for svc in peripheral.services ?? [] { peripheral.discoverCharacteristics(nil, for: svc) }
        Task { @MainActor in
            self.discovering[id] = serviceCount
            if serviceCount == 0 {
                self.onEvent?(AgentEvent.servicesDiscovered(address: id,
                    name: self.advertisedName(id), services: []))
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didDiscoverCharacteristicsFor service: CBService,
                                error: Error?) {
        let id = peripheral.identifier.uuidString.lowercased()
        // Build the full descriptor list here on bleQueue — all CB object reads
        // happen before the Task boundary so no non-Sendable values cross.
        let descriptors: [ServiceDescriptor] = (peripheral.services ?? []).map { svc in
            ServiceDescriptor(
                uuid: Hex.expandUUID(svc.uuid.uuidString),
                chars: (svc.characteristics ?? []).map { ch in
                    CharDescriptor(uuid: Hex.expandUUID(ch.uuid.uuidString),
                                   props: self.propsFromRaw(ch.properties))
                })
        }
        Task { @MainActor in
            let remaining = (self.discovering[id] ?? 1) - 1
            self.discovering[id] = remaining
            if remaining <= 0 {
                self.onEvent?(AgentEvent.servicesDiscovered(address: id,
                    name: self.advertisedName(id), services: descriptors))
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didUpdateValueFor characteristic: CBCharacteristic,
                                error: Error?) {
        let id = peripheral.identifier.uuidString.lowercased()
        let charUuid = Hex.expandUUID(characteristic.uuid.uuidString)
        let charKey = characteristic.uuid.uuidString.lowercased()
        let bytes = [UInt8](characteristic.value ?? Data())
        let isNotifying = characteristic.isNotifying
        let status = (error == nil) ? 0 : ((error as NSError?)?.code ?? 1)
        Task { @MainActor in
            if let reqId = self.pendingReadReqId[charKey] {
                self.pendingReadReqId[charKey] = nil
                self.onEvent?(AgentEvent.readResult(address: id, char: charUuid,
                    value: bytes, status: status, reqId: reqId))
            } else if isNotifying {
                self.onEvent?(AgentEvent.notification(address: id, char: charUuid, value: bytes))
            } else {
                // Unsolicited update with no pending read; treat as notification.
                self.onEvent?(AgentEvent.notification(address: id, char: charUuid, value: bytes))
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didWriteValueFor characteristic: CBCharacteristic,
                                error: Error?) {
        let id = peripheral.identifier.uuidString.lowercased()
        let charUuid = Hex.expandUUID(characteristic.uuid.uuidString)
        let charKey = characteristic.uuid.uuidString.lowercased()
        let status = (error == nil) ? 0 : ((error as NSError?)?.code ?? 1)
        Task { @MainActor in
            let reqId = self.pendingWriteReqId[charKey] ?? ""
            self.pendingWriteReqId[charKey] = nil
            self.onEvent?(AgentEvent.writeResult(address: id, char: charUuid,
                status: status, reqId: reqId))
        }
    }
}
