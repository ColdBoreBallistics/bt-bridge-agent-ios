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
