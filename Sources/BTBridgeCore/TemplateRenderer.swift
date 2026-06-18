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
