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
