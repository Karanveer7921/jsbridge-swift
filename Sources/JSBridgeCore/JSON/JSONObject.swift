/// The members of a JSON object, in insertion order.
///
/// Setting an existing key replaces its value and keeps its position (the parser therefore keeps the last of
/// duplicate keys at the position of the first). Equality and hashing ignore key order.
public struct JSONObject: Sendable, Hashable {
    private var orderedKeys: [String] = []
    private var storage: [String: JSONValue] = [:]

    public init() {}

    /// Creates an object from a dictionary. Keys are sorted so the result is deterministic.
    public init(_ dictionary: [String: JSONValue]) {
        orderedKeys = dictionary.keys.sorted()
        storage = dictionary
    }

    /// Keys in insertion order.
    public var keys: [String] { orderedKeys }

    public var count: Int { orderedKeys.count }

    public var isEmpty: Bool { orderedKeys.isEmpty }

    /// The members as an unordered dictionary.
    public var dictionary: [String: JSONValue] { storage }

    public subscript(key: String) -> JSONValue? {
        get { storage[key] }
        set {
            if let newValue {
                if storage.updateValue(newValue, forKey: key) == nil { orderedKeys.append(key) }
            } else if storage.removeValue(forKey: key) != nil {
                orderedKeys.removeAll { $0 == key }
            }
        }
    }

    /// The member at `index` in insertion order.
    func member(at index: Int) -> (key: String, value: JSONValue) {
        let key = orderedKeys[index]
        return (key, storage[key] ?? .null)
    }

    public static func == (lhs: JSONObject, rhs: JSONObject) -> Bool {
        lhs.storage == rhs.storage
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(storage)
    }
}

extension JSONObject: Sequence {
    public struct Iterator: IteratorProtocol {
        fileprivate let object: JSONObject
        fileprivate var index = 0

        public mutating func next() -> (key: String, value: JSONValue)? {
            guard index < object.count else { return nil }
            defer { index += 1 }
            return object.member(at: index)
        }
    }

    public func makeIterator() -> Iterator {
        Iterator(object: self)
    }

    public var underestimatedCount: Int { count }
}

extension JSONObject: ExpressibleByDictionaryLiteral {
    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        self.init()
        for (key, value) in elements { self[key] = value }
    }
}

extension JSONObject: Codable {
    private struct MemberKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: MemberKey.self)
        self.init()
        for key in container.allKeys {
            self[key.stringValue] = try container.decode(JSONValue.self, forKey: key)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: MemberKey.self)
        for (key, value) in self {
            try container.encode(value, forKey: MemberKey(stringValue: key))
        }
    }
}
