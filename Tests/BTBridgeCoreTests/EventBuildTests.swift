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
