# BT Bridge iOS Agent — Full Parity Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the iOS BT Bridge agent as a full feature-equivalent of `bt-bridge-agent-android` — an Xcode app that connects outward to `bt-bridge-broker` over TCP, executes BLE operations via CoreBluetooth, and renders device notifications via the template runtime.

**Architecture:** Two-tier agent. An Xcode iOS app target with a Swift Package (`BTBridgeCore`) holding all testable logic (wire protocol, framing, template store + renderer) and the app target holding the platform layers (CoreBluetooth central, Network.framework TCP, SwiftUI). The pure-logic core is unit-tested with `swift test`; the platform layers are exercised manually on a physical device (CoreBluetooth has no Simulator BLE). A single `@MainActor` view model wires TCP ⇄ BLE and owns all shared state; BLE callbacks arrive on a dedicated serial queue and hop to the main actor for state mutation.

**Tech Stack:** Swift 6.3 (Swift 6 language mode, strict concurrency), Xcode 26.5, CoreBluetooth, Network.framework (`NWConnection`), SwiftUI, `Codable`/`JSONSerialization`, Swift Testing (`import Testing`) for the core package.

## Global Constraints

- **Wire protocol authority:** `bt-bridge-broker/PROTOCOL.md`. Every event/command field name, type, and semantics is copied from there. Field names are snake_case on the wire (`req_id`, `name_filter`, `device_template_id`, `variant_id`, `timeout_ms`, `cmd_byte_offset`).
- **Default agent TCP port:** `2653`. Default broker host seed: `192.168.1.1`.
- **Framing:** newline-delimited JSON, one object per line, terminated with a literal `\n` (NOT the platform separator). UTF-8 pinned explicitly on both directions.
- **Bytes:** lowercase hex, no `0x` prefix. On parse, strip spaces before pairing. On emit, `%02x` per byte, no separator.
- **UUIDs:** lowercase, hyphenated, full 128-bit form on the wire. CoreBluetooth returns 16-bit UUIDs as short uppercase (`"180F"`) and `uuidString` uppercase — every UUID MUST be expanded to 128-bit and `.lowercased()` before it goes on the wire.
- **Timestamps:** every event includes `ts` = `Int64(Date().timeIntervalSince1970 * 1000)`, Unix epoch milliseconds, encoded as a JSON number (not a string).
- **Number formatting (renderer):** `en_US_POSIX` locale always, `%.<precision>f`, default precision 2 — decimal separator is always `.` regardless of device locale.
- **Forward compatibility:** unknown `cmd` → `.unknown(rawLine)`, log a warning, never crash. Any parse failure on an inbound line downgrades to `.unknown`, never throws upward.
- **Version parity:** `MARKETING_VERSION = 0.9.0`, `CURRENT_PROJECT_VERSION = 1` (matches Android versionName 0.9.0 / versionCode 1).
- **Bundle id:** `com.coldboreballisticsllc.btbridge` (matches Android namespace; the app target).
- **Brand language:** ScopeDOPE is a "Ballistic Computer"; competing products are "calculators." (No user-facing copy in this app references either, but the rule stands for any added strings.)
- **Deliberate iOS deviations from Android (intentional, not parity bugs):**
  1. Capture and store `agent_id` from the `register` command (Android drops it).
  2. Send `hello` with `platform: "ios"` (Android sends `"android"`).
  3. Real backpressure: only dequeue the next TCP send after `.contentProcessed`.
  4. `setNotifyValue` replaces Android's manual CCCD `0x0100` write (iOS writes the CCCD automatically and auto-selects notify vs indicate).
  5. Real power-state gating via `centralManagerDidUpdateState`; `hello.ble_enabled` reflects actual `.poweredOn` state, not a hardcoded `true`.
  6. `Codable`/`JSONEncoder` auto-escapes all string fields (Android hand-interpolates and only escapes `message`).

---

## File Structure

**Swift Package `BTBridgeCore`** (at repo root, `Package.swift`) — all pure, testable logic. No CoreBluetooth, no Network.framework, no SwiftUI.

- `Sources/BTBridgeCore/Hex.swift` — hex⇄bytes, UUID expansion/lowercasing, `nowMs()`.
- `Sources/BTBridgeCore/Protocol.swift` — `BrokerCommand` enum (inbound) + `init(fromLine:)` parser; `AgentEvent` builders (outbound, returning JSON strings); supporting wire DTOs.
- `Sources/BTBridgeCore/LineFramer.swift` — inbound byte-accumulator → newline-split JSON lines.
- `Sources/BTBridgeCore/TemplateModels.swift` — `Codable` structs for display/device templates, `RenderedField`, `FieldWarning`, `RenderedFrame`, `TemplateRef`.
- `Sources/BTBridgeCore/ExprParser.swift` — recursive-descent arithmetic evaluator.
- `Sources/BTBridgeCore/TemplateRenderer.swift` — render raw bytes → `RenderedFrame` via a display template; `extractRaw`, `density_altitude` formula, `formatDouble`.
- `Sources/BTBridgeCore/TemplateStore.swift` — disk persistence + cache + path-traversal containment (takes a root `URL` injected, so it is testable without app sandbox).
- `Sources/BTBridgeCore/GattAnalyser.swift` — always-available raw hex-dump fallback renderer.
- `Tests/BTBridgeCoreTests/*` — one test file per source unit.

**Xcode app target `BTBridgeAgent`** (`BTBridgeAgent.xcodeproj`) — platform layers + UI. Depends on `BTBridgeCore` via a local package reference.

- `BTBridgeAgent/Info.plist` — `NSBluetoothAlwaysUsageDescription`, `NSLocalNetworkUsageDescription`.
- `BTBridgeAgent/BTBridgeAgentApp.swift` — `@main` SwiftUI app.
- `BTBridgeAgent/TcpClient.swift` — `NWConnection` TCP client (connect, receive loop via `LineFramer`, backpressured send).
- `BTBridgeAgent/BleCentral.swift` — `CBCentralManager`/`CBPeripheral` central; emits `AgentEvent` JSON strings via a callback.
- `BTBridgeAgent/AgentViewModel.swift` — `@MainActor ObservableObject`; wires TCP ⇄ BLE, owns `AppState`, handles every command, runs the template lifecycle.
- `BTBridgeAgent/Prefs.swift` — `UserDefaults` IP history.
- `BTBridgeAgent/Views/MainView.swift` + sub-views (`StatusRow`, `ScanPanel`, `TemplateDisplayPanel`, `QuestionStack`, `ServerPanel`, `EventLogView`).

**Note on task ordering:** Tasks 1–9 build and fully unit-test `BTBridgeCore` with `swift test` — no Xcode project needed, CI's `spm` path goes green. Task 10 creates the Xcode project. Tasks 11–15 add the platform layers + UI (compiled via `xcodebuild`, BLE verified manually on device). This ordering means the most valuable, most testable logic lands first and is independently reviewable before any Xcode scaffolding exists.

---

### Task 1: Swift package skeleton + Hex utilities

**Files:**
- Create: `Package.swift`
- Create: `Sources/BTBridgeCore/Hex.swift`
- Test: `Tests/BTBridgeCoreTests/HexTests.swift`

**Interfaces:**
- Consumes: nothing (first task).
- Produces:
  - `enum Hex` with: `static func toHex(_ bytes: [UInt8]) -> String`, `static func toBytes(_ hex: String) -> [UInt8]`, `static func expandUUID(_ s: String) -> String` (16-bit short → full 128-bit lowercase-hyphenated; already-128-bit → lowercased), `static func nowMs() -> Int64`.

- [ ] **Step 1: Write `Package.swift`**

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BTBridgeCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "BTBridgeCore", targets: ["BTBridgeCore"]),
    ],
    targets: [
        .target(name: "BTBridgeCore"),
        .testTarget(name: "BTBridgeCoreTests", dependencies: ["BTBridgeCore"]),
    ]
)
```

- [ ] **Step 2: Write the failing test**

```swift
import Testing
import Foundation
@testable import BTBridgeCore

struct HexTests {
    @Test func toHexLowercaseNoPrefix() {
        #expect(Hex.toHex([0x1a, 0x2b, 0x3c]) == "1a2b3c")
        #expect(Hex.toHex([0x00, 0xff]) == "00ff")
        #expect(Hex.toHex([]) == "")
    }

    @Test func toBytesStripsSpaces() {
        #expect(Hex.toBytes("57465053 4d000000") == [0x57, 0x46, 0x50, 0x53, 0x4d, 0x00, 0x00, 0x00])
        #expect(Hex.toBytes("1a2b3c") == [0x1a, 0x2b, 0x3c])
        #expect(Hex.toBytes("") == [])
    }

    @Test func expandUUIDShortToFullLowercase() {
        #expect(Hex.expandUUID("180F") == "0000180f-0000-1000-8000-00805f9b34fb")
        #expect(Hex.expandUUID("2A19") == "00002a19-0000-1000-8000-00805f9b34fb")
    }

    @Test func expandUUIDFullJustLowercases() {
        #expect(Hex.expandUUID("961F0005-D2D6-43E3-A417-3BB8217E0E01")
                == "961f0005-d2d6-43e3-a417-3bb8217e0e01")
    }

    @Test func nowMsIsMilliseconds() {
        let ms = Hex.nowMs()
        // Sanity: after 2020-01-01 (1577836800000) and before year 2100.
        #expect(ms > 1_577_836_800_000)
        #expect(ms < 4_102_444_800_000)
    }
}
```

- [ ] **Step 3: Run test to verify it fails**

Run: `swift test --filter HexTests`
Expected: FAIL (build error — `Hex` not defined).

- [ ] **Step 4: Implement `Hex.swift`**

```swift
import Foundation

/// Hex, UUID, and timestamp helpers shared across the wire protocol.
/// Mirrors the conventions in bt-bridge-broker/PROTOCOL.md (Transport table).
public enum Hex {
    /// Lowercase hex, no `0x` prefix, no separators.
    public static func toHex(_ bytes: [UInt8]) -> String {
        var s = ""
        s.reserveCapacity(bytes.count * 2)
        for b in bytes { s += String(format: "%02x", b) }
        return s
    }

    /// Parse lowercase/uppercase hex; spaces are stripped first (PROTOCOL.md
    /// formatting note). Odd trailing nibble is dropped. Non-hex pairs become 0.
    public static func toBytes(_ hex: String) -> [UInt8] {
        let cleaned = hex.replacingOccurrences(of: " ", with: "")
        let chars = Array(cleaned)
        var out: [UInt8] = []
        out.reserveCapacity(chars.count / 2)
        var i = 0
        while i + 1 < chars.count {
            let pair = String(chars[i]) + String(chars[i + 1])
            out.append(UInt8(pair, radix: 16) ?? 0)
            i += 2
        }
        return out
    }

    /// Expand a 16- or 32-bit short UUID to the full 128-bit Bluetooth-base
    /// form, lowercased. An already-128-bit UUID is just lowercased.
    /// CoreBluetooth returns short UUIDs as `"180F"` and uppercase strings.
    public static func expandUUID(_ s: String) -> String {
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        if trimmed.contains("-") {
            return trimmed.lowercased()
        }
        // Short form: left-pad to 8 hex chars, then splice into the base UUID.
        let padded = String(repeating: "0", count: max(0, 8 - trimmed.count)) + trimmed
        return "\(padded.lowercased())-0000-1000-8000-00805f9b34fb"
    }

    /// Unix epoch milliseconds.
    public static func nowMs() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }
}
```

- [ ] **Step 5: Run test to verify it passes**

Run: `swift test --filter HexTests`
Expected: PASS (5 tests).

- [ ] **Step 6: Commit**

```bash
git add Package.swift Sources/BTBridgeCore/Hex.swift Tests/BTBridgeCoreTests/HexTests.swift
git commit -m "feat(core): add hex/UUID/timestamp helpers + package skeleton"
```

---

### Task 2: Inbound command model + parser

**Files:**
- Create: `Sources/BTBridgeCore/Protocol.swift`
- Test: `Tests/BTBridgeCoreTests/CommandParseTests.swift`

**Interfaces:**
- Consumes: `Hex` (Task 1).
- Produces:
  - `struct ManifestEntry: Equatable { let id: String; let version: String }`
  - ```swift
    enum BrokerCommand: Equatable {
        case register(agentId: String)
        case scanStart(timeoutMs: Int, nameFilter: String?)
        case scanStop
        case connect(address: String)
        case disconnect(address: String)
        case discover(address: String)
        case subscribe(address: String, char: String)
        case unsubscribe(address: String, char: String)
        case read(address: String, char: String, reqId: String)
        case write(address: String, char: String, value: [UInt8], rsp: Bool, reqId: String)
        case ping
        case ask(reqId: String, question: String)
        case dismissAll
        case pushTemplates(manifest: [ManifestEntry])
        case templateData(id: String, version: String, content: String)
        case applyTemplate(address: String, deviceTemplateId: String, version: String, variantId: String?)
        case setView(address: String, view: String)
        case unknown(raw: String)
    }
    ```
  - `extension BrokerCommand { init(fromLine line: String) }` — never throws; any failure → `.unknown(raw: line)`.

- [ ] **Step 1: Write the failing test**

```swift
import Testing
import Foundation
@testable import BTBridgeCore

struct CommandParseTests {
    @Test func registerCapturesAgentId() {
        let c = BrokerCommand(fromLine: #"{"cmd":"register","agent_id":"agent-001"}"#)
        #expect(c == .register(agentId: "agent-001"))
    }

    @Test func scanStartDefaultsTimeoutAndNullFilter() {
        let c = BrokerCommand(fromLine: #"{"cmd":"scan_start"}"#)
        #expect(c == .scanStart(timeoutMs: 10000, nameFilter: nil))
    }

    @Test func scanStartReadsFields() {
        let c = BrokerCommand(fromLine: #"{"cmd":"scan_start","timeout_ms":15000,"name_filter":"WF-"}"#)
        #expect(c == .scanStart(timeoutMs: 15000, nameFilter: "WF-"))
    }

    @Test func writeDecodesHexAndDefaultsRspTrue() {
        let c = BrokerCommand(fromLine:
            #"{"cmd":"write","address":"A","char":"C","value":"55aa01","req_id":"r1"}"#)
        #expect(c == .write(address: "A", char: "C", value: [0x55, 0xaa, 0x01], rsp: true, reqId: "r1"))
    }

    @Test func writeRspFalse() {
        let c = BrokerCommand(fromLine:
            #"{"cmd":"write","address":"A","char":"C","value":"ff","rsp":false,"req_id":"r2"}"#)
        #expect(c == .write(address: "A", char: "C", value: [0xff], rsp: false, reqId: "r2"))
    }

    @Test func applyTemplateNullVariantWhenAbsent() {
        let c = BrokerCommand(fromLine:
            #"{"cmd":"apply_template","address":"A","device_template_id":"d","version":"1.0.0"}"#)
        #expect(c == .applyTemplate(address: "A", deviceTemplateId: "d", version: "1.0.0", variantId: nil))
    }

    @Test func applyTemplateEmptyVariantBecomesNil() {
        let c = BrokerCommand(fromLine:
            #"{"cmd":"apply_template","address":"A","device_template_id":"d","version":"1.0.0","variant_id":""}"#)
        #expect(c == .applyTemplate(address: "A", deviceTemplateId: "d", version: "1.0.0", variantId: nil))
    }

    @Test func pushTemplatesManifest() {
        let c = BrokerCommand(fromLine:
            #"{"cmd":"push_templates","manifest":[{"id":"a","version":"1.0.0"},{"id":"b","version":"2.0.0"}]}"#)
        #expect(c == .pushTemplates(manifest: [
            ManifestEntry(id: "a", version: "1.0.0"),
            ManifestEntry(id: "b", version: "2.0.0"),
        ]))
    }

    @Test func templateDataContentReserializedToString() {
        let c = BrokerCommand(fromLine:
            #"{"cmd":"template_data","id":"a","version":"1.0.0","content":{"type":"display","id":"a"}}"#)
        guard case let .templateData(id, version, content) = c else {
            Issue.record("not templateData"); return
        }
        #expect(id == "a")
        #expect(version == "1.0.0")
        // content holds serialized JSON of the object
        #expect(content.contains("\"type\""))
        #expect(content.contains("display"))
    }

    @Test func unknownCommandFallsThrough() {
        let line = #"{"cmd":"nonsense","x":1}"#
        #expect(BrokerCommand(fromLine: line) == .unknown(raw: line))
    }

    @Test func missingRequiredFieldDowngradesToUnknown() {
        // connect requires address; absent → unknown, never crash
        let line = #"{"cmd":"connect"}"#
        #expect(BrokerCommand(fromLine: line) == .unknown(raw: line))
    }

    @Test func malformedJsonDowngradesToUnknown() {
        let line = "this is not json"
        #expect(BrokerCommand(fromLine: line) == .unknown(raw: line))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter CommandParseTests`
Expected: FAIL (build error — `BrokerCommand` not defined).

- [ ] **Step 3: Implement the command half of `Protocol.swift`**

```swift
import Foundation

public struct ManifestEntry: Equatable, Sendable {
    public let id: String
    public let version: String
    public init(id: String, version: String) { self.id = id; self.version = version }
}

/// Broker → Agent commands. Mirrors PROTOCOL.md "Commands" + "Template Protocol".
/// Parsing is a manual switch on the `cmd` string (Swift Codable can't
/// discriminate on a key value). Any failure downgrades to `.unknown`.
public enum BrokerCommand: Equatable, Sendable {
    case register(agentId: String)
    case scanStart(timeoutMs: Int, nameFilter: String?)
    case scanStop
    case connect(address: String)
    case disconnect(address: String)
    case discover(address: String)
    case subscribe(address: String, char: String)
    case unsubscribe(address: String, char: String)
    case read(address: String, char: String, reqId: String)
    case write(address: String, char: String, value: [UInt8], rsp: Bool, reqId: String)
    case ping
    case ask(reqId: String, question: String)
    case dismissAll
    case pushTemplates(manifest: [ManifestEntry])
    case templateData(id: String, version: String, content: String)
    case applyTemplate(address: String, deviceTemplateId: String, version: String, variantId: String?)
    case setView(address: String, view: String)
    case unknown(raw: String)
}

extension BrokerCommand {
    public init(fromLine line: String) {
        guard
            let data = line.data(using: .utf8),
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let cmd = obj["cmd"] as? String
        else {
            self = .unknown(raw: line); return
        }

        // Helpers that coerce loosely (broker may send numbers or strings).
        func str(_ k: String) -> String? {
            if let s = obj[k] as? String { return s }
            if let n = obj[k] as? NSNumber { return n.stringValue }
            return nil
        }
        func reqStr(_ k: String) -> String? { obj[k] as? String }

        switch cmd {
        case "register":
            guard let id = str("agent_id") else { self = .unknown(raw: line); return }
            self = .register(agentId: id)

        case "scan_start":
            let timeout = (obj["timeout_ms"] as? NSNumber)?.intValue ?? 10000
            self = .scanStart(timeoutMs: timeout, nameFilter: obj["name_filter"] as? String)

        case "scan_stop":
            self = .scanStop

        case "connect":
            guard let a = str("address") else { self = .unknown(raw: line); return }
            self = .connect(address: a)

        case "disconnect":
            guard let a = str("address") else { self = .unknown(raw: line); return }
            self = .disconnect(address: a)

        case "discover":
            guard let a = str("address") else { self = .unknown(raw: line); return }
            self = .discover(address: a)

        case "subscribe":
            guard let a = str("address"), let c = str("char") else { self = .unknown(raw: line); return }
            self = .subscribe(address: a, char: c)

        case "unsubscribe":
            guard let a = str("address"), let c = str("char") else { self = .unknown(raw: line); return }
            self = .unsubscribe(address: a, char: c)

        case "read":
            guard let a = str("address"), let c = str("char"), let r = reqStr("req_id") else {
                self = .unknown(raw: line); return
            }
            self = .read(address: a, char: c, reqId: r)

        case "write":
            guard let a = str("address"), let c = str("char"),
                  let v = str("value"), let r = reqStr("req_id") else {
                self = .unknown(raw: line); return
            }
            let rsp = (obj["rsp"] as? Bool) ?? true
            self = .write(address: a, char: c, value: Hex.toBytes(v), rsp: rsp, reqId: r)

        case "ping":
            self = .ping

        case "ask":
            guard let r = reqStr("req_id"), let q = reqStr("question") else {
                self = .unknown(raw: line); return
            }
            self = .ask(reqId: r, question: q)

        case "dismiss_all":
            self = .dismissAll

        case "push_templates":
            let arr = obj["manifest"] as? [[String: Any]] ?? []
            let entries = arr.map {
                ManifestEntry(id: ($0["id"] as? String) ?? "",
                              version: ($0["version"] as? String) ?? "")
            }
            self = .pushTemplates(manifest: entries)

        case "template_data":
            let id = (obj["id"] as? String) ?? ""
            let version = (obj["version"] as? String) ?? ""
            let content: String
            if let contentObj = obj["content"],
               let d = try? JSONSerialization.data(withJSONObject: contentObj),
               let s = String(data: d, encoding: .utf8) {
                content = s
            } else if let s = obj["content"] as? String {
                content = s
            } else {
                content = ""
            }
            self = .templateData(id: id, version: version, content: content)

        case "apply_template":
            let address = (obj["address"] as? String) ?? ""
            let dtid = (obj["device_template_id"] as? String) ?? ""
            let version = (obj["version"] as? String) ?? ""
            let rawVariant = obj["variant_id"] as? String
            let variant = (rawVariant?.isEmpty == false) ? rawVariant : nil
            self = .applyTemplate(address: address, deviceTemplateId: dtid, version: version, variantId: variant)

        case "set_view":
            let address = (obj["address"] as? String) ?? ""
            let view = (obj["view"] as? String) ?? ""
            self = .setView(address: address, view: view)

        default:
            self = .unknown(raw: line)
        }
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `swift test --filter CommandParseTests`
Expected: PASS (12 tests).

- [ ] **Step 5: Commit**

```bash
git add Sources/BTBridgeCore/Protocol.swift Tests/BTBridgeCoreTests/CommandParseTests.swift
git commit -m "feat(core): add broker command model + lenient line parser"
```

---

### Task 3: Outbound event builders

**Files:**
- Modify: `Sources/BTBridgeCore/Protocol.swift` (append the event builders + DTOs)
- Test: `Tests/BTBridgeCoreTests/EventBuildTests.swift`

**Interfaces:**
- Consumes: `Hex` (Task 1).
- Produces an `enum AgentEvent` namespace of static builders that each return a single-line JSON `String` with a trailing-free body (the framer adds `\n`). All include `ts`. Signatures:
  - `static func scanResult(address: String, name: String?, rssi: Int) -> String`
  - `static func connected(address: String) -> String`
  - `static func disconnected(address: String, code: Int) -> String`
  - `static func servicesDiscovered(address: String, name: String?, services: [ServiceDescriptor]) -> String`
  - `static func notification(address: String, char: String, value: [UInt8]) -> String`
  - `static func readResult(address: String, char: String, value: [UInt8], status: Int, reqId: String) -> String`
  - `static func writeResult(address: String, char: String, status: Int, reqId: String) -> String`
  - `static func error(code: String, message: String) -> String`
  - `static func pong() -> String`
  - `static func log(level: String, message: String) -> String`
  - `static func answer(reqId: String, value: Bool) -> String`
  - `static func dismiss(reqId: String) -> String`
  - `static func templateRequest(ids: [ManifestEntry]) -> String`
  - `static func templateApplied(address: String, deviceTemplateId: String, version: String, variantId: String?) -> String`
  - `static func viewChanged(address: String, view: String) -> String`
  - `static func hello(platform: String, capabilities: [String], bleEnabled: Bool) -> String`
  - DTOs: `struct CharDescriptor: Encodable { let uuid: String; let props: [String] }`, `struct ServiceDescriptor: Encodable { let uuid: String; let chars: [CharDescriptor] }`.

- [ ] **Step 1: Write the failing test**

```swift
import Testing
import Foundation
@testable import BTBridgeCore

struct EventBuildTests {
    /// Parse a builder's output back to a dictionary for field assertions.
    private func obj(_ json: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
    }

    @Test func helloHasIosPlatform() {
        let o = obj(AgentEvent.hello(platform: "ios",
                                     capabilities: ["push_templates", "apply_template", "set_view"],
                                     bleEnabled: true))
        #expect(o["event"] as? String == "hello")
        #expect(o["platform"] as? String == "ios")
        #expect(o["ble_enabled"] as? Bool == true)
        #expect((o["capabilities"] as? [String])?.contains("set_view") == true)
        #expect(o["ts"] is NSNumber)
    }

    @Test func notificationValueIsLowercaseHex() {
        let o = obj(AgentEvent.notification(address: "A", char: "c",
                                            value: [0x57, 0x46, 0x50, 0x53]))
        #expect(o["event"] as? String == "notification")
        #expect(o["value"] as? String == "57465053")
        #expect(o["char"] as? String == "c")
    }

    @Test func readResultEchoesReqId() {
        let o = obj(AgentEvent.readResult(address: "A", char: "c",
                                          value: [0x5a], status: 0, reqId: "abc"))
        #expect(o["value"] as? String == "5a")
        #expect(o["status"] as? NSNumber == 0)
        #expect(o["req_id"] as? String == "abc")
    }

    @Test func templateAppliedEmitsExplicitNullVariant() {
        // NSNull round-trips as a present `variant_id` key with null value.
        let json = AgentEvent.templateApplied(address: "A", deviceTemplateId: "d",
                                               version: "1.0.0", variantId: nil)
        #expect(json.contains("\"variant_id\":null"))
        let o = obj(json)
        #expect(o["variant_id"] is NSNull)
    }

    @Test func templateAppliedVariantString() {
        let o = obj(AgentEvent.templateApplied(address: "A", deviceTemplateId: "d",
                                               version: "1.0.0", variantId: "b1"))
        #expect(o["variant_id"] as? String == "b1")
    }

    @Test func servicesDiscoveredNestsCharsAndProps() {
        let svc = ServiceDescriptor(uuid: "0000180f-0000-1000-8000-00805f9b34fb",
            chars: [CharDescriptor(uuid: "00002a19-0000-1000-8000-00805f9b34fb",
                                   props: ["read", "notify"])])
        let o = obj(AgentEvent.servicesDiscovered(address: "A", name: "WF-1", services: [svc]))
        #expect(o["event"] as? String == "services_discovered")
        #expect(o["name"] as? String == "WF-1")
        let services = o["services"] as? [[String: Any]]
        #expect(services?.count == 1)
        let chars = services?.first?["chars"] as? [[String: Any]]
        #expect((chars?.first?["props"] as? [String])?.contains("notify") == true)
    }

    @Test func servicesDiscoveredOmitsNameWhenNil() {
        let o = obj(AgentEvent.servicesDiscovered(address: "A", name: nil, services: []))
        #expect(o["name"] == nil)
    }

    @Test func errorMessageEscapedByEncoder() {
        // A message containing a quote must produce valid JSON (Codable escapes it).
        let json = AgentEvent.error(code: "gatt_error", message: "bad \"thing\" happened")
        let o = obj(json)
        #expect(o["code"] as? String == "gatt_error")
        #expect(o["message"] as? String == "bad \"thing\" happened")
    }

    @Test func disconnectedCarriesCode() {
        let o = obj(AgentEvent.disconnected(address: "A", code: 19))
        #expect(o["code"] as? NSNumber == 19)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter EventBuildTests`
Expected: FAIL (build error — `AgentEvent` not defined).

- [ ] **Step 3: Append event builders to `Protocol.swift`**

```swift
// MARK: - Outbound events (Agent → Broker)

public struct CharDescriptor: Encodable, Sendable {
    public let uuid: String
    public let props: [String]
    public init(uuid: String, props: [String]) { self.uuid = uuid; self.props = props }
}

public struct ServiceDescriptor: Encodable, Sendable {
    public let uuid: String
    public let chars: [CharDescriptor]
    public init(uuid: String, chars: [CharDescriptor]) { self.uuid = uuid; self.chars = chars }
}

/// Builds Agent → Broker event JSON. Each function returns a single-line JSON
/// string WITHOUT a trailing newline (the TCP framer appends `\n`). Built via
/// JSONSerialization so all string fields are auto-escaped and `ts` is a number.
public enum AgentEvent {
    private static func serialize(_ dict: [String: Any]) -> String {
        // sortedKeys is irrelevant to the broker (it parses by key) but makes
        // output deterministic for tests.
        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
              let s = String(data: data, encoding: .utf8) else {
            return #"{"event":"error","code":"serialize_failed","message":"","ts":0}"#
        }
        return s
    }

    public static func scanResult(address: String, name: String?, rssi: Int) -> String {
        serialize(["event": "scan_result", "address": address,
                   "name": name as Any? ?? NSNull(), "rssi": rssi, "ts": Hex.nowMs()])
    }

    public static func connected(address: String) -> String {
        serialize(["event": "connected", "address": address, "ts": Hex.nowMs()])
    }

    public static func disconnected(address: String, code: Int) -> String {
        serialize(["event": "disconnected", "address": address, "code": code, "ts": Hex.nowMs()])
    }

    public static func servicesDiscovered(address: String, name: String?,
                                          services: [ServiceDescriptor]) -> String {
        var dict: [String: Any] = [
            "event": "services_discovered",
            "address": address,
            "services": services.map { svc in
                ["uuid": svc.uuid, "chars": svc.chars.map { ["uuid": $0.uuid, "props": $0.props] }]
            },
            "ts": Hex.nowMs(),
        ]
        if let name { dict["name"] = name }
        return serialize(dict)
    }

    public static func notification(address: String, char: String, value: [UInt8]) -> String {
        serialize(["event": "notification", "address": address, "char": char,
                   "value": Hex.toHex(value), "ts": Hex.nowMs()])
    }

    public static func readResult(address: String, char: String, value: [UInt8],
                                  status: Int, reqId: String) -> String {
        serialize(["event": "read_result", "address": address, "char": char,
                   "value": Hex.toHex(value), "status": status, "req_id": reqId, "ts": Hex.nowMs()])
    }

    public static func writeResult(address: String, char: String, status: Int, reqId: String) -> String {
        serialize(["event": "write_result", "address": address, "char": char,
                   "status": status, "req_id": reqId, "ts": Hex.nowMs()])
    }

    public static func error(code: String, message: String) -> String {
        serialize(["event": "error", "code": code, "message": message, "ts": Hex.nowMs()])
    }

    public static func pong() -> String {
        serialize(["event": "pong", "ts": Hex.nowMs()])
    }

    public static func log(level: String, message: String) -> String {
        serialize(["event": "log", "level": level, "message": message, "ts": Hex.nowMs()])
    }

    public static func answer(reqId: String, value: Bool) -> String {
        serialize(["event": "answer", "req_id": reqId, "value": value, "ts": Hex.nowMs()])
    }

    public static func dismiss(reqId: String) -> String {
        serialize(["event": "dismiss", "req_id": reqId, "ts": Hex.nowMs()])
    }

    public static func templateRequest(ids: [ManifestEntry]) -> String {
        serialize(["event": "template_request",
                   "ids": ids.map { ["id": $0.id, "version": $0.version] },
                   "ts": Hex.nowMs()])
    }

    public static func templateApplied(address: String, deviceTemplateId: String,
                                       version: String, variantId: String?) -> String {
        serialize(["event": "template_applied", "address": address,
                   "device_template_id": deviceTemplateId, "version": version,
                   "variant_id": variantId as Any? ?? NSNull(), "ts": Hex.nowMs()])
    }

    public static func viewChanged(address: String, view: String) -> String {
        serialize(["event": "view_changed", "address": address, "view": view, "ts": Hex.nowMs()])
    }

    public static func hello(platform: String, capabilities: [String], bleEnabled: Bool) -> String {
        serialize(["event": "hello", "platform": platform, "capabilities": capabilities,
                   "ble_enabled": bleEnabled, "ts": Hex.nowMs()])
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `swift test --filter EventBuildTests`
Expected: PASS (9 tests).

- [ ] **Step 5: Commit**

```bash
git add Sources/BTBridgeCore/Protocol.swift Tests/BTBridgeCoreTests/EventBuildTests.swift
git commit -m "feat(core): add agent event builders"
```

---

### Task 4: Line framer

**Files:**
- Create: `Sources/BTBridgeCore/LineFramer.swift`
- Test: `Tests/BTBridgeCoreTests/LineFramerTests.swift`

**Interfaces:**
- Consumes: nothing.
- Produces:
  - `struct LineFramer` with `mutating func append(_ data: Data) -> [String]` — accumulates bytes, returns each complete UTF-8 line (terminator stripped, trailing `\r` trimmed to match Android's `BufferedReader.readLine()` CR/LF tolerance). Empty lines are skipped. Internal buffer retains the partial trailing line.

- [ ] **Step 1: Write the failing test**

```swift
import Testing
import Foundation
@testable import BTBridgeCore

struct LineFramerTests {
    @Test func splitsOnNewline() {
        var f = LineFramer()
        let out = f.append(Data(#"{"a":1}"# .utf8) + Data("\n".utf8))
        #expect(out == [#"{"a":1}"#])
    }

    @Test func buffersPartialLine() {
        var f = LineFramer()
        #expect(f.append(Data(#"{"a"#.utf8)) == [])
        #expect(f.append(Data(#":1}"#.utf8) + Data("\n".utf8)) == [#"{"a":1}"#])
    }

    @Test func multipleLinesInOneChunk() {
        var f = LineFramer()
        let out = f.append(Data("one\ntwo\nthree\n".utf8))
        #expect(out == ["one", "two", "three"])
    }

    @Test func stripsTrailingCarriageReturn() {
        var f = LineFramer()
        let out = f.append(Data("hello\r\nworld\r\n".utf8))
        #expect(out == ["hello", "world"])
    }

    @Test func skipsEmptyLines() {
        var f = LineFramer()
        let out = f.append(Data("a\n\n\nb\n".utf8))
        #expect(out == ["a", "b"])
    }

    @Test func partialLineWithoutNewlineYieldsNothing() {
        var f = LineFramer()
        #expect(f.append(Data("partial".utf8)) == [])
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter LineFramerTests`
Expected: FAIL (build error — `LineFramer` not defined).

- [ ] **Step 3: Implement `LineFramer.swift`**

```swift
import Foundation

/// Accumulates inbound TCP bytes and splits them into newline-delimited
/// UTF-8 JSON lines. Mirrors Android's `BufferedReader.readLine()`: strips the
/// `\n` terminator and a trailing `\r`, and never returns an empty line.
public struct LineFramer {
    private var buffer = Data()

    public init() {}

    public mutating func append(_ data: Data) -> [String] {
        buffer.append(data)
        var lines: [String] = []
        let newline = UInt8(0x0a)

        while let idx = buffer.firstIndex(of: newline) {
            var lineData = buffer.subdata(in: buffer.startIndex..<idx)
            // Trim a trailing CR.
            if lineData.last == 0x0d { lineData.removeLast() }
            // Advance the buffer past the newline.
            buffer.removeSubrange(buffer.startIndex...idx)
            if lineData.isEmpty { continue }
            if let s = String(data: lineData, encoding: .utf8), !s.isEmpty {
                lines.append(s)
            }
        }
        return lines
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `swift test --filter LineFramerTests`
Expected: PASS (6 tests).

- [ ] **Step 5: Commit**

```bash
git add Sources/BTBridgeCore/LineFramer.swift Tests/BTBridgeCoreTests/LineFramerTests.swift
git commit -m "feat(core): add newline-delimited JSON line framer"
```

---

### Task 5: Template models + ExprParser

**Files:**
- Create: `Sources/BTBridgeCore/TemplateModels.swift`
- Create: `Sources/BTBridgeCore/ExprParser.swift`
- Test: `Tests/BTBridgeCoreTests/ExprParserTests.swift`

**Interfaces:**
- Consumes: nothing.
- Produces:
  - In `TemplateModels.swift`:
    - `struct RenderedField: Equatable, Sendable { public let id: String; public let label: String; public let value: String; public let unit: String; public let display: Bool }`
    - `struct FieldWarning: Equatable, Sendable { public let fieldId: String; public let message: String }`
    - `struct RenderedFrame: Equatable, Sendable { public let charUuid: String; public let view: String; public let fields: [RenderedField]; public let warnings: [FieldWarning] }`
    - `struct TemplateRef: Equatable, Sendable { public let id: String; public let version: String }`
  - In `ExprParser.swift`:
    - `func evalExpr(_ expr: String, _ context: [String: Double]) -> Double` — recursive-descent evaluator, total (never throws): div-by-zero → 0, unknown identifier → 0, unknown char → consumed as 0. Grammar: `expr := term (('+'|'-') term)*`, `term := unary (('*'|'/') unary)*`, `unary := '-' unary | '+' unary | primary`, `primary := number | identifier | '(' expr ')'`. Numbers support scientific notation. Identifiers are `[A-Za-z0-9_]+`, resolved at token level.

- [ ] **Step 1: Write the failing test**

```swift
import Testing
@testable import BTBridgeCore

struct ExprParserTests {
    @Test func precedenceAndAssociativity() {
        #expect(evalExpr("2 + 3 * 4", [:]) == 14.0)
        #expect(evalExpr("10 - 2 - 3", [:]) == 5.0)        // left assoc
        #expect(evalExpr("(2 + 3) * 4", [:]) == 20.0)
    }

    @Test func identifierResolution() {
        #expect(evalExpr("temp_c * 9 / 5 + 32", ["temp_c": 20.0]) == 68.0)
    }

    @Test func tokenLevelIdentifierNoBleed() {
        // temp_c must not match inside temp_c_hidden
        #expect(evalExpr("temp_c", ["temp_c": 5.0, "temp_c_hidden": 99.0]) == 5.0)
    }

    @Test func unaryMinus() {
        #expect(evalExpr("-5 + 3", [:]) == -2.0)
        #expect(evalExpr("-(2 + 3)", [:]) == -5.0)
    }

    @Test func divByZeroIsZero() {
        #expect(evalExpr("5 / 0", [:]) == 0.0)
    }

    @Test func unknownIdentifierIsZero() {
        #expect(evalExpr("missing + 7", [:]) == 7.0)
    }

    @Test func scientificNotation() {
        #expect(evalExpr("1.5e2", [:]) == 150.0)
    }

    @Test func emptyExpressionIsZero() {
        #expect(evalExpr("", [:]) == 0.0)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter ExprParserTests`
Expected: FAIL (build error — `evalExpr` not defined).

- [ ] **Step 3: Implement `TemplateModels.swift`**

```swift
import Foundation

public struct RenderedField: Equatable, Sendable {
    public let id: String
    public let label: String
    public let value: String
    public let unit: String
    public let display: Bool
    public init(id: String, label: String, value: String, unit: String = "", display: Bool = true) {
        self.id = id; self.label = label; self.value = value; self.unit = unit; self.display = display
    }
}

public struct FieldWarning: Equatable, Sendable {
    public let fieldId: String
    public let message: String
    public init(fieldId: String, message: String) { self.fieldId = fieldId; self.message = message }
}

public struct RenderedFrame: Equatable, Sendable {
    public let charUuid: String
    public let view: String
    public let fields: [RenderedField]
    public let warnings: [FieldWarning]
    public init(charUuid: String, view: String, fields: [RenderedField], warnings: [FieldWarning]) {
        self.charUuid = charUuid; self.view = view; self.fields = fields; self.warnings = warnings
    }
}

public struct TemplateRef: Equatable, Sendable {
    public let id: String
    public let version: String
    public init(id: String, version: String) { self.id = id; self.version = version }
}
```

- [ ] **Step 4: Implement `ExprParser.swift`**

```swift
import Foundation

/// Evaluate an arithmetic expression over a variable context. Total function:
/// never throws — div-by-zero → 0, unknown identifier → 0, unknown char → 0.
/// Grammar (recursive descent, left-associative + and *):
///   expr    := term (('+' | '-') term)*
///   term    := unary (('*' | '/') unary)*
///   unary   := '-' unary | '+' unary | primary
///   primary := number | identifier | '(' expr ')'
public func evalExpr(_ expr: String, _ context: [String: Double]) -> Double {
    var parser = ExprParser(expr, context)
    return parser.parse()
}

private struct ExprParser {
    private let chars: [Character]
    private var pos = 0
    private let context: [String: Double]

    init(_ s: String, _ context: [String: Double]) {
        self.chars = Array(s)
        self.context = context
    }

    mutating func parse() -> Double { parseExpr() }

    private func peek() -> Character? {
        var i = pos
        while i < chars.count, chars[i] == " " || chars[i] == "\t" { i += 1 }
        return i < chars.count ? chars[i] : nil
    }

    private mutating func advanceToNonSpace() {
        while pos < chars.count, chars[pos] == " " || chars[pos] == "\t" { pos += 1 }
    }

    private mutating func consume() -> Character? {
        advanceToNonSpace()
        guard pos < chars.count else { return nil }
        let c = chars[pos]; pos += 1; return c
    }

    private mutating func parseExpr() -> Double {
        var value = parseTerm()
        while let op = peek(), op == "+" || op == "-" {
            _ = consume()
            let rhs = parseTerm()
            value = (op == "+") ? value + rhs : value - rhs
        }
        return value
    }

    private mutating func parseTerm() -> Double {
        var value = parseUnary()
        while let op = peek(), op == "*" || op == "/" {
            _ = consume()
            let rhs = parseUnary()
            if op == "*" {
                value *= rhs
            } else {
                value = (rhs == 0) ? 0 : value / rhs   // div-by-zero → 0
            }
        }
        return value
    }

    private mutating func parseUnary() -> Double {
        if let c = peek(), c == "-" { _ = consume(); return -parseUnary() }
        if let c = peek(), c == "+" { _ = consume(); return parseUnary() }
        return parsePrimary()
    }

    private mutating func parsePrimary() -> Double {
        guard let c = peek() else { return 0 }
        if c == "(" {
            _ = consume()
            let v = parseExpr()
            if peek() == ")" { _ = consume() }
            return v
        }
        if c.isNumber || c == "." { return parseNumber() }
        if c.isLetter || c == "_" { return parseIdentifier() }
        // Unknown char: consume it and treat as 0 to stay total.
        _ = consume()
        return 0
    }

    private mutating func parseNumber() -> Double {
        advanceToNonSpace()
        var s = ""
        while pos < chars.count {
            let c = chars[pos]
            if c.isNumber || c == "." {
                s.append(c); pos += 1
            } else if c == "e" || c == "E" {
                s.append(c); pos += 1
                if pos < chars.count, chars[pos] == "+" || chars[pos] == "-" {
                    s.append(chars[pos]); pos += 1
                }
            } else { break }
        }
        return Double(s) ?? 0
    }

    private mutating func parseIdentifier() -> Double {
        advanceToNonSpace()
        var s = ""
        while pos < chars.count {
            let c = chars[pos]
            if c.isLetter || c.isNumber || c == "_" { s.append(c); pos += 1 } else { break }
        }
        return context[s] ?? 0
    }
}
```

- [ ] **Step 5: Run test to verify it passes**

Run: `swift test --filter ExprParserTests`
Expected: PASS (8 tests).

- [ ] **Step 6: Commit**

```bash
git add Sources/BTBridgeCore/TemplateModels.swift Sources/BTBridgeCore/ExprParser.swift Tests/BTBridgeCoreTests/ExprParserTests.swift
git commit -m "feat(core): add template models + recursive-descent expr parser"
```

---

### Task 6: GattAnalyser fallback renderer

**Files:**
- Create: `Sources/BTBridgeCore/GattAnalyser.swift`
- Test: `Tests/BTBridgeCoreTests/GattAnalyserTests.swift`

**Interfaces:**
- Consumes: `RenderedFrame`, `RenderedField`, `Hex` (Tasks 1, 5).
- Produces: `enum GattAnalyser { static func render(charUuid: String, bytes: [UInt8]) -> RenderedFrame }` — a `hex_dump` field (full lowercase hex) plus one `byte_<i>` field per byte (`0x%02X` value), view `"raw"`, no warnings. Always succeeds.

- [ ] **Step 1: Write the failing test**

```swift
import Testing
@testable import BTBridgeCore

struct GattAnalyserTests {
    @Test func producesHexDumpAndPerByteFields() {
        let frame = GattAnalyser.render(charUuid: "c", bytes: [0x57, 0x46])
        #expect(frame.view == "raw")
        #expect(frame.warnings.isEmpty)
        // hex_dump + 2 byte fields
        #expect(frame.fields.count == 3)
        #expect(frame.fields[0].id == "hex_dump")
        #expect(frame.fields[0].value == "5746")
        #expect(frame.fields[1].id == "byte_0")
        #expect(frame.fields[1].value == "0x57")
        #expect(frame.fields[2].id == "byte_1")
        #expect(frame.fields[2].value == "0x46")
    }

    @Test func emptyBytesGivesJustHexDump() {
        let frame = GattAnalyser.render(charUuid: "c", bytes: [])
        #expect(frame.fields.count == 1)
        #expect(frame.fields[0].value == "")
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter GattAnalyserTests`
Expected: FAIL (build error — `GattAnalyser` not defined).

- [ ] **Step 3: Implement `GattAnalyser.swift`**

```swift
import Foundation

/// Always-available raw fallback renderer. Used whenever no template renderer
/// is active or no notification matches a template. Cannot be overwritten by
/// any template.
public enum GattAnalyser {
    public static func render(charUuid: String, bytes: [UInt8]) -> RenderedFrame {
        var fields: [RenderedField] = [
            RenderedField(id: "hex_dump", label: "Hex", value: Hex.toHex(bytes), unit: "", display: true)
        ]
        for (i, b) in bytes.enumerated() {
            fields.append(RenderedField(id: "byte_\(i)", label: "Byte \(i)",
                                        value: String(format: "0x%02X", b), unit: "", display: true))
        }
        return RenderedFrame(charUuid: charUuid, view: "raw", fields: fields, warnings: [])
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `swift test --filter GattAnalyserTests`
Expected: PASS (2 tests).

- [ ] **Step 5: Commit**

```bash
git add Sources/BTBridgeCore/GattAnalyser.swift Tests/BTBridgeCoreTests/GattAnalyserTests.swift
git commit -m "feat(core): add GattAnalyser raw hex fallback renderer"
```

---

### Task 7: Template renderer

**Files:**
- Create: `Sources/BTBridgeCore/TemplateRenderer.swift`
- Test: `Tests/BTBridgeCoreTests/TemplateRendererTests.swift`

**Interfaces:**
- Consumes: `RenderedFrame`, `RenderedField`, `FieldWarning`, `evalExpr`, `Hex` (Tasks 1, 5).
- Produces:
  - `struct TemplateRenderer { init(_ template: [String: Any]); func render(charUuid: String, bytes: [UInt8], view: String) -> RenderedFrame? }` — holds one parsed display template (as `[String: Any]` from `JSONSerialization`, matching Android's dynamic access). Returns nil if no notification matches the char (caller falls back to GattAnalyser).
  - `func availableViews(_ template: [String: Any]) -> [String]` — views from the first notification (default `["raw"]`).
  - `func defaultView(_ deviceTemplate: [String: Any]) -> String` — `default_view` or `"raw"`.

**Renderer algorithm (exact):**
- `render`: iterate `notifications`; skip empty `char`; match by `charUuid.hasPrefix(notifChar)` case-insensitive; if a `match` block exists check `bytes[cmd_byte_offset] & 0xFF == parseHex(cmd_byte_value)`; resolve `views[view] ?? views["raw"]` else continue; render that view's `fields`.
- Two-pass `renderView`: **Pass 1** for every non-`expr`/non-`formula` field, `extractRaw` → `parsedValues[id] = raw`; `exprValues[id] = (type == "scale_offset") ? raw*scale + offset_value : raw`. **Pass 2** render each field by type.
- `extractRaw` width derives from `encoding` (uint8/int8→1, uint16/int16→2, uint32/int32/float32→4, bytes/utf8→declared `length`). Bounds guard `offset < 0 || offset+width > size → return 0`. Endianness/signedness hand-rolled with `& 0xFF` masks and sign thresholds (`0x8000`/`0x10000`, `0x80000000`/`0x100000000`); `float32` via `Float(bitPattern:)`.
- `formatDouble(value, precision)` uses `String(format:)` forced to `en_US_POSIX` decimal.
- Field types: `raw` (hex slice), `scale_offset` (`parsed*scale+offset_value`), `bitmask` (`"label:value"` space-joined, `(raw>>bit)&1`), `enum` (decimal-key lookup, fallback `0x%02X`), `expr` (`evalExpr(exprValues)`), `formula` (`density_altitude` only), unknown → warning + hex slice.

- [ ] **Step 1: Write the failing test**

```swift
import Testing
import Foundation
@testable import BTBridgeCore

struct TemplateRendererTests {
    private func tpl(_ json: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
    }

    // A display template with one notification matching char prefix "961f0005",
    // a metric view (temp_c scaled) and an imperial view (expr derives °F).
    private let wfTemplate = """
    {
      "type":"display","id":"wf","version":"1.0.0","default_view":"metric",
      "notifications":[{
        "char":"961f0005",
        "views":{
          "metric":{"fields":[
            {"id":"temp_c","label":"Temp","unit":"°C","type":"scale_offset",
             "offset":8,"encoding":"int16_le","scale":0.1,"offset_value":0.0,"precision":1}
          ]},
          "imperial":{"fields":[
            {"id":"temp_c","label":"TempC","display":false,"type":"scale_offset",
             "offset":8,"encoding":"int16_le","scale":0.1,"offset_value":0.0,"precision":1},
            {"id":"temp_f","label":"Temp","unit":"°F","type":"expr",
             "expr":"temp_c * 9 / 5 + 32","precision":1}
          ]}
        }
      }]
    }
    """

    @Test func scaleOffsetUint16BE() {
        let t = tpl("""
        {"type":"display","id":"x","version":"1.0.0","notifications":[{"char":"c",
          "views":{"raw":{"fields":[
            {"id":"v","label":"V","type":"scale_offset","offset":0,"encoding":"uint16_be",
             "scale":0.001,"offset_value":0.0,"precision":2}]}}}]}
        """)
        let r = TemplateRenderer(t)
        // 0x03E8 = 1000, *0.001 = 1.00
        let frame = r.render(charUuid: "c", bytes: [0x03, 0xE8], view: "raw")
        #expect(frame?.fields.first?.value == "1.00")
    }

    @Test func scaleOffsetUint16LE() {
        let t = tpl("""
        {"type":"display","id":"x","version":"1.0.0","notifications":[{"char":"c",
          "views":{"raw":{"fields":[
            {"id":"v","label":"V","type":"scale_offset","offset":0,"encoding":"uint16_le",
             "scale":0.001,"offset_value":0.0,"precision":2}]}}}]}
        """)
        // E8 03 little-endian = 1000
        #expect(TemplateRenderer(t).render(charUuid: "c", bytes: [0xE8, 0x03], view: "raw")?
            .fields.first?.value == "1.00")
    }

    @Test func exprFedScaledNotRawValue() {
        // int16_le 0x00C8 = 200, *0.1 = 20.0 °C, expr → 68.0 °F (NOT 392).
        let r = TemplateRenderer(tpl(wfTemplate))
        let frame = r.render(charUuid: "961f0005-d2d6-43e3-a417-3bb8217e0e01",
                             bytes: [0,0,0,0,0,0,0,0, 0xC8, 0x00], view: "imperial")
        let tempF = frame?.fields.first { $0.id == "temp_f" }
        #expect(tempF?.value == "68.0")
        // The display:false helper field must be excluded from display fields.
        #expect(frame?.fields.first { $0.id == "temp_c" }?.display == false)
    }

    @Test func charPrefixMatchCaseInsensitive() {
        let r = TemplateRenderer(tpl(wfTemplate))
        // Full uppercase UUID still matches the "961f0005" prefix.
        #expect(r.render(charUuid: "961F0005-D2D6-43E3-A417-3BB8217E0E01",
                         bytes: [0,0,0,0,0,0,0,0, 0xC8, 0x00], view: "metric") != nil)
    }

    @Test func nonMatchingCharReturnsNil() {
        #expect(TemplateRenderer(tpl(wfTemplate)).render(charUuid: "deadbeef",
            bytes: [0x01], view: "metric") == nil)
    }

    @Test func unknownViewFallsBackToRaw() {
        let t = tpl("""
        {"type":"display","id":"x","version":"1.0.0","notifications":[{"char":"c",
          "views":{"raw":{"fields":[{"id":"b","label":"B","type":"raw","offset":0,"length":1}]}}}]}
        """)
        // Requesting a view that doesn't exist falls back to "raw".
        #expect(TemplateRenderer(t).render(charUuid: "c", bytes: [0xAB], view: "nope")?
            .fields.first?.value == "ab")
    }

    @Test func shortFrameForWideEncodingDoesNotCrash() {
        let t = tpl("""
        {"type":"display","id":"x","version":"1.0.0","notifications":[{"char":"c",
          "views":{"raw":{"fields":[
            {"id":"v","label":"V","type":"scale_offset","offset":0,"encoding":"uint16_le",
             "scale":1.0,"offset_value":0.0,"precision":0}]}}}]}
        """)
        // length-1 frame, uint16 wants 2 bytes → guard returns 0.
        #expect(TemplateRenderer(t).render(charUuid: "c", bytes: [0x05], view: "raw")?
            .fields.first?.value == "0")
    }

    @Test func enumDecimalKeyLookup() {
        let t = tpl("""
        {"type":"display","id":"x","version":"1.0.0","notifications":[{"char":"c",
          "views":{"raw":{"fields":[
            {"id":"s","label":"S","type":"enum","offset":0,"encoding":"uint8",
             "values":{"0":"Off","1":"On"}}]}}}]}
        """)
        #expect(TemplateRenderer(t).render(charUuid: "c", bytes: [0x01], view: "raw")?
            .fields.first?.value == "On")
    }

    @Test func bitmaskRendersLabelValuePairs() {
        let t = tpl("""
        {"type":"display","id":"x","version":"1.0.0","notifications":[{"char":"c",
          "views":{"raw":{"fields":[
            {"id":"flags","label":"Flags","type":"bitmask","offset":0,"encoding":"uint8",
             "bits":[{"bit":0,"id":"cover","label":"Cover","values":{"0":"Closed","1":"Open"}}]}]}}}]}
        """)
        // bit0 set → "Cover:Open"
        #expect(TemplateRenderer(t).render(charUuid: "c", bytes: [0x01], view: "raw")?
            .fields.first?.value == "Cover:Open")
    }

    @Test func usLocaleFormattingRegardlessOfDefault() {
        let t = tpl("""
        {"type":"display","id":"x","version":"1.0.0","notifications":[{"char":"c",
          "views":{"raw":{"fields":[
            {"id":"v","label":"V","type":"scale_offset","offset":0,"encoding":"uint16_be",
             "scale":0.001,"offset_value":0.0,"precision":2}]}}}]}
        """)
        // Decimal separator must be '.' even though we don't change locale here,
        // the en_US_POSIX format guarantees it.
        #expect(TemplateRenderer(t).render(charUuid: "c", bytes: [0x03, 0xE8], view: "raw")?
            .fields.first?.value == "1.00")
    }

    @Test func densityAltitudeFormula() {
        let t = tpl("""
        {"type":"display","id":"x","version":"1.0.0","notifications":[{"char":"c",
          "views":{"raw":{"fields":[
            {"id":"t","display":false,"type":"scale_offset","offset":0,"encoding":"int16_le",
             "scale":0.1,"offset_value":0.0},
            {"id":"p","display":false,"type":"scale_offset","offset":2,"encoding":"uint16_le",
             "scale":0.1,"offset_value":0.0},
            {"id":"da","label":"DA","unit":"ft","type":"formula","formula":"density_altitude",
             "inputs":{"temp_c":"t","pressure_hpa":"p"},"precision":0}]}}}]}
        """)
        // temp 15.0 C (0x0096 LE = 150 *0.1), pressure 1013.25→ use 10132 *0.1 = 1013.2 hPa
        // (0x2794 LE). Standard-ish conditions → DA near 0 ft. Just assert it renders a number.
        let frame = TemplateRenderer(t).render(charUuid: "c",
            bytes: [0x96, 0x00, 0x94, 0x27], view: "raw")
        let da = frame?.fields.first { $0.id == "da" }
        #expect(da != nil)
        #expect(Double(da!.value) != nil)   // a parseable number, not "?"
    }

    @Test func unknownFieldTypeWarnsAndShowsHex() {
        let t = tpl("""
        {"type":"display","id":"x","version":"1.0.0","notifications":[{"char":"c",
          "views":{"raw":{"fields":[
            {"id":"w","label":"W","type":"bogus","offset":0,"length":2}]}}}]}
        """)
        let frame = TemplateRenderer(t).render(charUuid: "c", bytes: [0xAB, 0xCD], view: "raw")
        #expect(frame?.fields.first?.value == "abcd")
        #expect(frame?.warnings.contains { $0.fieldId == "w" } == true)
    }

    @Test func availableViewsFromFirstNotification() {
        let r = TemplateRenderer(tpl(wfTemplate))
        let views = r.availableViews(tpl(wfTemplate)).sorted()
        #expect(views == ["imperial", "metric"])
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter TemplateRendererTests`
Expected: FAIL (build error — `TemplateRenderer` not defined).

- [ ] **Step 3: Implement `TemplateRenderer.swift`**

```swift
import Foundation

public struct TemplateRenderer {
    private let template: [String: Any]

    public init(_ template: [String: Any]) { self.template = template }

    public func render(charUuid: String, bytes: [UInt8], view: String) -> RenderedFrame? {
        guard let notifications = template["notifications"] as? [[String: Any]] else { return nil }
        let lowerChar = charUuid.lowercased()
        for notif in notifications {
            let notifChar = (notif["char"] as? String ?? "").lowercased()
            if notifChar.isEmpty { continue }
            if !lowerChar.hasPrefix(notifChar) { continue }
            if !matchesFrame(notif, bytes) { continue }
            guard let views = notif["views"] as? [String: Any] else { continue }
            let viewObj = (views[view] as? [String: Any]) ?? (views["raw"] as? [String: Any])
            guard let resolved = viewObj else { continue }
            return renderView(charUuid: charUuid, view: view, viewObj: resolved, bytes: bytes)
        }
        return nil
    }

    public func availableViews(_ template: [String: Any]) -> [String] {
        guard let notifs = template["notifications"] as? [[String: Any]],
              let first = notifs.first,
              let views = first["views"] as? [String: Any], !views.isEmpty else { return ["raw"] }
        return Array(views.keys)
    }

    public func defaultView(_ deviceTemplate: [String: Any]) -> String {
        deviceTemplate["default_view"] as? String ?? "raw"
    }

    // MARK: - Frame discriminator

    private func matchesFrame(_ notif: [String: Any], _ bytes: [UInt8]) -> Bool {
        guard let match = notif["match"] as? [String: Any] else { return true }
        guard let offset = match["cmd_byte_offset"] as? Int,
              let valueHex = match["cmd_byte_value"] as? String, !valueHex.isEmpty,
              offset >= 0, offset < bytes.count else { return true }
        let want = parseHexByte(valueHex)
        return Int(bytes[offset]) & 0xFF == want
    }

    private func parseHexByte(_ s: String) -> Int {
        let cleaned = s.replacingOccurrences(of: "0x", with: "").replacingOccurrences(of: "0X", with: "")
        return Int(cleaned, radix: 16) ?? -1
    }

    // MARK: - Two-pass view render

    private func renderView(charUuid: String, view: String,
                            viewObj: [String: Any], bytes: [UInt8]) -> RenderedFrame {
        let fields = viewObj["fields"] as? [[String: Any]] ?? []
        var parsedValues: [String: Double] = [:]
        var exprValues: [String: Double] = [:]
        var warnings: [FieldWarning] = []

        // Pass 1: extract raw + scaled values for non-derived fields.
        for f in fields {
            let type = f["type"] as? String ?? "raw"
            if type == "expr" || type == "formula" { continue }
            let id = f["id"] as? String ?? ""
            let raw = extractRaw(f, bytes)
            parsedValues[id] = raw
            if type == "scale_offset" {
                let scale = doubleVal(f["scale"]) ?? 1.0
                let off = doubleVal(f["offset_value"]) ?? 0.0
                exprValues[id] = raw * scale + off
            } else {
                exprValues[id] = raw
            }
        }

        // Pass 2: render each field for display.
        var rendered: [RenderedField] = []
        for (i, f) in fields.enumerated() {
            let id = f["id"] as? String ?? "field_\(i)"
            let label = f["label"] as? String ?? id
            let unit = f["unit"] as? String ?? ""
            let display = f["display"] as? Bool ?? true
            let type = f["type"] as? String ?? "raw"
            let precision = f["precision"] as? Int ?? 2

            let value: String
            switch type {
            case "raw":
                value = rawHexSlice(f, bytes)
            case "scale_offset":
                let scale = doubleVal(f["scale"]) ?? 1.0
                let off = doubleVal(f["offset_value"]) ?? 0.0
                value = formatDouble((parsedValues[id] ?? 0) * scale + off, precision)
            case "bitmask":
                value = renderBitmask(f, raw: parsedValues[id] ?? 0)
            case "enum":
                let raw = Int(parsedValues[id] ?? 0)
                let values = f["values"] as? [String: String] ?? [:]
                value = values[String(raw)] ?? String(format: "0x%02X", raw)
            case "expr":
                value = formatDouble(evalExpr(f["expr"] as? String ?? "", exprValues), precision)
            case "formula":
                let name = f["formula"] as? String ?? ""
                let inputs = f["inputs"] as? [String: String] ?? [:]
                if let result = evalBuiltinFormula(name, inputs: inputs, context: exprValues) {
                    value = formatDouble(result, precision)
                } else {
                    warnings.append(FieldWarning(fieldId: id,
                        message: "formula \(name) not supported — showing 0"))
                    value = formatDouble(0, precision)
                }
            default:
                warnings.append(FieldWarning(fieldId: id,
                    message: "unknown field type \(type) — showing raw hex"))
                value = rawHexSlice(f, bytes)
            }
            rendered.append(RenderedField(id: id, label: label, value: value, unit: unit, display: display))
        }
        return RenderedFrame(charUuid: charUuid, view: view, fields: rendered, warnings: warnings)
    }

    // MARK: - Field helpers

    private func rawHexSlice(_ f: [String: Any], _ bytes: [UInt8]) -> String {
        let offset = f["offset"] as? Int ?? 0
        let length = f["length"] as? Int ?? 1
        guard offset >= 0, offset < bytes.count else { return "" }
        let end = min(offset + length, bytes.count)
        return Hex.toHex(Array(bytes[offset..<end]))
    }

    private func renderBitmask(_ f: [String: Any], raw: Double) -> String {
        let bits = f["bits"] as? [[String: Any]] ?? []
        let rawInt = Int(raw)
        var parts: [String] = []
        for b in bits {
            guard let bit = b["bit"] as? Int else { continue }
            let label = b["label"] as? String ?? (b["id"] as? String ?? "bit\(bit)")
            let bitVal = (rawInt >> bit) & 1
            let values = b["values"] as? [String: String] ?? [:]
            let display = values[String(bitVal)] ?? String(bitVal)
            parts.append("\(label):\(display)")
        }
        return parts.joined(separator: " ")
    }

    private func doubleVal(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let n = any as? NSNumber { return n.doubleValue }
        return nil
    }

    private func formatDouble(_ value: Double, _ precision: Int) -> String {
        // en_US_POSIX guarantees '.' decimal separator regardless of device locale.
        String(format: "%.\(precision)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    // MARK: - Integer extraction (width derived from encoding, not length)

    private func extractRaw(_ f: [String: Any], _ bytes: [UInt8]) -> Double {
        let offset = f["offset"] as? Int ?? 0
        let length = f["length"] as? Int ?? 1
        let encoding = f["encoding"] as? String ?? "uint8"

        let width: Int
        switch encoding {
        case "uint8", "int8": width = 1
        case "uint16_be", "uint16_le", "int16_be", "int16_le": width = 2
        case "uint32_be", "uint32_le", "int32_be", "int32_le", "float32_be", "float32_le": width = 4
        default: width = length   // bytes/utf8/unknown
        }
        guard offset >= 0, offset + width <= bytes.count else { return 0 }

        func u8(_ i: Int) -> Int { Int(bytes[i]) & 0xFF }

        switch encoding {
        case "uint8": return Double(u8(offset))
        case "int8": return Double(Int8(bitPattern: bytes[offset]))
        case "uint16_be": return Double((u8(offset) << 8) | u8(offset + 1))
        case "uint16_le": return Double((u8(offset + 1) << 8) | u8(offset))
        case "int16_be":
            let u = (u8(offset) << 8) | u8(offset + 1)
            return Double(u >= 0x8000 ? u - 0x10000 : u)
        case "int16_le":
            let u = (u8(offset + 1) << 8) | u8(offset)
            return Double(u >= 0x8000 ? u - 0x10000 : u)
        case "uint32_be":
            let u = (u8(offset) << 24) | (u8(offset+1) << 16) | (u8(offset+2) << 8) | u8(offset+3)
            return Double(UInt32(bitPattern: Int32(truncatingIfNeeded: u)))
        case "uint32_le":
            let u = (u8(offset+3) << 24) | (u8(offset+2) << 16) | (u8(offset+1) << 8) | u8(offset)
            return Double(UInt32(bitPattern: Int32(truncatingIfNeeded: u)))
        case "int32_be":
            let u = (u8(offset) << 24) | (u8(offset+1) << 16) | (u8(offset+2) << 8) | u8(offset+3)
            return Double(Int32(truncatingIfNeeded: u))
        case "int32_le":
            let u = (u8(offset+3) << 24) | (u8(offset+2) << 16) | (u8(offset+1) << 8) | u8(offset)
            return Double(Int32(truncatingIfNeeded: u))
        case "float32_be":
            let u = UInt32(u8(offset)) << 24 | UInt32(u8(offset+1)) << 16
                  | UInt32(u8(offset+2)) << 8 | UInt32(u8(offset+3))
            return Double(Float(bitPattern: u))
        case "float32_le":
            let u = UInt32(u8(offset+3)) << 24 | UInt32(u8(offset+2)) << 16
                  | UInt32(u8(offset+1)) << 8 | UInt32(u8(offset))
            return Double(Float(bitPattern: u))
        default:
            return 0   // bytes/utf8 handled by the raw branch
        }
    }

    // MARK: - Built-in formulas

    private func evalBuiltinFormula(_ name: String, inputs: [String: String],
                                    context: [String: Double]) -> Double? {
        switch name {
        case "density_altitude":
            guard let tId = inputs["temp_c"], let tempC = context[tId] else { return nil }
            guard let pId = inputs["pressure_hpa"], let pressure = context[pId] else { return nil }
            let humidity = inputs["humidity_pct"].flatMap { context[$0] } ?? 0.0
            let tempK = tempC + 273.15
            let pressureRatio = pressure / 1013.25
            let daM = 44330 * (1 - pow(pressureRatio, 1.0 / 5.255))
                    - (tempK - 288.15) * 120 + humidity * 0.5
            return daM * 3.28084   // metres → feet
        default:
            return nil
        }
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `swift test --filter TemplateRendererTests`
Expected: PASS (14 tests).

- [ ] **Step 5: Commit**

```bash
git add Sources/BTBridgeCore/TemplateRenderer.swift Tests/BTBridgeCoreTests/TemplateRendererTests.swift
git commit -m "feat(core): add template renderer (scale/bitmask/enum/expr/formula)"
```

---

### Task 8: Template store

**Files:**
- Create: `Sources/BTBridgeCore/TemplateStore.swift`
- Test: `Tests/BTBridgeCoreTests/TemplateStoreTests.swift`

**Interfaces:**
- Consumes: `TemplateRef` (Task 5).
- Produces:
  - `final class TemplateStore` with: `init(root: URL)` (root injected for testability — the app passes its templates dir), `func save(id: String, version: String, content: String) -> Bool` (returns false if rejected), `func get(id: String, version: String) -> [String: Any]?`, `func localVersions() -> [TemplateRef]`, `func loadFromDisk()`.
  - Validation: `SAFE_ID = "^[a-z0-9]+([._-][a-z0-9]+)*$"`, `SAFE_VERSION = "^[A-Za-z0-9][A-Za-z0-9._-]*$"`. Disk layout `<root>/<namespace>/<local>/<version>.json` where id splits on first `.` (namespace fallback `"unknown"`). Canonical-path containment guard before write.

- [ ] **Step 1: Write the failing test**

```swift
import Testing
import Foundation
@testable import BTBridgeCore

struct TemplateStoreTests {
    private func tempRoot() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("btstore-\(UUID().uuidString)")
        return dir
    }

    @Test func saveThenGet() {
        let store = TemplateStore(root: tempRoot())
        let ok = store.save(id: "builtin.wf-display", version: "1.0.0",
                            content: #"{"type":"display","id":"builtin.wf-display"}"#)
        #expect(ok)
        let got = store.get(id: "builtin.wf-display", version: "1.0.0")
        #expect(got?["type"] as? String == "display")
    }

    @Test func rejectsPathTraversalId() {
        let store = TemplateStore(root: tempRoot())
        #expect(store.save(id: "../../evil", version: "1.0.0", content: "{}") == false)
        #expect(store.get(id: "../../evil", version: "1.0.0") == nil)
    }

    @Test func rejectsBadVersion() {
        let store = TemplateStore(root: tempRoot())
        #expect(store.save(id: "builtin.x", version: "../evil", content: "{}") == false)
    }

    @Test func rejectsEmptyIdOrVersion() {
        let store = TemplateStore(root: tempRoot())
        #expect(store.save(id: "", version: "1.0.0", content: "{}") == false)
        #expect(store.save(id: "builtin.x", version: "", content: "{}") == false)
    }

    @Test func multipleVersionsCoexist() {
        let store = TemplateStore(root: tempRoot())
        #expect(store.save(id: "builtin.x", version: "1.0.0", content: #"{"v":1}"#))
        #expect(store.save(id: "builtin.x", version: "2.0.0", content: #"{"v":2}"#))
        #expect(store.get(id: "builtin.x", version: "1.0.0")?["v"] as? Int == 1)
        #expect(store.get(id: "builtin.x", version: "2.0.0")?["v"] as? Int == 2)
    }

    @Test func localVersionsListsSaved() {
        let store = TemplateStore(root: tempRoot())
        _ = store.save(id: "builtin.a", version: "1.0.0", content: "{}")
        _ = store.save(id: "builtin.b", version: "2.0.0", content: "{}")
        let refs = store.localVersions()
        #expect(refs.contains(TemplateRef(id: "builtin.a", version: "1.0.0")))
        #expect(refs.contains(TemplateRef(id: "builtin.b", version: "2.0.0")))
    }

    @Test func loadFromDiskRehydratesCache() {
        let root = tempRoot()
        do {
            let store = TemplateStore(root: root)
            _ = store.save(id: "builtin.persist", version: "1.0.0", content: #"{"k":"v"}"#)
        }
        // New store over the same root must find the saved template after load.
        let store2 = TemplateStore(root: root)
        store2.loadFromDisk()
        #expect(store2.get(id: "builtin.persist", version: "1.0.0")?["k"] as? String == "v")
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter TemplateStoreTests`
Expected: FAIL (build error — `TemplateStore` not defined).

- [ ] **Step 3: Implement `TemplateStore.swift`**

```swift
import Foundation

/// Persists templates to disk + an in-memory cache, keyed by (id, version).
/// Layout: <root>/<namespace>/<local>/<version>.json — id splits on the first
/// '.' (namespace fallback "unknown"). Mirrors the Android TemplateStore,
/// including its SAFE_ID/SAFE_VERSION validation and path-traversal containment.
public final class TemplateStore {
    private let root: URL
    private var cache: [String: [String: Any]] = [:]   // key = "\(id)\u{0}\(version)"

    private static let safeId = try! NSRegularExpression(pattern: "^[a-z0-9]+([._-][a-z0-9]+)*$")
    private static let safeVersion = try! NSRegularExpression(pattern: "^[A-Za-z0-9][A-Za-z0-9._-]*$")

    public init(root: URL) {
        self.root = root
        loadFromDisk()
    }

    private func key(_ id: String, _ version: String) -> String { "\(id)\u{0}\(version)" }

    private static func matches(_ re: NSRegularExpression, _ s: String) -> Bool {
        let range = NSRange(s.startIndex..<s.endIndex, in: s)
        return re.firstMatch(in: s, range: range) != nil
    }

    private func fileFor(id: String, version: String) -> URL {
        let parts = id.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let namespace = parts.count == 2 ? String(parts[0]) : "unknown"
        let local = parts.count == 2 ? String(parts[1]) : id
        return root.appendingPathComponent(namespace)
                   .appendingPathComponent(local)
                   .appendingPathComponent("\(version).json")
    }

    @discardableResult
    public func save(id: String, version: String, content: String) -> Bool {
        guard !id.isEmpty, !version.isEmpty else { return false }
        guard Self.matches(Self.safeId, id), Self.matches(Self.safeVersion, version) else { return false }
        guard let data = content.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return false
        }
        let file = fileFor(id: id, version: version)

        // Defense-in-depth: canonical path must stay under root.
        let canonicalRoot = root.standardizedFileURL.resolvingSymlinksInPath().path
        let canonicalFile = file.standardizedFileURL.resolvingSymlinksInPath().path
        guard canonicalFile.hasPrefix(canonicalRoot + "/") || canonicalFile.hasPrefix(canonicalRoot) else {
            return false
        }

        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let pretty = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted])
            try pretty.write(to: file)
            cache[key(id, version)] = obj
            return true
        } catch {
            return false
        }
    }

    public func get(id: String, version: String) -> [String: Any]? {
        cache[key(id, version)]
    }

    public func localVersions() -> [TemplateRef] {
        cache.keys.compactMap { k in
            let comps = k.components(separatedBy: "\u{0}")
            guard comps.count == 2 else { return nil }
            return TemplateRef(id: comps[0], version: comps[1])
        }
    }

    public func loadFromDisk() {
        cache.removeAll()
        guard let enumerator = FileManager.default.enumerator(at: root,
            includingPropertiesForKeys: nil) else { return }
        for case let url as URL in enumerator where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                continue
            }
            // Reconstruct (id, version) from the path: <root>/<ns>/<local>/<version>.json
            let version = url.deletingPathExtension().lastPathComponent
            let local = url.deletingLastPathComponent().lastPathComponent
            let namespace = url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
            let id = namespace == "unknown" ? local : "\(namespace).\(local)"
            guard Self.matches(Self.safeId, id), Self.matches(Self.safeVersion, version) else { continue }
            cache[key(id, version)] = obj
        }
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `swift test --filter TemplateStoreTests`
Expected: PASS (7 tests).

- [ ] **Step 5: Commit**

```bash
git add Sources/BTBridgeCore/TemplateStore.swift Tests/BTBridgeCoreTests/TemplateStoreTests.swift
git commit -m "feat(core): add template store with path-traversal containment"
```

---

### Task 9: Full core test sweep + CI verification

**Files:**
- Modify: `.github/workflows/ci.yml` (only if the `spm` detection needs the package at repo root — verify it triggers)
- Test: run the entire suite.

**Interfaces:**
- Consumes: all of Tasks 1–8.
- Produces: a green `swift test` run and a confirmation that the CI `spm` branch will fire (Package.swift now exists at repo root).

- [ ] **Step 1: Run the whole suite**

Run: `swift test`
Expected: PASS — all tests from Tasks 1–8 (Hex, CommandParse, EventBuild, LineFramer, ExprParser, GattAnalyser, TemplateRenderer, TemplateStore).

- [ ] **Step 2: Verify the CI workflow detects the package**

Read `.github/workflows/ci.yml`. Confirm the "Detect project" step's `elif [ -f Package.swift ]` branch will now match (Package.swift is at repo root). No edit needed unless the path assumption is wrong; if the workflow greps a subdirectory, fix the path so `swift build && swift test` runs.

Run (locally simulate the detection):
```bash
[ -f Package.swift ] && echo "kind=spm" || echo "kind=none"
```
Expected: `kind=spm`

- [ ] **Step 3: Commit (only if ci.yml changed)**

```bash
git add .github/workflows/ci.yml
git commit -m "ci: confirm spm detection for BTBridgeCore package"
```
If no change was needed, skip this commit.

---

### Task 10: Xcode app project scaffold

**Files:**
- Create: `BTBridgeAgent.xcodeproj` (+ `BTBridgeAgent/` group)
- Create: `BTBridgeAgent/BTBridgeAgentApp.swift`
- Create: `BTBridgeAgent/Info.plist`
- Create: `BTBridgeAgent/Views/MainView.swift` (placeholder)

**Interfaces:**
- Consumes: the `BTBridgeCore` package (added as a local package dependency).
- Produces: a buildable iOS app target named `BTBridgeAgent`, bundle id `com.coldboreballisticsllc.btbridge`, `MARKETING_VERSION=0.9.0`, `CURRENT_PROJECT_VERSION=1`, deployment target iOS 16, linking `BTBridgeCore`, that compiles and launches to an empty screen.

> **Note:** `.xcodeproj` is a generated bundle; create it with `xcodegen` if available (deterministic, reviewable YAML), else via a scripted `xcodebuild`-compatible project. Prefer `xcodegen`. The steps below use `xcodegen` with a `project.yml`. If `xcodegen` is unavailable, install via `brew install xcodegen`.

- [ ] **Step 1: Write `project.yml` for xcodegen**

```yaml
name: BTBridgeAgent
options:
  bundleIdPrefix: com.coldboreballisticsllc
  deploymentTarget:
    iOS: "16.0"
settings:
  base:
    MARKETING_VERSION: "0.9.0"
    CURRENT_PROJECT_VERSION: "1"
    SWIFT_VERSION: "6.0"
    SWIFT_STRICT_CONCURRENCY: complete
packages:
  BTBridgeCore:
    path: .
targets:
  BTBridgeAgent:
    type: application
    platform: iOS
    sources: [BTBridgeAgent]
    dependencies:
      - package: BTBridgeCore
    info:
      path: BTBridgeAgent/Info.plist
      properties:
        UILaunchScreen: {}
        NSBluetoothAlwaysUsageDescription: "BT Bridge uses Bluetooth to connect to BLE devices for testing."
        NSLocalNetworkUsageDescription: "BT Bridge connects to the desktop test server over your local network."
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.coldboreballisticsllc.btbridge
        GENERATE_INFOPLIST_FILE: NO
```

- [ ] **Step 2: Write the placeholder app + view**

`BTBridgeAgent/BTBridgeAgentApp.swift`:
```swift
import SwiftUI

@main
struct BTBridgeAgentApp: App {
    var body: some Scene {
        WindowGroup { MainView() }
    }
}
```

`BTBridgeAgent/Views/MainView.swift`:
```swift
import SwiftUI

struct MainView: View {
    var body: some View {
        Text("BT Bridge")
            .padding()
    }
}
```

`BTBridgeAgent/Info.plist`:
```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>NSBluetoothAlwaysUsageDescription</key>
    <string>BT Bridge uses Bluetooth to connect to BLE devices for testing.</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>BT Bridge connects to the desktop test server over your local network.</string>
    <key>UILaunchScreen</key>
    <dict/>
</dict>
</plist>
```

- [ ] **Step 3: Generate the project and build**

Run:
```bash
xcodegen generate
xcodebuild -project BTBridgeAgent.xcodeproj -scheme BTBridgeAgent \
  -destination 'generic/platform=iOS' -configuration Debug build CODE_SIGNING_ALLOWED=NO
```
Expected: `BUILD SUCCEEDED`.

> If `generic/platform=iOS` fails for lack of a provisioning profile even with `CODE_SIGNING_ALLOWED=NO`, build for the simulator instead: `-destination 'platform=iOS Simulator,name=iPhone 16'`. The simulator builds the app (only live BLE is unavailable there).

- [ ] **Step 4: Update CI to build the Xcode project**

Modify `.github/workflows/ci.yml` so the `xcode` detection branch builds with a known scheme and a simulator destination, and (if `xcodegen` is used) regenerates the project first. Replace the scheme-autodetect line with the fixed scheme `BTBridgeAgent` and destination `platform=iOS Simulator,name=iPhone 16`. Keep the `spm` branch (the core package still builds+tests there). The simplest robust setup: have CI run `xcodegen generate` (install via brew) then `xcodebuild ... build test`.

- [ ] **Step 5: Commit**

```bash
git add project.yml BTBridgeAgent BTBridgeAgent.xcodeproj .github/workflows/ci.yml
git commit -m "build(ios): scaffold BTBridgeAgent Xcode app linking BTBridgeCore"
```

> **Reviewer note:** confirm `.gitignore` already excludes `DerivedData/`, `*.xcworkspace/xcuserdata/`, `.build/` (it does). The committed `.xcodeproj` is acceptable; `xcuserdata` is ignored.

---

### Task 11: TCP client (NWConnection)

**Files:**
- Create: `BTBridgeAgent/TcpClient.swift`
- Test: manual (Network.framework requires a live socket; covered by the device test in Task 15). Add a lightweight integration check in Step 4.

**Interfaces:**
- Consumes: `LineFramer`, `BrokerCommand` (Tasks 2, 4).
- Produces:
  - `@MainActor final class TcpClient` with:
    - `var onCommand: ((BrokerCommand) -> Void)?`
    - `var onStateChange: ((Bool) -> Void)?`
    - `func connect(host: String, port: UInt16)`
    - `func disconnect()`
    - `func send(_ line: String)` — appends `\n`, enqueues, sends with backpressure (next send only after `.contentProcessed`).
    - `var isConnected: Bool`

- [ ] **Step 1: Implement `TcpClient.swift`**

```swift
import Foundation
import Network

/// TCP client to the broker. Connects outward, frames newline-delimited JSON,
/// and applies real backpressure (one in-flight send at a time). All callbacks
/// are delivered on the main actor.
@MainActor
final class TcpClient {
    var onCommand: ((BrokerCommand) -> Void)?
    var onStateChange: ((Bool) -> Void)?
    private(set) var isConnected = false

    private var connection: NWConnection?
    private var framer = LineFramer()
    private let queue = DispatchQueue(label: "btbridge.tcp")

    // Outbound backpressure: serialized sends, one in flight.
    private var sendBuffer: [Data] = []
    private var sending = false

    func connect(host: String, port: UInt16) {
        disconnect()
        framer = LineFramer()
        let conn = NWConnection(host: NWEndpoint.Host(host),
                                port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        connection = conn
        conn.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in self?.handleState(state) }
        }
        conn.start(queue: queue)
        receiveLoop(conn)
    }

    func disconnect() {
        connection?.cancel()
        connection = nil
        sendBuffer.removeAll()
        sending = false
        if isConnected { isConnected = false; onStateChange?(false) }
    }

    func send(_ line: String) {
        guard let data = (line + "\n").data(using: .utf8) else { return }
        sendBuffer.append(data)
        pump()
    }

    private func handleState(_ state: NWConnection.State) {
        switch state {
        case .ready:
            isConnected = true
            onStateChange?(true)
        case .failed, .cancelled:
            if isConnected { isConnected = false; onStateChange?(false) }
        default:
            break
        }
    }

    private func pump() {
        guard !sending, isConnected, let conn = connection, !sendBuffer.isEmpty else { return }
        sending = true
        let next = sendBuffer.removeFirst()
        conn.send(content: next, completion: .contentProcessed { [weak self] _ in
            Task { @MainActor in
                self?.sending = false
                self?.pump()
            }
        })
    }

    private func receiveLoop(_ conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
                guard let self else { return }
                if let data, !data.isEmpty {
                    for line in self.framer.append(data) {
                        self.onCommand?(BrokerCommand(fromLine: line))
                    }
                }
                if isComplete || error != nil {
                    self.disconnect()
                    return
                }
                if let current = self.connection, current === conn {
                    self.receiveLoop(conn)
                }
            }
        }
    }
}
```

> **Concurrency note:** `pump()` runs only when `isConnected`; the `.ready` transition does not itself call `pump()`, so a `send` issued before connect is buffered and flushed on the first post-ready `send`. If the agent must flush queued sends immediately on `.ready` (e.g. the `hello` frame), have `handleState(.ready)` call `pump()` after setting `isConnected = true`. **Add that call** — the hello frame is sent right after connect.

- [ ] **Step 2: Add the ready-flush**

Edit `handleState`'s `.ready` case to call `pump()` after `onStateChange?(true)`:
```swift
        case .ready:
            isConnected = true
            onStateChange?(true)
            pump()
```

- [ ] **Step 3: Build the app target**

Run:
```bash
xcodebuild -project BTBridgeAgent.xcodeproj -scheme BTBridgeAgent \
  -destination 'platform=iOS Simulator,name=iPhone 16' -configuration Debug build CODE_SIGNING_ALLOWED=NO
```
Expected: `BUILD SUCCEEDED`.

- [ ] **Step 4: Local loopback smoke test (optional but recommended)**

Start the broker on this Mac bound to loopback, then confirm a hand-run Swift snippet (or the app on the simulator pointed at `127.0.0.1`) connects and receives the `register` command. Document the result; do not block the task on hardware.

- [ ] **Step 5: Commit**

```bash
git add BTBridgeAgent/TcpClient.swift
git commit -m "feat(ios): add NWConnection TCP client with backpressured framing"
```

---

### Task 12: BLE central (CoreBluetooth)

**Files:**
- Create: `BTBridgeAgent/BleCentral.swift`

**Interfaces:**
- Consumes: `AgentEvent`, `ServiceDescriptor`, `CharDescriptor`, `Hex` (Tasks 1, 3).
- Produces:
  - `@MainActor final class BleCentral: NSObject` with:
    - `var onEvent: ((String) -> Void)?` (emits `AgentEvent` JSON strings)
    - `var advertisedName: (String) -> String?` (lookup hook for name enrichment, set by the view model; default returns nil)
    - `var isPoweredOn: Bool`
    - `func startScan(timeoutMs: Int, nameFilter: String?)`, `func stopScan()`
    - `func connect(address: String)`, `func disconnect(address: String)`
    - `func discover(address: String)`
    - `func subscribe(address: String, char: String)`, `func unsubscribe(address: String, char: String)`
    - `func read(address: String, char: String, reqId: String)`
    - `func write(address: String, char: String, value: [UInt8], rsp: Bool, reqId: String)`
  - Maintains `[String: CBPeripheral]` keyed by `identifier.uuidString`; retains peripherals; gates all ops on `.poweredOn`.

- [ ] **Step 1: Implement `BleCentral.swift`**

```swift
import Foundation
import CoreBluetooth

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
    private var nameFilter: String?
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
        guard isPoweredOn else { emit(AgentEvent.error(code: "ble_unavailable", message: "Bluetooth not powered on")); return }
        self.nameFilter = nameFilter
        central.scanForPeripherals(withServices: nil,
                                   options: [CBCentralManagerOptionAllowDuplicatesKey: true])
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
        guard isPoweredOn else { emit(AgentEvent.error(code: "ble_unavailable", message: "off")); return }
        guard let p = resolve(address) else {
            emit(AgentEvent.error(code: "connect_failed", message: "unknown peripheral \(address)")); return
        }
        central.connect(p, options: nil)
    }

    func disconnect(address: String) {
        guard let p = peripherals[address] else { return }
        central.cancelPeripheralConnection(p)
    }

    func discover(address: String) {
        guard let p = peripherals[address] else {
            emit(AgentEvent.error(code: "gatt_error", message: "not connected")); return
        }
        p.discoverServices(nil)
    }

    func subscribe(address: String, char: String) {
        guard let p = peripherals[address], let c = characteristic(p, char) else {
            emit(AgentEvent.error(code: "gatt_error", message: "char not found")); return
        }
        p.setNotifyValue(true, for: c)
    }

    func unsubscribe(address: String, char: String) {
        guard let p = peripherals[address], let c = characteristic(p, char) else { return }
        p.setNotifyValue(false, for: c)
    }

    func read(address: String, char: String, reqId: String) {
        guard let p = peripherals[address], let c = characteristic(p, char) else {
            emit(AgentEvent.error(code: "gatt_error", message: "char not found")); return
        }
        pendingReadReqId[c.uuid.uuidString.lowercased()] = reqId
        p.readValue(for: c)
    }

    func write(address: String, char: String, value: [UInt8], rsp: Bool, reqId: String) {
        guard let p = peripherals[address], let c = characteristic(p, char) else {
            emit(AgentEvent.error(code: "gatt_error", message: "char not found")); return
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
            for ch in svc.characteristics ?? [] where Hex.expandUUID(ch.uuid.uuidString) == Hex.expandUUID(target) {
                return ch
            }
        }
        return nil
    }

    private func props(_ c: CBCharacteristic) -> [String] {
        var out: [String] = []
        if c.properties.contains(.read) { out.append("read") }
        if c.properties.contains(.write) { out.append("write") }
        if c.properties.contains(.writeWithoutResponse) { out.append("write_no_response") }
        if c.properties.contains(.notify) { out.append("notify") }
        if c.properties.contains(.indicate) { out.append("indicate") }
        return out
    }
}

extension BleCentral: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        Task { @MainActor in
            switch state {
            case .poweredOff: self.onEvent?(AgentEvent.error(code: "ble_unavailable", message: "powered off"))
            case .unauthorized: self.onEvent?(AgentEvent.error(code: "permission_denied", message: "unauthorized"))
            case .unsupported: self.onEvent?(AgentEvent.error(code: "ble_unavailable", message: "unsupported"))
            default: break
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let id = peripheral.identifier.uuidString.lowercased()
        let advName = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        let rssi = RSSI.intValue
        let filter = self.nameFilterSnapshot()
        Task { @MainActor in
            self.peripherals[id] = peripheral
            guard let name = advName else { return }   // Android drops nameless ads
            if let f = filter, !name.hasPrefix(f) { return }
            self.onEvent?(AgentEvent.scanResult(address: id, name: name, rssi: rssi))
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.delegate = self
        let id = peripheral.identifier.uuidString.lowercased()
        Task { @MainActor in
            self.peripherals[id] = peripheral
            self.onEvent?(AgentEvent.connected(address: id))
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral,
                        error: Error?) {
        let id = peripheral.identifier.uuidString.lowercased()
        Task { @MainActor in
            self.onEvent?(AgentEvent.disconnected(address: id, code: (error as NSError?)?.code ?? 1))
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        let id = peripheral.identifier.uuidString.lowercased()
        let code = (error == nil) ? 0 : ((error as NSError?)?.code ?? 1)
        Task { @MainActor in
            self.onEvent?(AgentEvent.disconnected(address: id, code: code))
        }
    }

    // Snapshot helper to read main-actor state from a nonisolated callback safely.
    private nonisolated func nameFilterSnapshot() -> String? {
        // nameFilter is only written on the main actor before scanning; reading a
        // copy here is acceptable for the prefix check. Use MainActor.assumeIsolated
        // if strict concurrency requires it.
        MainActor.assumeIsolated { self.nameFilter }
    }
}

extension BleCentral: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let id = peripheral.identifier.uuidString.lowercased()
        let services = peripheral.services ?? []
        Task { @MainActor in
            self.discovering[id] = services.count
            if services.isEmpty {
                self.onEvent?(AgentEvent.servicesDiscovered(address: id,
                    name: self.advertisedName(id), services: []))
            }
        }
        for svc in services { peripheral.discoverCharacteristics(nil, for: svc) }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        let id = peripheral.identifier.uuidString.lowercased()
        Task { @MainActor in
            let remaining = (self.discovering[id] ?? 1) - 1
            self.discovering[id] = remaining
            if remaining <= 0 {
                let descriptors: [ServiceDescriptor] = (peripheral.services ?? []).map { svc in
                    ServiceDescriptor(uuid: Hex.expandUUID(svc.uuid.uuidString),
                        chars: (svc.characteristics ?? []).map { ch in
                            CharDescriptor(uuid: Hex.expandUUID(ch.uuid.uuidString), props: self.props(ch))
                        })
                }
                self.onEvent?(AgentEvent.servicesDiscovered(address: id,
                    name: self.advertisedName(id), services: descriptors))
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic,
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

    nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        let id = peripheral.identifier.uuidString.lowercased()
        let charUuid = Hex.expandUUID(characteristic.uuid.uuidString)
        let charKey = characteristic.uuid.uuidString.lowercased()
        let status = (error == nil) ? 0 : ((error as NSError?)?.code ?? 1)
        Task { @MainActor in
            let reqId = self.pendingWriteReqId[charKey] ?? ""
            self.pendingWriteReqId[charKey] = nil
            self.onEvent?(AgentEvent.writeResult(address: id, char: charUuid, status: status, reqId: reqId))
        }
    }
}
```

> **Strict-concurrency note:** the delegate methods are `nonisolated` and hop to `@MainActor` via `Task`. Reading `nameFilter` inside `didDiscover` uses `MainActor.assumeIsolated`; if the compiler rejects it on the CB queue, capture the filter into a `Sendable` local (an `actor`-held copy or an `os_unfair_lock`-guarded value) instead. The implementer should choose whichever passes Swift 6 strict concurrency cleanly without changing the observable behavior.

- [ ] **Step 2: Build the app target**

Run:
```bash
xcodebuild -project BTBridgeAgent.xcodeproj -scheme BTBridgeAgent \
  -destination 'platform=iOS Simulator,name=iPhone 16' -configuration Debug build CODE_SIGNING_ALLOWED=NO
```
Expected: `BUILD SUCCEEDED`.

- [ ] **Step 3: Commit**

```bash
git add BTBridgeAgent/BleCentral.swift
git commit -m "feat(ios): add CoreBluetooth central with UUID identity map"
```

---

### Task 13: Agent view model (wiring + state + command handling)

**Files:**
- Create: `BTBridgeAgent/AgentViewModel.swift`
- Create: `BTBridgeAgent/Prefs.swift`

**Interfaces:**
- Consumes: `TcpClient` (11), `BleCentral` (12), `TemplateStore`, `TemplateRenderer`, `GattAnalyser`, `BrokerCommand`, `AgentEvent`, `RenderedFrame`, `ManifestEntry`, `TemplateRef` (Tasks 2,3,5,6,7,8).
- Produces:
  - `struct ScanDevice: Identifiable, Equatable { let address: String; let name: String; let rssi: Int; var id: String { address } }`
  - `struct ServerQuestion: Identifiable, Equatable { let reqId: String; let question: String; var id: String { reqId } }`
  - `@MainActor final class AgentViewModel: ObservableObject` with `@Published` state: `serverHost`, `serverPort`, `serverConnected`, `bleDevice: String?`, `isScanning`, `scanResults: [ScanDevice]`, `renderedFrame: RenderedFrame?`, `gattAnalyserMode`, `activeView`, `availableViews`, `templateWarnings`, `log`, `ipHistory`, `pendingQuestions`, `agentId: String?`. Action methods: `updateHost`, `updatePort`, `connectServer`, `disconnectServer`, `updateHostFromHistory`, `disconnectBle`, `clearLog`, `startLocalScan`, `stopLocalScan`, `connectDevice`, `selectView`, `answerQuestion`, `dismissQuestion`.
  - `enum Prefs { static func loadHosts() -> [String]; static func saveHost(_ host: String) }`.

- [ ] **Step 1: Implement `Prefs.swift`**

```swift
import Foundation

/// Broker-IP history in UserDefaults (most-recent-first, deduped, max 5).
enum Prefs {
    private static let key = "ip_history"
    private static let maxHistory = 5

    static func loadHosts() -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    static func saveHost(_ host: String) {
        var hosts = loadHosts().filter { $0 != host }
        hosts.insert(host, at: 0)
        if hosts.count > maxHistory { hosts = Array(hosts.prefix(maxHistory)) }
        UserDefaults.standard.set(hosts, forKey: key)
    }
}
```

- [ ] **Step 2: Implement `AgentViewModel.swift`**

```swift
import Foundation
import SwiftUI
import BTBridgeCore

struct ScanDevice: Identifiable, Equatable {
    let address: String
    let name: String
    let rssi: Int
    var id: String { address }
}

struct ServerQuestion: Identifiable, Equatable {
    let reqId: String
    let question: String
    var id: String { reqId }
}

private let WF_NOTIFY_CHAR = "961f0005-d2d6-43e3-a417-3bb8217e0e01"
private let MAX_LOG = 500

@MainActor
final class AgentViewModel: ObservableObject {
    // Server
    @Published var serverHost = "192.168.1.1"
    @Published var serverPort = "2653"
    @Published var serverConnected = false
    @Published var ipHistory: [String] = []
    @Published var agentId: String?

    // BLE
    @Published var bleDevice: String?
    @Published var isScanning = false
    @Published var scanResults: [ScanDevice] = []

    // Template display
    @Published var renderedFrame: RenderedFrame?
    @Published var gattAnalyserMode = false
    @Published var activeView = "raw"
    @Published var availableViews: [String] = ["raw"]
    @Published var templateWarnings: [String] = []

    // Questions + log
    @Published var pendingQuestions: [ServerQuestion] = []
    @Published var log: [String] = []

    private let tcp = TcpClient()
    private let ble = BleCentral()
    private let store: TemplateStore
    private var activeRenderer: TemplateRenderer?
    private var activeRendererTemplate: [String: Any]?
    private var activeViewPerDevice: [String: String] = [:]
    private var localScanTimer: Timer?

    init() {
        let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("templates")
        store = TemplateStore(root: root)

        ipHistory = Prefs.loadHosts()
        if let first = ipHistory.first { serverHost = first }

        ble.advertisedName = { [weak self] id in
            self?.scanResults.first { $0.address == id }?.name
        }
        ble.onEvent = { [weak self] json in self?.handleBleEvent(json) }
        tcp.onStateChange = { [weak self] up in self?.handleTcpState(up) }
        tcp.onCommand = { [weak self] cmd in self?.handleCommand(cmd) }

        if !ipHistory.isEmpty { connectServer() }
    }

    // MARK: - Logging

    private func addLog(_ s: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        log.append("\(stamp)  \(s)")
        if log.count > MAX_LOG { log.removeFirst(log.count - MAX_LOG) }
    }

    func clearLog() { log.removeAll() }

    // MARK: - Server actions

    func updateHost(_ v: String) { serverHost = v }
    func updatePort(_ v: String) { serverPort = v }

    func connectServer() {
        let port = UInt16(serverPort.trimmingCharacters(in: .whitespaces)) ?? 2653
        addLog("Connecting to \(serverHost):\(port)…")
        tcp.connect(host: serverHost, port: port)
    }

    func disconnectServer() { tcp.disconnect() }

    func updateHostFromHistory(_ host: String) {
        serverHost = host
        if !serverConnected { connectServer() }
    }

    private func handleTcpState(_ up: Bool) {
        serverConnected = up
        if up {
            addLog("TCP connected")
            Prefs.saveHost(serverHost)
            ipHistory = Prefs.loadHosts()
            // Hello handshake — platform "ios", real BLE state.
            tcp.send(AgentEvent.hello(platform: "ios",
                capabilities: ["push_templates", "apply_template", "set_view"],
                bleEnabled: ble.isPoweredOn))
        } else {
            addLog("TCP disconnected")
        }
    }

    private func forwardToServer(_ json: String) {
        tcp.send(json)
    }

    // MARK: - Command dispatch

    private func handleCommand(_ cmd: BrokerCommand) {
        switch cmd {
        case .register(let id):
            agentId = id
            addLog("Registered as \(id)")
        case .scanStart(let timeout, let filter):
            ble.startScan(timeoutMs: timeout, nameFilter: filter)
        case .scanStop:
            ble.stopScan()
        case .connect(let a): ble.connect(address: a)
        case .disconnect(let a): ble.disconnect(address: a)
        case .discover(let a): ble.discover(address: a)
        case .subscribe(let a, let c): ble.subscribe(address: a, char: c)
        case .unsubscribe(let a, let c): ble.unsubscribe(address: a, char: c)
        case .read(let a, let c, let r): ble.read(address: a, char: c, reqId: r)
        case .write(let a, let c, let v, let rsp, let r):
            ble.write(address: a, char: c, value: v, rsp: rsp, reqId: r)
        case .ping:
            forwardToServer(AgentEvent.pong())
        case .ask(let r, let q):
            pendingQuestions.append(ServerQuestion(reqId: r, question: q))
        case .dismissAll:
            pendingQuestions.removeAll()
        case .pushTemplates(let manifest):
            handlePushTemplates(manifest)
        case .templateData(let id, let version, let content):
            _ = store.save(id: id, version: version, content: content)
        case .applyTemplate(let a, let dtid, let version, let variant):
            handleApplyTemplate(address: a, deviceTemplateId: dtid, version: version, variantId: variant)
        case .setView(let a, let view):
            activeViewPerDevice[a] = view
            activeView = view
        case .unknown(let raw):
            addLog("Unknown command: \(raw)")
        }
    }

    private func handlePushTemplates(_ manifest: [ManifestEntry]) {
        let local = Set(store.localVersions().map { "\($0.id)\u{0}\($0.version)" })
        let missing = manifest.filter { !local.contains("\($0.id)\u{0}\($0.version)") }
        guard !missing.isEmpty else { return }
        forwardToServer(AgentEvent.templateRequest(ids: missing))
    }

    private func handleApplyTemplate(address: String, deviceTemplateId: String,
                                     version: String, variantId: String?) {
        guard let deviceTemplate = store.get(id: deviceTemplateId, version: version) else {
            gattAnalyserMode = true
            templateWarnings = ["device template \(deviceTemplateId)@\(version) not cached"]
            return
        }
        let refs = deviceTemplate["references"] as? [String: Any]
        let displayRef = (refs?["display"] as? String) ?? (deviceTemplate["display_template"] as? String)
        guard let ref = displayRef else {
            gattAnalyserMode = true
            templateWarnings = ["device template has no display reference"]
            return
        }
        let (refId, refVer) = parseTemplateRef(ref)
        let resolvedVer = refVer ?? store.localVersions()
            .filter { $0.id == refId }.map { $0.version }.max() ?? ""
        guard let displayTemplate = store.get(id: refId, version: resolvedVer) else {
            gattAnalyserMode = true
            templateWarnings = ["display template \(refId) not cached"]
            return
        }
        let renderer = TemplateRenderer(displayTemplate)
        activeRenderer = renderer
        activeRendererTemplate = displayTemplate
        let dv = renderer.defaultView(deviceTemplate)
        availableViews = renderer.availableViews(displayTemplate)
        let view = activeViewPerDevice[address] ?? dv
        activeViewPerDevice[address] = view
        activeView = view
        gattAnalyserMode = false
        templateWarnings = []
        forwardToServer(AgentEvent.templateApplied(address: address,
            deviceTemplateId: deviceTemplateId, version: version, variantId: variantId))
        addLog("Applied template \(deviceTemplateId)")
    }

    private func parseTemplateRef(_ ref: String) -> (String, String?) {
        let parts = ref.split(separator: "@", maxSplits: 1).map(String.init)
        let id = parts[0]
        guard parts.count == 2 else { return (id, nil) }
        let ver = parts[1].drop { "^~><= ".contains($0) }
        return (id, ver.isEmpty ? nil : String(ver))
    }

    // MARK: - BLE event handling

    private func handleBleEvent(_ json: String) {
        // Enrich/observe specific events, then forward everything to the broker.
        if let data = json.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let event = obj["event"] as? String {
            switch event {
            case "scan_result":
                if let addr = obj["address"] as? String, let name = obj["name"] as? String,
                   let rssi = obj["rssi"] as? Int {
                    upsertScan(ScanDevice(address: addr, name: name, rssi: rssi))
                }
            case "connected":
                if let addr = obj["address"] as? String { bleDevice = addr }
            case "services_discovered":
                autoSubscribeWeatherFlow(obj)
            case "notification":
                tryRenderNotification(obj)
            case "disconnected":
                handleDisconnected(obj)
            default:
                break
            }
        }
        forwardToServer(json)
    }

    private func upsertScan(_ d: ScanDevice) {
        if let i = scanResults.firstIndex(where: { $0.address == d.address }) {
            scanResults[i] = d
        } else {
            scanResults.append(d)
        }
        scanResults.sort { $0.name < $1.name }
    }

    private func autoSubscribeWeatherFlow(_ obj: [String: Any]) {
        guard let addr = obj["address"] as? String,
              let services = obj["services"] as? [[String: Any]] else { return }
        for svc in services {
            for ch in (svc["chars"] as? [[String: Any]] ?? []) {
                if let uuid = ch["uuid"] as? String, uuid.hasPrefix("961f0005") {
                    ble.subscribe(address: addr, char: WF_NOTIFY_CHAR)
                    return
                }
            }
        }
    }

    private func tryRenderNotification(_ obj: [String: Any]) {
        guard let addr = obj["address"] as? String,
              let char = obj["char"] as? String,
              let valueHex = obj["value"] as? String else { return }
        let bytes = Hex.toBytes(valueHex)
        let view = activeViewPerDevice[addr] ?? activeView
        let renderer = activeRenderer
        let frame: RenderedFrame
        if gattAnalyserMode || renderer == nil {
            frame = GattAnalyser.render(charUuid: char, bytes: bytes)
        } else {
            frame = renderer!.render(charUuid: char, bytes: bytes, view: view)
                ?? GattAnalyser.render(charUuid: char, bytes: bytes)
        }
        renderedFrame = frame
    }

    private func handleDisconnected(_ obj: [String: Any]) {
        // Clear-on-disconnect: prevents the next device rendering through this template.
        activeRenderer = nil
        activeRendererTemplate = nil
        activeViewPerDevice.removeAll()
        bleDevice = nil
        renderedFrame = nil
        gattAnalyserMode = false
        activeView = "raw"
        availableViews = ["raw"]
        templateWarnings = []
    }

    // MARK: - BLE UI actions

    func disconnectBle() {
        if let addr = bleDevice { ble.disconnect(address: addr) }
    }

    func startLocalScan() {
        isScanning = true
        scanResults.removeAll()
        ble.startScan(timeoutMs: 0, nameFilter: nil)
        localScanTimer?.invalidate()
        localScanTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.stopLocalScan() }
        }
    }

    func stopLocalScan() {
        isScanning = false
        localScanTimer?.invalidate(); localScanTimer = nil
        ble.stopScan()
    }

    func connectDevice(_ device: ScanDevice) {
        stopLocalScan()
        ble.connect(address: device.address)
    }

    func selectView(_ address: String, _ view: String) {
        activeViewPerDevice[address] = view
        activeView = view
        forwardToServer(AgentEvent.viewChanged(address: address, view: view))
    }

    // MARK: - Question actions

    func answerQuestion(_ reqId: String, _ value: Bool) {
        forwardToServer(AgentEvent.answer(reqId: reqId, value: value))
        pendingQuestions.removeAll { $0.reqId == reqId }
    }

    func dismissQuestion(_ reqId: String) {
        forwardToServer(AgentEvent.dismiss(reqId: reqId))
        pendingQuestions.removeAll { $0.reqId == reqId }
    }
}
```

- [ ] **Step 3: Build the app target**

Run:
```bash
xcodebuild -project BTBridgeAgent.xcodeproj -scheme BTBridgeAgent \
  -destination 'platform=iOS Simulator,name=iPhone 16' -configuration Debug build CODE_SIGNING_ALLOWED=NO
```
Expected: `BUILD SUCCEEDED`.

- [ ] **Step 4: Commit**

```bash
git add BTBridgeAgent/AgentViewModel.swift BTBridgeAgent/Prefs.swift
git commit -m "feat(ios): add agent view model wiring TCP<->BLE + template lifecycle"
```

---

### Task 14: SwiftUI views

**Files:**
- Modify: `BTBridgeAgent/Views/MainView.swift` (replace placeholder)
- Create: `BTBridgeAgent/Views/StatusRow.swift`, `ScanPanel.swift`, `TemplateDisplayPanel.swift`, `QuestionStack.swift`, `ServerPanel.swift`, `EventLogView.swift`

**Interfaces:**
- Consumes: `AgentViewModel`, `ScanDevice`, `ServerQuestion`, `RenderedFrame` (Task 13; `RenderedFrame`/`RenderedField` from core).
- Produces: a single-screen SwiftUI UI bound to `@StateObject var vm: AgentViewModel`.

- [ ] **Step 1: Implement `MainView.swift`**

```swift
import SwiftUI

struct MainView: View {
    @StateObject private var vm = AgentViewModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("BT Bridge").font(.title2).bold()
                StatusRow(vm: vm)
                if vm.bleDevice == nil {
                    ScanPanel(vm: vm)
                } else {
                    TemplateDisplayPanel(vm: vm)
                }
                if !vm.pendingQuestions.isEmpty {
                    QuestionStack(vm: vm)
                }
                ServerPanel(vm: vm)
                EventLogView(vm: vm)
            }
            .padding()
        }
    }
}
```

- [ ] **Step 2: Implement `StatusRow.swift`**

```swift
import SwiftUI

struct StatusRow: View {
    @ObservedObject var vm: AgentViewModel

    var body: some View {
        HStack(spacing: 12) {
            chip("Server", on: vm.serverConnected)
            chip(vm.bleDevice.map { "BLE: \(String($0.suffix(8)))" } ?? "BLE: idle",
                 on: vm.bleDevice != nil)
            Spacer()
            if vm.bleDevice != nil {
                Button("Disconnect BLE") { vm.disconnectBle() }
                    .foregroundColor(.red)
            }
        }
    }

    private func chip(_ label: String, on: Bool) -> some View {
        HStack(spacing: 6) {
            Circle().fill(on ? Color.green : Color.gray).frame(width: 8, height: 8)
            Text(label).font(.caption)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Color.secondary.opacity(0.15)).cornerRadius(8)
    }
}
```

- [ ] **Step 3: Implement `ScanPanel.swift`**

```swift
import SwiftUI

struct ScanPanel: View {
    @ObservedObject var vm: AgentViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("BLE Devices").font(.headline)
                Spacer()
                if vm.isScanning {
                    ProgressView().scaleEffect(0.8)
                    Button("Stop") { vm.stopLocalScan() }
                } else {
                    Button("Scan") { vm.startLocalScan() }
                }
            }
            if vm.scanResults.isEmpty {
                Text(vm.isScanning ? "Scanning…" : "Tap Scan to discover devices")
                    .font(.caption).foregroundColor(.secondary)
            } else {
                ForEach(vm.scanResults) { d in
                    Button { vm.connectDevice(d) } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(d.name)
                                Text(d.address).font(.system(.caption2, design: .monospaced))
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Text("\(d.rssi) dBm").font(.caption).foregroundColor(rssiColor(d.rssi))
                        }
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
            }
        }
    }

    private func rssiColor(_ rssi: Int) -> Color {
        if rssi >= -60 { return .green }
        if rssi >= -75 { return .orange }
        return .red
    }
}
```

- [ ] **Step 4: Implement `TemplateDisplayPanel.swift`**

```swift
import SwiftUI

struct TemplateDisplayPanel: View {
    @ObservedObject var vm: AgentViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Device Display").font(.headline)

            ForEach(vm.templateWarnings, id: \.self) { w in
                Text(w).font(.caption).padding(6)
                    .background(Color.yellow.opacity(0.3)).cornerRadius(6)
            }

            if vm.availableViews.count > 1 {
                HStack {
                    ForEach(vm.availableViews, id: \.self) { view in
                        Button(view) {
                            if let addr = vm.bleDevice { vm.selectView(addr, view) }
                        }
                        .font(.caption)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(view == vm.activeView ? Color.accentColor : Color.secondary.opacity(0.2))
                        .foregroundColor(view == vm.activeView ? .white : .primary)
                        .cornerRadius(12)
                    }
                }
            }

            if let frame = vm.renderedFrame {
                ForEach(frame.fields.filter { $0.display }, id: \.id) { f in
                    HStack {
                        Text(f.label)
                        Spacer()
                        Text(f.unit.isEmpty ? f.value : "\(f.value) \(f.unit)")
                            .font(.system(.body, design: .monospaced))
                    }
                }
                ForEach(frame.warnings, id: \.fieldId) { w in
                    Text("⚠︎ \(w.fieldId): \(w.message)").font(.caption2).foregroundColor(.orange)
                }
            } else {
                Text(vm.gattAnalyserMode ? "GATT Analyser — no template" : "Waiting for BLE data…")
                    .font(.caption).foregroundColor(.secondary)
            }
        }
    }
}
```

- [ ] **Step 5: Implement `QuestionStack.swift`**

```swift
import SwiftUI

struct QuestionStack: View {
    @ObservedObject var vm: AgentViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Questions from Server").font(.headline)
            ForEach(vm.pendingQuestions) { q in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(q.question)
                        Spacer()
                        Button { vm.dismissQuestion(q.reqId) } label: { Image(systemName: "xmark") }
                    }
                    HStack {
                        Button("Yes") { vm.answerQuestion(q.reqId, true) }
                            .buttonStyle(.borderedProminent)
                        Button("No") { vm.answerQuestion(q.reqId, false) }
                            .buttonStyle(.bordered)
                    }
                }
                .padding()
                .background(Color.secondary.opacity(0.1)).cornerRadius(10)
            }
        }
    }
}
```

- [ ] **Step 6: Implement `ServerPanel.swift`**

```swift
import SwiftUI

struct ServerPanel: View {
    @ObservedObject var vm: AgentViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Desktop Server").font(.headline)
            HStack {
                TextField("Broker IP", text: Binding(get: { vm.serverHost }, set: { vm.updateHost($0) }))
                    .textFieldStyle(.roundedBorder)
                    .disabled(vm.serverConnected)
                if !vm.ipHistory.isEmpty {
                    Menu {
                        ForEach(vm.ipHistory, id: \.self) { ip in
                            Button(ip) { vm.updateHostFromHistory(ip) }
                        }
                    } label: { Image(systemName: "clock.arrow.circlepath") }
                    .disabled(vm.serverConnected)
                }
            }
            HStack {
                TextField("Port", text: Binding(get: { vm.serverPort }, set: { vm.updatePort($0) }))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 90)
                    .keyboardType(.numberPad)
                    .disabled(vm.serverConnected)
                Spacer()
                if vm.serverConnected {
                    Button("Disconnect") { vm.disconnectServer() }
                } else {
                    Button("Connect") { vm.connectServer() }.buttonStyle(.borderedProminent)
                }
            }
        }
    }
}
```

- [ ] **Step 7: Implement `EventLogView.swift`**

```swift
import SwiftUI

struct EventLogView: View {
    @ObservedObject var vm: AgentViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Event Log").font(.headline)
                Spacer()
                Button("Clear") { vm.clearLog() }.font(.caption)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(vm.log.enumerated()), id: \.offset) { i, line in
                            Text(line).font(.system(.caption2, design: .monospaced))
                                .foregroundColor(color(for: line)).id(i)
                        }
                    }
                }
                .frame(height: 200)
                .onChange(of: vm.log.count) { _, _ in
                    if let last = vm.log.indices.last { proxy.scrollTo(last, anchor: .bottom) }
                }
            }
        }
    }

    private func color(for line: String) -> Color {
        if line.contains("ERROR") || line.contains("error") { return .red }
        if line.contains("Unknown") { return .orange }
        return .primary
    }
}
```

- [ ] **Step 8: Build the app target**

Run:
```bash
xcodebuild -project BTBridgeAgent.xcodeproj -scheme BTBridgeAgent \
  -destination 'platform=iOS Simulator,name=iPhone 16' -configuration Debug build CODE_SIGNING_ALLOWED=NO
```
Expected: `BUILD SUCCEEDED`.

- [ ] **Step 9: Commit**

```bash
git add BTBridgeAgent/Views
git commit -m "feat(ios): add SwiftUI UI (status, scan, display, questions, server, log)"
```

---

### Task 15: README update + final integration verification

**Files:**
- Modify: `README.md` (flip "Status: Not yet implemented")
- Modify: `CHANGELOG.md` (add an `[Unreleased]` entry — note: changelog prose only, no engine internals)

**Interfaces:**
- Consumes: the whole app.
- Produces: accurate docs + a recorded verification result.

- [ ] **Step 1: Run the full core test suite once more**

Run: `swift test`
Expected: PASS (all core tests).

- [ ] **Step 2: Build the app for the simulator**

Run:
```bash
xcodebuild -project BTBridgeAgent.xcodeproj -scheme BTBridgeAgent \
  -destination 'platform=iOS Simulator,name=iPhone 16' -configuration Debug build CODE_SIGNING_ALLOWED=NO
```
Expected: `BUILD SUCCEEDED`.

- [ ] **Step 3: Update README status**

In `README.md`, change the `**Status: Not yet implemented.**` block to reflect that the agent is implemented (core logic unit-tested; UI + BLE/TCP layers present), and that on-device BLE verification against real hardware (WeatherFlow Tactical, Niimbot) remains a manual step (CoreBluetooth has no Simulator BLE). Keep the existing implementation-guide content. Do NOT reference the bare domain `coldboreballistics.com`.

- [ ] **Step 4: Add a CHANGELOG entry**

Under `## [Unreleased]`, add user-facing prose (no engine internals, no DOPE-blend): note the iOS agent now implements the BT Bridge wire protocol, BLE operations via CoreBluetooth, and the template display runtime, at parity with the Android agent.

- [ ] **Step 5: Commit**

```bash
git add README.md CHANGELOG.md
git commit -m "docs(ios): mark agent implemented; note on-device BLE verification pending"
```

- [ ] **Step 6: Record the hardware-verification gap**

In the PR description (created by the finishing-a-development-branch step), explicitly state: core logic is unit-tested and the app compiles; real BLE scan/connect/notify against physical WeatherFlow/Niimbot hardware was NOT exercised (no device in the build environment) and is the required manual acceptance step before this can be relied upon in the field.

---

## Self-Review

**Spec coverage** (against PROTOCOL.md + the five-layer Android recon):
- Transport/framing → Tasks 1 (hex/uuid), 4 (framer), 11 (NWConnection). ✓
- Every command parsed → Task 2 (all 18 incl. register). ✓
- Every event emitted → Task 3 (all 16 incl. hello). ✓
- BLE ops (scan/connect/disconnect/discover/read/write/subscribe/unsubscribe) → Task 12. ✓
- Identity UUID map, power gating, name enrichment → Task 12 + 13. ✓
- Template store (regexes, traversal, cache, load) → Task 8. ✓
- Template renderer (raw/scale_offset/bitmask/enum/expr/formula, two-pass scaled-expr, US locale, bounds guard) → Task 7. ✓
- ExprParser grammar → Task 5. ✓
- GattAnalyser fallback → Task 6. ✓
- Template protocol handlers (push/data/apply/setview + request/applied/viewchanged) → Task 13. ✓
- WeatherFlow auto-subscribe + clear-on-disconnect + thread-safe rendering → Task 13 (main-actor isolation replaces @Volatile). ✓
- UI surface (status/scan/display/questions/server/log) + IP history + permissions → Tasks 10 (Info.plist), 13 (Prefs), 14 (views). ✓
- SemVer/version parity, bundle id → Task 10. ✓

**Deliberate deviations** (documented in Global Constraints, all intentional): capture agent_id; platform "ios"; real backpressure; setNotifyValue; real power-state gating; Codable auto-escaping.

**Placeholder scan:** every code step contains complete code; no TBD/TODO. Two implementer-judgment notes are explicitly flagged (Task 12 strict-concurrency `nameFilter` access; Task 10 `xcodegen` vs manual project) with a concrete default and the latitude to pick the variant that compiles — these are real engineering choices, not placeholders.

**Type consistency:** `RenderedFrame`/`RenderedField`/`FieldWarning`/`TemplateRef`/`ManifestEntry` defined once (Tasks 5, 2) and consumed unchanged downstream. `BrokerCommand`/`AgentEvent` names stable. `ScanDevice`/`ServerQuestion` defined in Task 13, used in Task 14. Store key scheme (`id\u{0}version`) consistent between Task 8 and Task 13's `handlePushTemplates`.

**Known caveat carried forward (not a gap):** on-device BLE is unverifiable in this environment — explicitly surfaced in Tasks 11/15 and the Global Constraints. This is the accepted limitation the user signed off on.
