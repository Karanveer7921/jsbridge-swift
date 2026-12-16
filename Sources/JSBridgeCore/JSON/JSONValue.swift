/// An exact JSON value.
///
/// Whole numbers that fit in `Int64` are kept exactly as ``int(_:)``; every other number is a ``double(_:)``.
/// A literal such as `1.0` parses as `.double(1.0)` but still decodes into integer parameters, because its value
/// is whole. Doubles must be finite: ``JSONValue/serialized()`` throws for NaN and infinity, and the parser
/// never produces them.
///
/// Objects keep their keys in insertion order (``JSONObject``), so encoded output is deterministic. Equality of
/// objects ignores key order. `.int(1)` and `.double(1.0)` are different values.
public enum JSONValue: Sendable, Hashable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object(JSONObject)
}

extension JSONValue {
    /// `true` for ``null``.
    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    /// The string payload, if this is a ``string(_:)``.
    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    /// The boolean payload, if this is a ``bool(_:)``.
    public var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    /// The elements, if this is an ``array(_:)``.
    public var arrayValue: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    /// The members, if this is an ``object(_:)``.
    public var objectValue: JSONObject? {
        if case .object(let o) = self { return o }
        return nil
    }

    /// The numeric value as a `Double`, if this is a number.
    public var doubleValue: Double? {
        switch self {
        case .int(let i): return Double(i)
        case .double(let d): return d
        default: return nil
        }
    }

    /// Member lookup for objects; `nil` for missing keys and for non-objects.
    public subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    /// Element lookup for arrays; `nil` when out of bounds or not an array.
    public subscript(index: Int) -> JSONValue? {
        if case .array(let a) = self, a.indices.contains(index) { return a[index] }
        return nil
    }

    /// A short description of the value's kind, used in error messages (`an array`, `string "x"`, `2.5`).
    var kindDescription: String {
        switch self {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .int(let i): return String(i)
        case .double(let d): return JavaNumberFormat.string(d)
        case .string(let s): return "string \"\(s.prefix(64))\""
        case .array: return "an array"
        case .object: return "an object"
        }
    }
}

// MARK: - Literals

extension JSONValue: ExpressibleByNilLiteral {
    public init(nilLiteral: ()) { self = .null }
}

extension JSONValue: ExpressibleByBooleanLiteral {
    public init(booleanLiteral value: Bool) { self = .bool(value) }
}

extension JSONValue: ExpressibleByIntegerLiteral {
    public init(integerLiteral value: Int64) { self = .int(value) }
}

extension JSONValue: ExpressibleByFloatLiteral {
    public init(floatLiteral value: Double) { self = .double(value) }
}

extension JSONValue: ExpressibleByStringLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
}

extension JSONValue: ExpressibleByArrayLiteral {
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
}

extension JSONValue: ExpressibleByDictionaryLiteral {
    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        var object = JSONObject()
        for (key, value) in elements { object[key] = value }
        self = .object(object)
    }
}

// MARK: - Codable

extension JSONValue: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? container.decode(Int64.self) {
            self = .int(i)
        } else if let d = try? container.decode(Double.self) {
            self = .double(d)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let a = try? container.decode([JSONValue].self) {
            self = .array(a)
        } else {
            self = .object(try container.decode(JSONObject.self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let b): try container.encode(b)
        case .int(let i): try container.encode(i)
        case .double(let d): try container.encode(d)
        case .string(let s): try container.encode(s)
        case .array(let a): try container.encode(a)
        case .object(let o): try container.encode(o)
        }
    }
}

extension JSONValue: CustomStringConvertible {
    /// Compact JSON text. Non-finite doubles are written as `null` here; use ``serialized()`` to get an error.
    public var description: String {
        JSONWriter.write(self, nonFinite: .null)
    }
}

extension JSONValue {
    /// Parses standard JSON text (RFC 8259) without recursion.
    ///
    /// - Parameter maxDepth: maximum `{`/`[` nesting, counting the outermost container as 1.
    /// - Throws: ``JSONParseError`` for malformed input, numbers outside the `Double` range, or nesting deeper
    ///   than `maxDepth`.
    public static func parse(_ text: String, maxDepth: Int = BridgeConstants.maxNestingDepth) throws(JSONParseError)
        -> JSONValue
    {
        try JSONParser.parse(text, maxDepth: maxDepth)
    }

    /// Compact JSON text, written without recursion.
    ///
    /// - Throws: ``BridgeError`` with code `SERIALIZATION_ERROR` if the value contains NaN or infinity.
    public func serialized() throws(BridgeError) -> String {
        try JSONWriter.write(self)
    }
}
