import Foundation
import JSBridgeCore

// The value types of the Kotlin JVM sample, with the same wire names.

/// `{ name: String, age: Int }`.
package struct User: Codable, Equatable, Sendable {
    package let name: String
    package let age: Int32

    package init(name: String, age: Int32) {
        self.name = name
        self.age = age
    }
}

/// `{ items: [T], total: Int }`.
package struct Page<T: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    package let items: [T]
    package let total: Int32

    package init(items: [T], total: Int32) {
        self.items = items
        self.total = total
    }
}

/// Kotlin constants without serial names, so the case name is the wire name.
// swift-format-ignore: AlwaysUseLowerCamelCase
enum AccountStatus: String, Codable, CaseIterable, Sendable {
    case ACTIVE
    case PENDING
    case SUSPENDED
}

/// `{ "user_id": String, tags: [String], status: AccountStatus }`.
struct AccountProfile: Codable, Equatable, Sendable {
    let userId: String
    let tags: [String]
    let status: AccountStatus

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case tags
        case status
    }
}

/// Kotlin constants are `LOW`/`HIGH` with serial names `low`/`high`; the Swift case names mirror them so the
/// case-name input (`"LOW"`) behaves the same.
// swift-format-ignore: AlwaysUseLowerCamelCase
enum Priority: String, Codable, CaseIterable, Sendable {
    case LOW = "low"
    case HIGH = "high"
}

/// A map argument decoded in the order of the page's JSON object, as a Kotlin `LinkedHashMap` keeps it.
///
/// Swift dictionaries are unordered, so members whose output depends on the iteration order take the argument as
/// a `JSONObject` and decode it entry by entry with this helper. Keys that decode to the same value (`"1"`, `"01"`)
/// keep the position of the first and the value of the last, as `LinkedHashMap.put` does. Errors read like the
/// ones the generated adapter produces for a typed map argument.
enum OrderedMapArgument {
    static func decode<Key: Decodable & Hashable, Value: Decodable>(
        _ object: JSONObject,
        as type: [Key: Value].Type,
        name: String,
        index: Int
    ) throws(BridgeError) -> [(key: Key, value: Value)] {
        var order: [Key] = []
        var values: [Key: Value] = [:]
        for (rawKey, rawValue) in object {
            let entry: [Key: Value]
            do throws(BridgeError) {
                entry = try BridgeCodec.default.decode(type, from: .object([rawKey: rawValue]))
            } catch {
                throw BridgeError(code: error.code, message: "Invalid argument '\(name)' (#\(index)): \(error.message)")
            }
            for (key, value) in entry {
                if values.updateValue(value, forKey: key) == nil { order.append(key) }
            }
        }
        return order.compactMap { key in values[key].map { (key, $0) } }
    }
}
