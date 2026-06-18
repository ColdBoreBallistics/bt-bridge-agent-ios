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
