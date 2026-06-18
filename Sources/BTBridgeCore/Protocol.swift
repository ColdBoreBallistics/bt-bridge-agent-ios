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
