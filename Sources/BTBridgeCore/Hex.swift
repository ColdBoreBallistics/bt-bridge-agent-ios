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
