/// A typed map that keeps its keys in insertion order, for bridge parameters, results and DTO fields whose JSON key
/// order matters.
///
/// On the wire it is a JSON object, like `[Key: Value]`, and it maps to the same TypeScript type. Unlike a Swift
/// dictionary it keeps the page's key order, as Kotlin's `Map` (a `LinkedHashMap`) does:
///
/// * Decoding reads the entries in JSON order. Keys are converted like the keys of a `[Key: Value]`, so for an
///   integer key `"1"`, `"01"` and `"1.0"` all become `1`. A key that converts to one already present keeps the
///   first position and takes the last value, as `LinkedHashMap.put` does.
/// * Encoding writes the entries in stored order; integer and enum keys are written as strings.
///
/// `Key` should be `String`, a fixed-width integer or a `String`-raw-value enum: the key types the bridge can read
/// from a JSON object member name. Equality is order-sensitive. Use ``JSONObject`` for untyped JSON only.
///
/// ```swift
/// var scores: BridgeOrderedDictionary<String, Int> = ["b": 2, "a": 1]
/// scores["c"] = 3            // appends
/// scores["b"] = 20           // replaces in place
/// Array(scores.keys)         // ["b", "a", "c"]
/// ```
public struct BridgeOrderedDictionary<Key: Hashable, Value> {
    /// The keys, in insertion order.
    public private(set) var keys: [Key] = []
    /// The values, in the order of ``keys``.
    public private(set) var values: [Value] = []
    private var positions: [Key: Int] = [:]

    /// An empty dictionary.
    public init() {}

    /// Creates a dictionary from pairs in order. A repeated key keeps its first position and takes its last value.
    public init(_ elements: some Sequence<(Key, Value)>) {
        self.init()
        for (key, value) in elements { self[key] = value }
    }

    /// Creates a dictionary with the entries of `dictionary`, in the dictionary's (unspecified) iteration order.
    public init(_ dictionary: [Key: Value]) {
        self.init(dictionary.lazy.map { ($0.key, $0.value) })
    }

    /// The value for `key`, or `nil`.
    ///
    /// Setting a value for a new key appends the entry; setting it for an existing key replaces the value in place.
    /// Setting `nil` removes the entry.
    public subscript(key: Key) -> Value? {
        get { positions[key].map { values[$0] } }
        set {
            if let newValue {
                updateValue(newValue, forKey: key)
            } else {
                removeValue(forKey: key)
            }
        }
    }

    /// Sets `value` for `key`, keeping the position of an existing entry and appending a new one.
    ///
    /// - Returns: The value that was replaced, or `nil` if the key was new.
    @discardableResult
    public mutating func updateValue(_ value: Value, forKey key: Key) -> Value? {
        if let position = positions[key] {
            let old = values[position]
            values[position] = value
            return old
        }
        positions[key] = keys.count
        keys.append(key)
        values.append(value)
        return nil
    }

    /// Removes the entry for `key`; later entries move up one position.
    ///
    /// - Returns: The removed value, or `nil` if the key was not present.
    @discardableResult
    public mutating func removeValue(forKey key: Key) -> Value? {
        guard let position = positions.removeValue(forKey: key) else { return nil }
        keys.remove(at: position)
        let old = values.remove(at: position)
        for index in position..<keys.count { positions[keys[index]] = index }
        return old
    }

    /// The position of `key`, or `nil`.
    public func index(forKey key: Key) -> Int? { positions[key] }

    /// The entries as an unordered Swift dictionary.
    public var dictionary: [Key: Value] {
        Dictionary(uniqueKeysWithValues: zip(keys, values))
    }
}

extension BridgeOrderedDictionary: RandomAccessCollection {
    public typealias Element = (key: Key, value: Value)
    public typealias Index = Int
    public typealias Indices = Range<Int>

    public var startIndex: Int { 0 }
    public var endIndex: Int { keys.count }

    public subscript(position: Int) -> Element {
        (keys[position], values[position])
    }
}

extension BridgeOrderedDictionary: ExpressibleByDictionaryLiteral {
    /// Creates a dictionary from a literal, in source order. A repeated key keeps its first position and takes its
    /// last value.
    public init(dictionaryLiteral elements: (Key, Value)...) {
        self.init(elements)
    }
}

extension BridgeOrderedDictionary: Sendable where Key: Sendable, Value: Sendable {}

extension BridgeOrderedDictionary: Equatable where Value: Equatable {
    /// Two dictionaries are equal when they have the same entries in the same order.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.keys == rhs.keys && lhs.values == rhs.values
    }
}

extension BridgeOrderedDictionary: Hashable where Value: Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(keys)
        hasher.combine(values)
    }
}

extension BridgeOrderedDictionary: CustomStringConvertible {
    public var description: String {
        guard !isEmpty else { return "[:]" }
        let entries = zip(keys, values).map { "\(String(reflecting: $0)): \(String(reflecting: $1))" }
        return "[" + entries.joined(separator: ", ") + "]"
    }
}

// MARK: - Codec

extension BridgeOrderedDictionary: DecodableDictionaryMarker where Key: Decodable, Value: Decodable {
    static func decodeMembers(_ object: JSONObject, site: DecodingSite, path: [any CodingKey], coercion: Coercion)
        throws -> Self
    {
        var result = Self()
        result.keys.reserveCapacity(object.count)
        result.values.reserveCapacity(object.count)
        for (name, member) in object {
            let memberPath = path + [BridgeCodingKey(name)]
            let key = try ValueDecoding.unbox(
                .string(name), as: Key.self, site: site, path: memberPath, coercion: coercion)
            result[key] = try ValueDecoding.unbox(
                member, as: Value.self, site: site, path: memberPath, coercion: coercion)
        }
        return result
    }
}

extension BridgeOrderedDictionary: EncodableDictionaryMarker where Key: Encodable, Value: Encodable {
    func encodeMembers(path: [any CodingKey]) throws -> JSONValue {
        var object = JSONObject()
        for (key, value) in zip(keys, values) {
            let name = try ValueEncoding.keyString(ValueEncoding.box(key, path: path))
            object[name] = try ValueEncoding.box(value, path: path + [BridgeCodingKey(name)])
        }
        return .object(object)
    }
}

/// `Codable` for use outside the bridge codec (which handles the type directly). Member names are converted to
/// keys with the bridge's key rules; the entry order is the order in which the other decoder lists the keys.
extension BridgeOrderedDictionary: Decodable where Key: Decodable, Value: Decodable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: BridgeCodingKey.self)
        self.init()
        let coercion = Coercion(policy: .lenient)
        for name in container.allKeys {
            let key = try ValueDecoding.unbox(
                .string(name.stringValue), as: Key.self, site: .value, path: container.codingPath + [name],
                coercion: coercion)
            self[key] = try container.decode(Value.self, forKey: name)
        }
    }
}

extension BridgeOrderedDictionary: Encodable where Key: Encodable, Value: Encodable {
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: BridgeCodingKey.self)
        for (key, value) in zip(keys, values) {
            let name = try ValueEncoding.keyString(ValueEncoding.box(key, path: container.codingPath))
            try container.encode(value, forKey: BridgeCodingKey(name))
        }
    }
}
