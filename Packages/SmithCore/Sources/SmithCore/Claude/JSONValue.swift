import Foundation

/// A JSON value. Content blocks from Claude are kept in this form and sent back
/// unchanged (thinking blocks must be replayed exactly as received).
public enum JSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let boolValue = try? container.decode(Bool.self) { self = .bool(boolValue) }
        else if let numberValue = try? container.decode(Double.self) { self = .number(numberValue) }
        else if let stringValue = try? container.decode(String.self) { self = .string(stringValue) }
        else if let elements = try? container.decode([JSONValue].self) { self = .array(elements) }
        else { self = .object(try container.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let boolValue): try container.encode(boolValue)
        case .number(let numberValue):
            if numberValue.rounded() == numberValue, abs(numberValue) < 1e15 { try container.encode(Int64(numberValue)) } else { try container.encode(numberValue) }
        case .string(let stringValue): try container.encode(stringValue)
        case .array(let elements): try container.encode(elements)
        case .object(let fields): try container.encode(fields)
        }
    }

    public subscript(key: String) -> JSONValue? {
        if case .object(let fields) = self { return fields[key] }
        return nil
    }

    public var string: String? { if case .string(let stringValue) = self { return stringValue }; return nil }
    public var double: Double? { if case .number(let numberValue) = self { return numberValue }; return nil }
    /// The whole part, or nil when it isn't a number an Int can hold (NaN, infinity, 1e30):
    /// `Int(_:)` would stop the app on those, and these values come from outside.
    public var int: Int? { double.flatMap { Int(exactly: $0.rounded(.towardZero)) } }
    public var bool: Bool? { if case .bool(let boolValue) = self { return boolValue }; return nil }
    public var array: [JSONValue]? { if case .array(let elements) = self { return elements }; return nil }
    public var object: [String: JSONValue]? { if case .object(let fields) = self { return fields }; return nil }

    public static func parse(_ data: Data) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: data)
    }

    public func encoded(sortedKeys: Bool = true) throws -> Data {
        let encoder = JSONEncoder()
        // Like JavaScript's JSON.stringify: "/" stays as it is
        encoder.outputFormatting = sortedKeys ? [.sortedKeys, .withoutEscapingSlashes] : [.withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// Compact JSON text, keys sorted so the same value always encodes the same
    /// way (keeps the prompt cache prefix stable).
    public var jsonText: String {
        (try? encoded()).flatMap { String(data: $0, encoding: .utf8) } ?? "null"
    }
}

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral,
    ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByFloatLiteral, ExpressibleByNilLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(floatLiteral value: Double) { self = .number(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { _, latest in latest }))
    }
    public init(nilLiteral: ()) { self = .null }
}
