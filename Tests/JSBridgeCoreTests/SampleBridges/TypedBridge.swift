import Foundation
import JSBridge

@testable import JSBridgeCore

/// Kotlin constants are `LOW`/`HIGH` with serial names `low`/`high`; the Swift case names mirror them so the
/// case-name input vector (`"LOW"`) reproduces.
// swift-format-ignore: AlwaysUseLowerCamelCase
enum Priority: String, Codable, CaseIterable, Sendable {
    case LOW = "low"
    case HIGH = "high"
}

// The type parameters of `typed`: collections, maps with typed keys, generic DTOs, default values, enums, dates,
// a non-finite result and two writable properties. `nested` runs on the background pool and `laterThan` on the
// I/O pool, both forced off the main actor.

@JSBridge("typed")
@MainActor final class TypedBridge {
    @JSMethod
    func sumInts(values: [Int32]) -> Int32 { values.reduce(0, &+) }  // wraps on overflow, like Kotlin `Int`

    @JSMethod
    func uniqueCount(values: Set<String>) -> Int32 { Int32(values.count) }

    @JSMethod
    func arrayLength(values: [String], extra: [Int32]) -> Int32 { Int32(values.count + extra.count) }

    @JSMethod @JSRunOn(.background)
    nonisolated func nested(matrix: [[Double]], lookup: [String: [AccountProfile]]) -> String {
        let sum = matrix.joined().reduce(0, +)
        let profiles = lookup.keys.sorted().flatMap { lookup[$0] ?? [] }
        // Kotlin's `Double.toString()`; the codec's formatter covers non-zero values only.
        let sumText = sum == 0 ? (sum.sign == .minus ? "-0.0" : "0.0") : JavaNumberFormat.javaDoubleString(sum)
        return sumText + "|"
            + profiles.map { "\($0.userId):\($0.status.rawValue)" }.joined(separator: ", ")
    }

    @JSMethod
    func keyed(byId: [Int32: String]) -> String {
        byId.keys.sorted().map { "\($0 &+ 1)=\(byId[$0] ?? "")" }.joined(separator: ", ")
    }

    @JSMethod
    func page(items: [User]) -> Page<User> { Page(items: items, total: Int32(items.count)) }

    @JSMethod
    func echoPage(page: Page<String>) -> Page<String> { page }

    @JSMethod
    func greet(name: String = "World", punctuation: String = "!", times: Int32 = 1) -> String {
        Array(repeating: "Hello, \(name)\(punctuation)", count: Int(max(times, 0))).joined(separator: " ")
    }

    @JSMethod
    func optionalMiddle(a: Int32, b: String? = "dflt", c: Int32 = 3) -> String { "\(a)-\(b ?? "null")-\(c)" }

    @JSMethod
    func priority(p: Priority) -> Priority { p == .LOW ? .HIGH : .LOW }

    @JSMethod @JSRunOn(.io)
    nonisolated func laterThan(a: Date, seconds: Int64) -> Date { a.addingTimeInterval(TimeInterval(seconds)) }

    @JSMethod
    func notANumber() -> Double { .nan }

    @JSProperty(writable: true)
    var tags: [String] = ["a"]

    @JSProperty(writable: true)
    var limits: [String: Int32] = [:]
}
