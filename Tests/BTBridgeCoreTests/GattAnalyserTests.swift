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
