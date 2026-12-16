import Foundation

/// Encodes `Encodable` values into ``JSONValue`` with the bridge's rules.
///
/// * `Date` → ISO-8601 UTC string with `Z` and 0 or 3 fraction digits, truncated to milliseconds.
/// * `Float` → its own shortest text (`0.1` stays `0.1`), not the widened `Double`.
/// * NaN and infinity → ``BridgeError`` with code `SERIALIZATION_ERROR`.
/// * `nil` DTO properties are omitted (synthesised `encodeIfPresent`); a top-level `nil` is `null`.
/// * String enums → raw value. Dictionary keys of any type → strings (`[1: "a"]` → `{"1":"a"}`).
/// * `URL` → `absoluteString`. Arrays and sets → arrays (set order is unspecified).
public struct BridgeValueEncoder: Sendable {
    public init() {}

    public func encode<T: Encodable>(_ value: T) throws(BridgeError) -> JSONValue {
        do {
            return try ValueEncoding.box(value, path: [])
        } catch let error as BridgeError {
            throw error
        } catch let EncodingError.invalidValue(_, context) {
            throw .serialization(context.debugDescription)
        } catch {
            throw .serialization("Cannot encode value of type \(String(describing: T.self)): \(error)")
        }
    }
}

/// Dictionaries are encoded as JSON objects with stringified keys, whatever their key type.
protocol EncodableDictionaryMarker {
    func encodeMembers(path: [any CodingKey]) throws -> JSONValue
}

extension Dictionary: EncodableDictionaryMarker where Key: Encodable, Value: Encodable {
    func encodeMembers(path: [any CodingKey]) throws -> JSONValue {
        var members: [String: JSONValue] = [:]
        for (key, value) in self {
            let name = try ValueEncoding.keyString(ValueEncoding.box(key, path: path))
            members[name] = try ValueEncoding.box(value, path: path + [BridgeCodingKey(name)])
        }
        return .object(JSONObject(members))
    }
}

enum ValueEncoding {
    static func box<T: Encodable>(_ value: T, path: [any CodingKey]) throws -> JSONValue {
        switch value {
        case let json as JSONValue: return json
        case let s as String: return .string(s)
        case let b as Bool: return .bool(b)
        case let d as Double:
            guard d.isFinite else { throw BridgeError.nonFinite(d) }
            return .double(d)
        case let f as Float:
            guard f.isFinite else { throw BridgeError.nonFinite(Double(f)) }
            return .double(Double(f.description) ?? Double(f))
        case let i as Int: return .int(Int64(i))
        case let i as Int8: return .int(Int64(i))
        case let i as Int16: return .int(Int64(i))
        case let i as Int32: return .int(Int64(i))
        case let i as Int64: return .int(i)
        case let i as UInt: return integer(i)
        case let i as UInt8: return .int(Int64(i))
        case let i as UInt16: return .int(Int64(i))
        case let i as UInt32: return .int(Int64(i))
        case let i as UInt64: return integer(i)
        case let date as Date: return .string(ISO8601.format(date))
        case let url as URL: return .string(url.absoluteString)
        case let dictionary as any EncodableDictionaryMarker: return try dictionary.encodeMembers(path: path)
        default:
            let node = EncodingNode()
            try value.encode(to: ValueEncoderImpl(node: node, codingPath: path))
            return node.resolve()
        }
    }

    private static func integer<T: UnsignedInteger>(_ value: T) -> JSONValue {
        if let exact = Int64(exactly: value) { return .int(exact) }
        return .double(Double(value))
    }

    static func keyString(_ key: JSONValue) throws -> String {
        switch key {
        case .string(let s): return s
        case .int(let i): return String(i)
        case .double(let d): return JavaNumberFormat.string(d)
        case .bool(let b): return b ? "true" : "false"
        default: throw BridgeError.serialization("Unsupported map key \(key.kindDescription)")
        }
    }
}

/// A mutable tree built while encoding; resolved into a ``JSONValue`` at the end.
final class EncodingNode {
    enum Content {
        case empty
        case value(JSONValue)
        case array([EncodingNode])
        case object(keys: [String], members: [String: EncodingNode])
    }

    var content: Content = .empty

    init() {}

    init(_ value: JSONValue) {
        content = .value(value)
    }

    func becomeObject() {
        if case .object = content { return }
        content = .object(keys: [], members: [:])
    }

    func becomeArray() {
        if case .array = content { return }
        content = .array([])
    }

    func set(_ key: String, _ node: EncodingNode) {
        becomeObject()
        guard case .object(var keys, var members) = content else { return }
        if members.updateValue(node, forKey: key) == nil { keys.append(key) }
        content = .object(keys: keys, members: members)
    }

    func append(_ node: EncodingNode) {
        becomeArray()
        guard case .array(var nodes) = content else { return }
        nodes.append(node)
        content = .array(nodes)
    }

    func resolve() -> JSONValue {
        switch content {
        case .empty: return .object(JSONObject())
        case .value(let value): return value
        case .array(let nodes): return .array(nodes.map { $0.resolve() })
        case .object(let keys, let members):
            var object = JSONObject()
            for key in keys { object[key] = members[key]?.resolve() ?? .null }
            return .object(object)
        }
    }
}

final class ValueEncoderImpl: Encoder, SingleValueEncodingContainer {
    let node: EncodingNode
    let codingPath: [any CodingKey]

    var userInfo: [CodingUserInfoKey: Any] { [:] }

    init(node: EncodingNode, codingPath: [any CodingKey]) {
        self.node = node
        self.codingPath = codingPath
    }

    func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
        node.becomeObject()
        return KeyedEncodingContainer(KeyedContainer<Key>(node: node, codingPath: codingPath))
    }

    func unkeyedContainer() -> any UnkeyedEncodingContainer {
        node.becomeArray()
        return UnkeyedContainer(node: node, codingPath: codingPath)
    }

    func singleValueContainer() -> any SingleValueEncodingContainer { self }

    func encodeNil() throws { node.content = .value(.null) }

    func encode<T: Encodable>(_ value: T) throws {
        node.content = .value(try ValueEncoding.box(value, path: codingPath))
    }

    func encode(_ value: Bool) throws { try encodeAny(value) }
    func encode(_ value: String) throws { try encodeAny(value) }
    func encode(_ value: Double) throws { try encodeAny(value) }
    func encode(_ value: Float) throws { try encodeAny(value) }
    func encode(_ value: Int) throws { try encodeAny(value) }
    func encode(_ value: Int8) throws { try encodeAny(value) }
    func encode(_ value: Int16) throws { try encodeAny(value) }
    func encode(_ value: Int32) throws { try encodeAny(value) }
    func encode(_ value: Int64) throws { try encodeAny(value) }
    func encode(_ value: UInt) throws { try encodeAny(value) }
    func encode(_ value: UInt8) throws { try encodeAny(value) }
    func encode(_ value: UInt16) throws { try encodeAny(value) }
    func encode(_ value: UInt32) throws { try encodeAny(value) }
    func encode(_ value: UInt64) throws { try encodeAny(value) }

    private func encodeAny<T: Encodable>(_ value: T) throws {
        node.content = .value(try ValueEncoding.box(value, path: codingPath))
    }
}

private struct KeyedContainer<Key: CodingKey>: KeyedEncodingContainerProtocol {
    let node: EncodingNode
    let codingPath: [any CodingKey]

    mutating func encodeNil(forKey key: Key) throws {
        node.set(key.stringValue, EncodingNode(.null))
    }

    mutating func encode<T: Encodable>(_ value: T, forKey key: Key) throws {
        try put(value, key)
    }

    private func put<T: Encodable>(_ value: T, _ key: Key) throws {
        node.set(key.stringValue, EncodingNode(try ValueEncoding.box(value, path: codingPath + [key])))
    }

    mutating func encode(_ value: Bool, forKey key: Key) throws { try put(value, key) }
    mutating func encode(_ value: String, forKey key: Key) throws { try put(value, key) }
    mutating func encode(_ value: Double, forKey key: Key) throws { try put(value, key) }
    mutating func encode(_ value: Float, forKey key: Key) throws { try put(value, key) }
    mutating func encode(_ value: Int, forKey key: Key) throws { try put(value, key) }
    mutating func encode(_ value: Int8, forKey key: Key) throws { try put(value, key) }
    mutating func encode(_ value: Int16, forKey key: Key) throws { try put(value, key) }
    mutating func encode(_ value: Int32, forKey key: Key) throws { try put(value, key) }
    mutating func encode(_ value: Int64, forKey key: Key) throws { try put(value, key) }
    mutating func encode(_ value: UInt, forKey key: Key) throws { try put(value, key) }
    mutating func encode(_ value: UInt8, forKey key: Key) throws { try put(value, key) }
    mutating func encode(_ value: UInt16, forKey key: Key) throws { try put(value, key) }
    mutating func encode(_ value: UInt32, forKey key: Key) throws { try put(value, key) }
    mutating func encode(_ value: UInt64, forKey key: Key) throws { try put(value, key) }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type, forKey key: Key)
        -> KeyedEncodingContainer<NestedKey>
    {
        let child = EncodingNode()
        child.becomeObject()
        node.set(key.stringValue, child)
        return KeyedEncodingContainer(KeyedContainer<NestedKey>(node: child, codingPath: codingPath + [key]))
    }

    mutating func nestedUnkeyedContainer(forKey key: Key) -> any UnkeyedEncodingContainer {
        let child = EncodingNode()
        child.becomeArray()
        node.set(key.stringValue, child)
        return UnkeyedContainer(node: child, codingPath: codingPath + [key])
    }

    mutating func superEncoder() -> any Encoder {
        let child = EncodingNode()
        node.set("super", child)
        return ValueEncoderImpl(node: child, codingPath: codingPath + [BridgeCodingKey("super")])
    }

    mutating func superEncoder(forKey key: Key) -> any Encoder {
        let child = EncodingNode()
        node.set(key.stringValue, child)
        return ValueEncoderImpl(node: child, codingPath: codingPath + [key])
    }
}

private struct UnkeyedContainer: UnkeyedEncodingContainer {
    let node: EncodingNode
    let codingPath: [any CodingKey]
    private(set) var count = 0

    init(node: EncodingNode, codingPath: [any CodingKey]) {
        self.node = node
        self.codingPath = codingPath
    }

    private mutating func nextPath() -> [any CodingKey] {
        defer { count += 1 }
        return codingPath + [BridgeCodingKey(index: count)]
    }

    mutating func encodeNil() throws {
        _ = nextPath()
        node.append(EncodingNode(.null))
    }

    mutating func encode<T: Encodable>(_ value: T) throws {
        try put(value)
    }

    private mutating func put<T: Encodable>(_ value: T) throws {
        let path = nextPath()
        node.append(EncodingNode(try ValueEncoding.box(value, path: path)))
    }

    mutating func encode(_ value: Bool) throws { try put(value) }
    mutating func encode(_ value: String) throws { try put(value) }
    mutating func encode(_ value: Double) throws { try put(value) }
    mutating func encode(_ value: Float) throws { try put(value) }
    mutating func encode(_ value: Int) throws { try put(value) }
    mutating func encode(_ value: Int8) throws { try put(value) }
    mutating func encode(_ value: Int16) throws { try put(value) }
    mutating func encode(_ value: Int32) throws { try put(value) }
    mutating func encode(_ value: Int64) throws { try put(value) }
    mutating func encode(_ value: UInt) throws { try put(value) }
    mutating func encode(_ value: UInt8) throws { try put(value) }
    mutating func encode(_ value: UInt16) throws { try put(value) }
    mutating func encode(_ value: UInt32) throws { try put(value) }
    mutating func encode(_ value: UInt64) throws { try put(value) }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type)
        -> KeyedEncodingContainer<NestedKey>
    {
        let path = nextPath()
        let child = EncodingNode()
        child.becomeObject()
        node.append(child)
        return KeyedEncodingContainer(KeyedContainer<NestedKey>(node: child, codingPath: path))
    }

    mutating func nestedUnkeyedContainer() -> any UnkeyedEncodingContainer {
        let path = nextPath()
        let child = EncodingNode()
        child.becomeArray()
        node.append(child)
        return UnkeyedContainer(node: child, codingPath: path)
    }

    mutating func superEncoder() -> any Encoder {
        let path = nextPath()
        let child = EncodingNode()
        node.append(child)
        return ValueEncoderImpl(node: child, codingPath: path)
    }
}
