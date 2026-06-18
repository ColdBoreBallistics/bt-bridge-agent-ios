import Foundation

public struct RenderedField: Equatable, Sendable {
    public let id: String
    public let label: String
    public let value: String
    public let unit: String
    public let display: Bool
    public init(id: String, label: String, value: String, unit: String = "", display: Bool = true) {
        self.id = id; self.label = label; self.value = value; self.unit = unit; self.display = display
    }
}

public struct FieldWarning: Equatable, Sendable {
    public let fieldId: String
    public let message: String
    public init(fieldId: String, message: String) { self.fieldId = fieldId; self.message = message }
}

public struct RenderedFrame: Equatable, Sendable {
    public let charUuid: String
    public let view: String
    public let fields: [RenderedField]
    public let warnings: [FieldWarning]
    public init(charUuid: String, view: String, fields: [RenderedField], warnings: [FieldWarning]) {
        self.charUuid = charUuid; self.view = view; self.fields = fields; self.warnings = warnings
    }
}

public struct TemplateRef: Equatable, Sendable {
    public let id: String
    public let version: String
    public init(id: String, version: String) { self.id = id; self.version = version }
}
