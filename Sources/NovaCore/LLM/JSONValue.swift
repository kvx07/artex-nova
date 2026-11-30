import Foundation
#if canImport(CoreFoundation)
import CoreFoundation
#endif

/// Minimal JSON tree used for tool schemas and tool arguments.
public enum JSONValue: Codable, Sendable, Hashable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null; return }
        if let value = try? container.decode(Bool.self) { self = .bool(value); return }
        if let value = try? container.decode(Double.self) { self = .number(value); return }
        if let value = try? container.decode(String.self) { self = .string(value); return }
        if let value = try? container.decode([JSONValue].self) { self = .array(value); return }
        if let value = try? container.decode([String: JSONValue].self) { self = .object(value); return }
        self = .null
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    public var stringValue: String? {
        switch self {
        case .string(let value): return value
        case .number(let value): return value == value.rounded() ? String(Int64(value)) : String(value)
        case .bool(let value): return String(value)
        default: return nil
        }
    }

    public var intValue: Int? { stringValue.flatMap(Int.init) }
    public var doubleValue: Double? { stringValue.flatMap(Double.init) }
    public var boolValue: Bool? {
        switch self {
        case .bool(let v): return v
        case .string(let v): return ["true", "1", "yes"].contains(v.lowercased())
        case .number(let v): return v != 0
        default: return nil
        }
    }
    public var arrayValue: [JSONValue]? {
        if case .array(let v) = self { return v }
        return nil
    }
    public var objectValue: [String: JSONValue]? {
        if case .object(let v) = self { return v }
        return nil
    }

    public subscript(key: String) -> JSONValue? { objectValue?[key] }

    /// JSON booleans arrive as `NSNumber`. CoreFoundation can tell them from
    /// real numbers; Windows Foundation has no `CFBoolean`.
    private static func isJSONBoolean(_ value: NSNumber) -> Bool {
        #if canImport(CoreFoundation)
        return CFGetTypeID(value) == CFBooleanGetTypeID()
        #else
        let encoding = String(cString: value.objCType)
        return encoding == "c" || encoding == "B"
        #endif
    }

    public static func from(_ any: Any) -> JSONValue {
        switch any {
        case is NSNull: return .null
        case let value as Bool: return .bool(value)
        case let value as Int: return .number(Double(value))
        case let value as Double: return .number(value)
        case let value as NSNumber:
            if Self.isJSONBoolean(value) { return .bool(value.boolValue) }
            return .number(value.doubleValue)
        case let value as String: return .string(value)
        case let value as [Any]: return .array(value.map { JSONValue.from($0) })
        case let value as [String: Any]: return .object(value.mapValues { JSONValue.from($0) })
        default: return .string("\(any)")
        }
    }

    public var jsonText: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(self) else { return "{}" }
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    public var prettyText: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]
        guard let data = try? encoder.encode(self) else { return "{}" }
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    public static func parse(_ text: String) -> JSONValue {
        guard let data = text.data(using: .utf8) else { return .null }
        return (try? JSONDecoder().decode(JSONValue.self, from: data)) ?? .null
    }

    public var foundationObject: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let v): return v
        case .number(let v): return v
        case .string(let v): return v
        case .array(let v): return v.map { $0.foundationObject }
        case .object(let v): return v.mapValues { $0.foundationObject }
        }
    }
}
