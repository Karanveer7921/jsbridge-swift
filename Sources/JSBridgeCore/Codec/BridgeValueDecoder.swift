import Foundation

/// Decodes `Decodable` values from ``JSONValue`` with the bridge's conversion rules.
///
/// The rules match the Kotlin host and apply at every level: parameters, `set` values, DTO fields, collection
/// elements, map keys and map values.
///
/// * `String` accepts strings, numbers (Kotlin/Java number text, `1e21` → `"1.0E21"`) and booleans.
/// * Integers accept whole numbers in range, and numeric strings (`"7"`, `"+7"`, `"7.0"`, `"1e2"`).
/// * `Double`/`Float` accept numbers and numeric strings; `Bool` accepts booleans and `"true"`/`"false"` in
///   any case.
/// * `Date` accepts ISO-8601 strings.
/// * `String`-backed `CaseIterable` enums accept the raw (wire) value and the case name.
/// * `[K: V]` is a JSON object; keys are converted like values of type `K` (`"01"` → `1`).
///
/// Inside DTOs two forms are rejected, as on Kotlin: integer fields reject numeric strings with a sign `+` or a
/// decimal point (`"3.0"`), and enum fields accept only the wire name.
public struct BridgeValueDecoder: Sendable {
    let coercion: Coercion

    public init() {
        self.init(policy: .lenient)
    }

    init(policy: CoercionPolicy) {
        coercion = Coercion(policy: policy)
    }

    /// Decodes `type` from `value` as a parameter-level value.
    ///
    /// - Throws: ``BridgeError`` with code `INVALID_REQUEST`.
    ///   A value containing NaN or infinity anywhere (from an out-of-range literal such as `1e400`) is rejected
    ///   as a whole, even in members the target type ignores, as on Kotlin.
    public func decode<T: Decodable>(_ type: T.Type, from value: JSONValue) throws(BridgeError) -> T {
        if let bad = ValueDecoding.firstNonFinite(in: value) {
            throw .invalidArgument(BridgeError.nonFinite(bad).message)
        }
        do {
            return try ValueDecoding.unbox(value, as: type, site: .value, path: [], coercion: coercion)
        } catch {
            throw ValueDecoding.bridgeError(error)
        }
    }
}

// MARK: - Type markers

/// Lets the decoder build `nil` for any `Optional` without knowing its wrapped type.
protocol OptionalMarker {
    static var noneValue: Self { get }
}

extension Optional: OptionalMarker {
    static var noneValue: Self { nil }
}

/// Collections whose own decoding is only a loop over elements (no "Cannot decode" wrapping).
protocol CollectionMarker {}
extension Array: CollectionMarker {}
extension Set: CollectionMarker {}
extension ContiguousArray: CollectionMarker {}

/// Dictionaries are decoded from JSON objects with converted keys, whatever their key type.
protocol DecodableDictionaryMarker {
    static func decodeMembers(_ object: JSONObject, site: DecodingSite, path: [any CodingKey], coercion: Coercion)
        throws -> Self
}

extension Dictionary: DecodableDictionaryMarker where Key: Decodable, Value: Decodable {
    static func decodeMembers(_ object: JSONObject, site: DecodingSite, path: [any CodingKey], coercion: Coercion)
        throws -> Self
    {
        var result: [Key: Value] = [:]
        result.reserveCapacity(object.count)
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

/// A plain string or integer coding key.
struct BridgeCodingKey: CodingKey, Sendable {
    let stringValue: String
    let intValue: Int?

    init(_ string: String) {
        stringValue = string
        intValue = nil
    }

    init(index: Int) {
        stringValue = String(index)
        intValue = index
    }

    init?(stringValue: String) { self.init(stringValue) }

    init?(intValue: Int) { self.init(index: intValue) }
}

// MARK: - Decoding core

enum ValueDecoding {
    /// The first NaN or infinite double inside `value`, found without recursion.
    static func firstNonFinite(in value: JSONValue) -> Double? {
        var pending = [value]
        while let next = pending.popLast() {
            switch next {
            case .double(let d) where !d.isFinite: return d
            case .array(let elements): pending.append(contentsOf: elements)
            case .object(let members): pending.append(contentsOf: members.dictionary.values)
            default: break
            }
        }
        return nil
    }

    static func bridgeError(_ error: any Error) -> BridgeError {
        if let bridge = error as? BridgeError { return bridge }
        if let decoding = error as? DecodingError {
            switch decoding {
            case .keyNotFound(let key, _):
                return .invalidArgument("Field '\(key.stringValue)' is required, but it was missing")
            case .valueNotFound(_, let context), .typeMismatch(_, let context), .dataCorrupted(let context):
                return .invalidArgument(context.debugDescription)
            @unknown default:
                return .invalidArgument(String(describing: decoding))
            }
        }
        return .invalidArgument(String(describing: error))
    }

    static func unbox<T: Decodable>(
        _ value: JSONValue,
        as type: T.Type,
        site: DecodingSite,
        path: [any CodingKey],
        coercion: Coercion
    ) throws -> T {
        if let raw = value as? T, T.self == JSONValue.self { return raw }
        if let scalar = try unboxScalar(value, as: type, coercion: coercion, site: site) { return scalar }
        if let enumType = T.self as? any (CaseIterable & RawRepresentable<String>).Type {
            let name = try coercion.enumName(value, String(describing: T.self))
            if let decoded = try decodeEnum(enumType, name: name, caseNames: coercion.acceptsCaseNames(at: site)) as? T
            {
                return decoded
            }
        }
        if let dictionaryType = T.self as? any DecodableDictionaryMarker.Type {
            guard case .object(let object) = value else {
                throw Coercion.mismatch(value, String(describing: T.self))
            }
            if let decoded = try dictionaryType.decodeMembers(object, site: site, path: path, coercion: coercion) as? T
            {
                return decoded
            }
        }

        let decoder = ValueDecoderImpl(
            value: value,
            site: site,
            codingPath: path,
            coercion: coercion,
            typeName: String(describing: T.self)
        )
        let wrapsErrors =
            site == .value && !(T.self is any CollectionMarker.Type) && !(T.self is any OptionalMarker.Type)
        guard wrapsErrors else { return try T(from: decoder) }
        do {
            return try T(from: decoder)
        } catch {
            let message = bridgeError(error).message
            throw BridgeError.invalidArgument("Cannot decode \(String(describing: T.self)): \(message)")
        }
    }

    /// Scalars and the special-cased Foundation types, or `nil` if `T` is none of them.
    private static func unboxScalar<T>(_ value: JSONValue, as type: T.Type, coercion: Coercion, site: DecodingSite)
        throws(BridgeError) -> T?
    {
        switch type {
        case is String.Type: return try coercion.string(value) as? T
        case is Bool.Type: return try coercion.bool(value) as? T
        case is Double.Type: return try coercion.double(value) as? T
        case is Float.Type: return try coercion.float(value) as? T
        case is Int.Type: return try coercion.integer(value, as: Int.self, site: site) as? T
        case is Int8.Type: return try coercion.integer(value, as: Int8.self, site: site) as? T
        case is Int16.Type: return try coercion.integer(value, as: Int16.self, site: site) as? T
        case is Int32.Type: return try coercion.integer(value, as: Int32.self, site: site) as? T
        case is Int64.Type: return try coercion.integer(value, as: Int64.self, site: site) as? T
        case is UInt.Type: return try coercion.integer(value, as: UInt.self, site: site) as? T
        case is UInt8.Type: return try coercion.integer(value, as: UInt8.self, site: site) as? T
        case is UInt16.Type: return try coercion.integer(value, as: UInt16.self, site: site) as? T
        case is UInt32.Type: return try coercion.integer(value, as: UInt32.self, site: site) as? T
        case is UInt64.Type: return try coercion.integer(value, as: UInt64.self, site: site) as? T
        case is Date.Type: return try coercion.date(value) as? T
        case is URL.Type:
            let text = try coercion.string(value, "URL")
            guard let url = URL(string: text) else { throw .invalidArgument("'\(text)' is not a valid URL") }
            return url as? T
        default: return nil
        }
    }

    private static func decodeEnum<E: CaseIterable & RawRepresentable<String>>(
        _ type: E.Type,
        name: String,
        caseNames: Bool
    ) throws(BridgeError) -> E {
        if let match = E(rawValue: name) { return match }
        if caseNames, let match = E.allCases.first(where: { String(describing: $0) == name }) { return match }
        let expected = E.allCases.map(\.rawValue).joined(separator: ", ")
        throw .invalidArgument("'\(name)' is not a valid \(String(describing: E.self)) (expected one of \(expected))")
    }
}

// MARK: - Decoder

final class ValueDecoderImpl: Decoder, SingleValueDecodingContainer {
    let value: JSONValue
    let site: DecodingSite
    let codingPath: [any CodingKey]
    let coercion: Coercion
    let typeName: String

    var userInfo: [CodingUserInfoKey: Any] { [:] }

    init(value: JSONValue, site: DecodingSite, codingPath: [any CodingKey], coercion: Coercion, typeName: String) {
        self.value = value
        self.site = site
        self.codingPath = codingPath
        self.coercion = coercion
        self.typeName = typeName
    }

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        guard case .object(let object) = value else { throw Coercion.mismatch(value, typeName) }
        return KeyedDecodingContainer(
            KeyedContainer<Key>(object: object, codingPath: codingPath, coercion: coercion)
        )
    }

    func unkeyedContainer() throws -> any UnkeyedDecodingContainer {
        guard case .array(let elements) = value else { throw Coercion.mismatch(value, typeName) }
        return UnkeyedContainer(elements: elements, site: site, codingPath: codingPath, coercion: coercion)
    }

    func singleValueContainer() throws -> any SingleValueDecodingContainer { self }

    // SingleValueDecodingContainer

    func decodeNil() -> Bool { value.isNull }

    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        try ValueDecoding.unbox(value, as: type, site: site, path: codingPath, coercion: coercion)
    }

    func decode(_ type: Bool.Type) throws -> Bool { try coercion.bool(value) }
    func decode(_ type: String.Type) throws -> String { try coercion.string(value) }
    func decode(_ type: Double.Type) throws -> Double { try coercion.double(value) }
    func decode(_ type: Float.Type) throws -> Float { try coercion.float(value) }
    func decode(_ type: Int.Type) throws -> Int { try coercion.integer(value, as: type, site: site) }
    func decode(_ type: Int8.Type) throws -> Int8 { try coercion.integer(value, as: type, site: site) }
    func decode(_ type: Int16.Type) throws -> Int16 { try coercion.integer(value, as: type, site: site) }
    func decode(_ type: Int32.Type) throws -> Int32 { try coercion.integer(value, as: type, site: site) }
    func decode(_ type: Int64.Type) throws -> Int64 { try coercion.integer(value, as: type, site: site) }
    func decode(_ type: UInt.Type) throws -> UInt { try coercion.integer(value, as: type, site: site) }
    func decode(_ type: UInt8.Type) throws -> UInt8 { try coercion.integer(value, as: type, site: site) }
    func decode(_ type: UInt16.Type) throws -> UInt16 { try coercion.integer(value, as: type, site: site) }
    func decode(_ type: UInt32.Type) throws -> UInt32 { try coercion.integer(value, as: type, site: site) }
    func decode(_ type: UInt64.Type) throws -> UInt64 { try coercion.integer(value, as: type, site: site) }
}

// MARK: - Keyed container (DTO fields)

private struct KeyedContainer<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let object: JSONObject
    let codingPath: [any CodingKey]
    let coercion: Coercion

    var allKeys: [Key] { object.keys.compactMap { Key(stringValue: $0) } }

    func contains(_ key: Key) -> Bool { object[key.stringValue] != nil }

    private func member(_ key: Key) throws -> JSONValue {
        guard let value = object[key.stringValue] else {
            throw BridgeError.invalidArgument("Field '\(key.stringValue)' is required, but it was missing")
        }
        return value
    }

    func decodeNil(forKey key: Key) throws -> Bool {
        object[key.stringValue]?.isNull ?? true
    }

    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T {
        try ValueDecoding.unbox(
            try member(key),
            as: type,
            site: .field,
            path: codingPath + [key],
            coercion: coercion
        )
    }

    func decode(_ type: Bool.Type, forKey key: Key) throws -> Bool { try decode(type as Bool.Type, key) }
    func decode(_ type: String.Type, forKey key: Key) throws -> String { try decode(type as String.Type, key) }
    func decode(_ type: Double.Type, forKey key: Key) throws -> Double { try decode(type as Double.Type, key) }
    func decode(_ type: Float.Type, forKey key: Key) throws -> Float { try decode(type as Float.Type, key) }
    func decode(_ type: Int.Type, forKey key: Key) throws -> Int { try decode(type as Int.Type, key) }
    func decode(_ type: Int8.Type, forKey key: Key) throws -> Int8 { try decode(type as Int8.Type, key) }
    func decode(_ type: Int16.Type, forKey key: Key) throws -> Int16 { try decode(type as Int16.Type, key) }
    func decode(_ type: Int32.Type, forKey key: Key) throws -> Int32 { try decode(type as Int32.Type, key) }
    func decode(_ type: Int64.Type, forKey key: Key) throws -> Int64 { try decode(type as Int64.Type, key) }
    func decode(_ type: UInt.Type, forKey key: Key) throws -> UInt { try decode(type as UInt.Type, key) }
    func decode(_ type: UInt8.Type, forKey key: Key) throws -> UInt8 { try decode(type as UInt8.Type, key) }
    func decode(_ type: UInt16.Type, forKey key: Key) throws -> UInt16 { try decode(type as UInt16.Type, key) }
    func decode(_ type: UInt32.Type, forKey key: Key) throws -> UInt32 { try decode(type as UInt32.Type, key) }
    func decode(_ type: UInt64.Type, forKey key: Key) throws -> UInt64 { try decode(type as UInt64.Type, key) }

    /// Shared body of the concrete overloads (the generic requirement would recurse into them).
    private func decode<T: Decodable>(_ type: T.Type, _ key: Key) throws -> T {
        try ValueDecoding.unbox(try member(key), as: type, site: .field, path: codingPath + [key], coercion: coercion)
    }

    func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type, forKey key: Key) throws
        -> KeyedDecodingContainer<NestedKey>
    {
        try decoder(for: key, value: try member(key)).container(keyedBy: type)
    }

    func nestedUnkeyedContainer(forKey key: Key) throws -> any UnkeyedDecodingContainer {
        try decoder(for: key, value: try member(key)).unkeyedContainer()
    }

    func superDecoder() throws -> any Decoder {
        ValueDecoderImpl(
            value: object["super"] ?? .null,
            site: .field,
            codingPath: codingPath + [BridgeCodingKey("super")],
            coercion: coercion,
            typeName: "super"
        )
    }

    func superDecoder(forKey key: Key) throws -> any Decoder {
        decoder(for: key, value: object[key.stringValue] ?? .null)
    }

    private func decoder(for key: Key, value: JSONValue) -> ValueDecoderImpl {
        ValueDecoderImpl(
            value: value,
            site: .field,
            codingPath: codingPath + [key],
            coercion: coercion,
            typeName: key.stringValue
        )
    }
}

// MARK: - Unkeyed container (collection elements)

private struct UnkeyedContainer: UnkeyedDecodingContainer {
    let elements: [JSONValue]
    let site: DecodingSite
    let codingPath: [any CodingKey]
    let coercion: Coercion
    private(set) var currentIndex = 0

    init(elements: [JSONValue], site: DecodingSite, codingPath: [any CodingKey], coercion: Coercion) {
        self.elements = elements
        self.site = site
        self.codingPath = codingPath
        self.coercion = coercion
    }

    var count: Int? { elements.count }
    var isAtEnd: Bool { currentIndex >= elements.count }

    private mutating func next() throws -> (JSONValue, [any CodingKey]) {
        guard !isAtEnd else { throw BridgeError.invalidArgument("Unexpected end of array") }
        defer { currentIndex += 1 }
        return (elements[currentIndex], codingPath + [BridgeCodingKey(index: currentIndex)])
    }

    mutating func decodeNil() throws -> Bool {
        guard !isAtEnd, elements[currentIndex].isNull else { return false }
        currentIndex += 1
        return true
    }

    mutating func decode<T: Decodable>(_ type: T.Type) throws -> T {
        try element(type)
    }

    private mutating func element<T: Decodable>(_ type: T.Type) throws -> T {
        let (value, path) = try next()
        return try ValueDecoding.unbox(value, as: type, site: site, path: path, coercion: coercion)
    }

    mutating func decode(_ type: Bool.Type) throws -> Bool { try element(type) }
    mutating func decode(_ type: String.Type) throws -> String { try element(type) }
    mutating func decode(_ type: Double.Type) throws -> Double { try element(type) }
    mutating func decode(_ type: Float.Type) throws -> Float { try element(type) }
    mutating func decode(_ type: Int.Type) throws -> Int { try element(type) }
    mutating func decode(_ type: Int8.Type) throws -> Int8 { try element(type) }
    mutating func decode(_ type: Int16.Type) throws -> Int16 { try element(type) }
    mutating func decode(_ type: Int32.Type) throws -> Int32 { try element(type) }
    mutating func decode(_ type: Int64.Type) throws -> Int64 { try element(type) }
    mutating func decode(_ type: UInt.Type) throws -> UInt { try element(type) }
    mutating func decode(_ type: UInt8.Type) throws -> UInt8 { try element(type) }
    mutating func decode(_ type: UInt16.Type) throws -> UInt16 { try element(type) }
    mutating func decode(_ type: UInt32.Type) throws -> UInt32 { try element(type) }
    mutating func decode(_ type: UInt64.Type) throws -> UInt64 { try element(type) }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type) throws
        -> KeyedDecodingContainer<NestedKey>
    {
        try nestedDecoder().container(keyedBy: type)
    }

    mutating func nestedUnkeyedContainer() throws -> any UnkeyedDecodingContainer {
        try nestedDecoder().unkeyedContainer()
    }

    mutating func superDecoder() throws -> any Decoder {
        try nestedDecoder()
    }

    private mutating func nestedDecoder() throws -> ValueDecoderImpl {
        let (value, path) = try next()
        return ValueDecoderImpl(value: value, site: site, codingPath: path, coercion: coercion, typeName: "element")
    }
}
