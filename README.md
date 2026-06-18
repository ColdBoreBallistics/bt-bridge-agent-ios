# bt-bridge-agent-ios

iOS BT bridge app for the BT Bridge test harness. The functional equivalent of
[bt-bridge-agent-android](https://github.com/ColdBoreBallistics/bt-bridge-agent-android) —
connects to [bt-bridge-broker](https://github.com/ColdBoreBallistics/bt-bridge-broker)
over TCP and executes BLE operations on demand.

**Status: Implemented.** The BTBridgeCore Swift package (wire protocol, BLE operations,
template display runtime) is fully implemented and passes 62 unit tests. The BTBridgeAgent
Xcode app — TcpClient (Network.framework), BleCentral (CoreBluetooth), AgentViewModel, and
SwiftUI views — builds clean under Swift 6 strict concurrency. On-device BLE verification
against real hardware requires a physical device (CoreBluetooth has no Simulator BLE support)
and has not yet been performed. The implementation guide below remains useful reference
material for contributors.

---

## Protocol

The wire protocol is identical to the Android implementation.
See [PROTOCOL.md](https://github.com/ColdBoreBallistics/bt-bridge-broker/blob/main/PROTOCOL.md)
in `bt-bridge-broker` — that is the authoritative specification.

Key points:
- TCP client: iOS app connects **outward** to the desktop server (not the other way around)
- Default port: `2653`
- Framing: newline-delimited JSON (`\n` terminated, UTF-8)
- Byte arrays: lowercase hex strings (no `0x` prefix)
- Timestamps: Unix epoch milliseconds

---

## Requirements

- iOS 16 or later
- Xcode 15 or later
- Physical iPhone or iPad (CoreBluetooth does not work in the iOS Simulator for real BLE)
- The desktop running `bt-bridge-broker` must be on the same local network

---

## iOS Implementation Guide

This section documents everything a developer needs to implement the iOS app from scratch,
following the same architecture as `bt-bridge-agent-android`.

### Frameworks

| Need | Framework / API |
|---|---|
| BLE Central | `CoreBluetooth` — `CBCentralManager`, `CBPeripheral`, `CBCharacteristic` |
| TCP client | `Network.framework` — `NWConnection` with `.tcp` parameters |
| UI | SwiftUI |
| JSON | `Codable` / `JSONDecoder` / `JSONEncoder` |
| Async | Swift Concurrency (`async`/`await`, `AsyncStream`) |

### Info.plist Keys Required

```xml
<key>NSBluetoothAlwaysUsageDescription</key>
<string>BT Bridge uses Bluetooth to connect to BLE devices for testing.</string>

<key>NSLocalNetworkUsageDescription</key>
<string>BT Bridge connects to the desktop test server over your local network.</string>
```

### BLE: Important iOS Differences from Android

1. **No MAC addresses.** CoreBluetooth does not expose MAC addresses on iOS 13+.
   Peripherals are identified by a `CBPeripheral.identifier` (a `UUID`). Use this UUID
   as the `address` field in all protocol messages. The server treats `address` as an
   opaque string — it does not assume MAC format (see PROTOCOL.md §scan_result).

2. **CBCentralManager must be created on the main thread** (or with a specified dispatch queue).
   Use `CBCentralManager(delegate:queue:)` with a background serial queue for callbacks.

3. **CCCD write for notifications.** Enable notifications by calling
   `peripheral.setNotifyValue(true, for: characteristic)` — CoreBluetooth handles the
   CCCD write internally. Do not write the CCCD descriptor manually.

4. **Scanning filter.** Use `CBCentralManager.scanForPeripherals(withServices:options:)`.
   If a name prefix filter is specified by the server, filter in `centralManager(_:didDiscover:)`
   by checking `peripheral.name?.hasPrefix(filter)`.

5. **App must stay in foreground** during BLE operations — background BLE requires
   `UIBackgroundModes: bluetooth-central` in Info.plist and is not needed for this tool.

### Suggested Architecture

```
ContentView (SwiftUI)
  └── BridgeViewModel (ObservableObject, @MainActor)
        ├── TcpClient       — NWConnection to desktop server; parses commands; sends events
        └── BleManager      — CBCentralManager + CBPeripheral delegate; emits events via AsyncStream
              └── Protocol  — Codable structs for messages; encode/decode helpers
```

### TcpClient — NWConnection example

```swift
import Network

class TcpClient {
    private var connection: NWConnection?
    private let host: NWEndpoint.Host
    private let port: NWEndpoint.Port

    init(host: String, port: UInt16) {
        self.host = NWEndpoint.Host(host)
        self.port = NWEndpoint.Port(rawValue: port)!
    }

    func connect() {
        connection = NWConnection(host: host, port: port, using: .tcp)
        connection?.stateUpdateHandler = { state in
            // handle .ready, .failed, .cancelled
        }
        connection?.start(queue: .global())
        receiveNextLine()
    }

    private func receiveNextLine() {
        // NWConnection does not have a built-in readline.
        // Receive data in chunks and buffer until \n is found.
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data { /* append to buffer, parse complete lines */ }
            if !isComplete && error == nil { self.receiveNextLine() }
        }
    }

    func send(_ message: String) {
        let data = (message + "\n").data(using: .utf8)!
        connection?.send(content: data, completion: .contentProcessed { _ in })
    }
}
```

### BleManager — CBCentralManager skeleton

```swift
import CoreBluetooth

class BleManager: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private var central:    CBCentralManager!
    private var peripheral: CBPeripheral?
    var onEvent: ((String) -> Void)?   // called with JSON event strings

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: DispatchQueue(label: "ble"))
    }

    func startScan(nameFilter: String?) {
        guard central.state == .poweredOn else { return }
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        // filter in centralManager(_:didDiscover:) by peripheral.name
    }

    // CBCentralManagerDelegate
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state != .poweredOn {
            onEvent?(buildError("ble_unavailable", "Bluetooth state: \(central.state.rawValue)"))
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let address = peripheral.identifier.uuidString
        let name    = peripheral.name
        onEvent?(buildScanResult(address: address, name: name, rssi: RSSI.intValue))
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        onEvent?(buildConnected(address: peripheral.identifier.uuidString))
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        onEvent?(buildDisconnected(address: peripheral.identifier.uuidString, code: error == nil ? 0 : -1))
    }

    // CBPeripheralDelegate — implement didDiscoverServices, didDiscoverCharacteristics,
    // didUpdateValueFor (notifications + reads), didWriteValueFor, etc.
    // Each callback maps to a protocol event builder function.
}
```

### Protocol helpers (Swift)

```swift
func buildScanResult(address: String, name: String?, rssi: Int) -> String {
    let nameJson = name.map { "\"\($0)\"" } ?? "null"
    return "{\"event\":\"scan_result\",\"address\":\"\(address)\",\"name\":\(nameJson),\"rssi\":\(rssi),\"ts\":\(nowMs())}"
}

// ... same pattern for all other event builders (see bt-bridge-agent-android/Protocol.kt for reference)

func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

extension Data {
    var hexString: String { map { String(format: "%02x", $0) }.joined() }
}
extension String {
    func hexToData() -> Data {
        let clean = replacingOccurrences(of: " ", with: "")
        var data  = Data()
        var i     = clean.startIndex
        while i < clean.endIndex {
            let j    = clean.index(i, offsetBy: 2)
            let byte = UInt8(clean[i..<j], radix: 16)!
            data.append(byte)
            i = j
        }
        return data
    }
}
```

---

## Related Repos

| Repo | Description |
|---|---|
| [bt-bridge-broker](https://github.com/ColdBoreBallistics/bt-bridge-broker) | Desktop TCP server + test scripts (authoritative protocol spec) |
| [bt-bridge-agent-android](https://github.com/ColdBoreBallistics/bt-bridge-agent-android) | Android implementation (reference for protocol message builders) |
