import Foundation

/// A loosely typed JSON value. Open WebUI's chat payloads (history, output items,
/// sources) change shape between releases, so they are kept as raw JSON and read
/// through the accessors below instead of strict Codable models.
enum JSONValue: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    nonisolated init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        // Every failed attempt throws (and builds) a DecodingError, so the kinds are tried in the order
        // they are most common in chat payloads: a string costs no failed attempt, an object one, a number
        // two, an array three. Objects and arrays are recognised by opening their container, then decoded
        // as before. A JSON true/false never decodes as a Double, nor a number as a Bool.
        if c.decodeNil() { self = .null }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if (try? decoder.container(keyedBy: AnyKey.self)) != nil { self = .object(try c.decode([String: JSONValue].self)) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if (try? decoder.unkeyedContainer()) != nil { self = .array(try c.decode([JSONValue].self)) }
        else { self = .bool(try c.decode(Bool.self)) }
    }

    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        nonisolated init(stringValue: String) { self.stringValue = stringValue }
        nonisolated init?(intValue: Int) { nil }
    }

    /// Parses JSON data in one pass with JSONSerialization (no thrown errors per node), giving the same
    /// value as decoding a JSONValue with JSONDecoder. Data JSONSerialization refuses goes through
    /// JSONDecoder, so the result or the error is the decoder's.
    nonisolated static func parse(_ data: Data) throws -> JSONValue {
        if let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
            return from(object)
        }
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }

    nonisolated func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    nonisolated subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    nonisolated subscript(index: Int) -> JSONValue? {
        if case .array(let a) = self, a.indices.contains(index) { return a[index] }
        return nil
    }

    nonisolated var string: String? {
        switch self {
        case .string(let s): return s
        case .number(let n):
            if let i = Int(exactly: n) { return String(i) }
            return String(n)
        default: return nil
        }
    }
    nonisolated var double: Double? { if case .number(let n) = self { return n }; return nil }
    /// The number truncated toward zero, or nil when it doesn't fit in an Int (or is NaN/infinite).
    nonisolated var int: Int? { double.flatMap { $0.isFinite ? Int(exactly: $0.rounded(.towardZero)) : nil } }
    nonisolated var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    nonisolated var array: [JSONValue]? { if case .array(let a) = self { return a }; return nil }
    nonisolated var object: [String: JSONValue]? { if case .object(let o) = self { return o }; return nil }
    nonisolated var isNull: Bool { if case .null = self { return true }; return false }

    /// Builds a JSONValue from Foundation objects (JSONSerialization output or literals).
    nonisolated static func from(_ any: Any?) -> JSONValue {
        switch any {
        case nil, is NSNull: return .null
        // NSNumber before Bool: an NSNumber holding 0 or 1 also casts to Bool, so only
        // a CFBoolean (JSON true/false, or a bridged Swift Bool) becomes .bool.
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return .bool(n.boolValue) }
            return .number(n.doubleValue)
        case let b as Bool: return .bool(b)
        case let s as String: return .string(s)
        case let a as [Any]: return .array(a.map { from($0) })
        case let o as [String: Any]: return .object(o.mapValues { from($0) })
        case let j as JSONValue: return j
        default: return .null
        }
    }

    nonisolated var foundation: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .number(let n): return n
        case .string(let s): return s
        case .array(let a): return a.map(\.foundation)
        case .object(let o): return o.mapValues(\.foundation)
        }
    }
}

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByNilLiteral,
    ExpressibleByDictionaryLiteral, ExpressibleByArrayLiteral, ExpressibleByIntegerLiteral {
    nonisolated init(stringLiteral value: String) { self = .string(value) }
    nonisolated init(booleanLiteral value: Bool) { self = .bool(value) }
    nonisolated init(nilLiteral: ()) { self = .null }
    nonisolated init(integerLiteral value: Int) { self = .number(Double(value)) }
    nonisolated init(dictionaryLiteral elements: (String, JSONValue)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { $1 }))
    }
    nonisolated init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
}
