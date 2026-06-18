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
