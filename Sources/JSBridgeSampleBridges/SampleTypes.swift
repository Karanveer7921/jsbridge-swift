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
