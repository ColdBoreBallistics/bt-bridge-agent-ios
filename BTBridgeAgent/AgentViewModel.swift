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
        } else {
            addLog("unparseable BLE event: \(json)")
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
