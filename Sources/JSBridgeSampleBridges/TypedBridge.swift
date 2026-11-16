import Foundation
import JSBridge
import JSBridgeCore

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

    /// `lookup` is `Map<String, List<AccountProfile>>` in Kotlin; its profiles are listed in the page's key order.
    @JSMethod @JSRunOn(.background)
    nonisolated func nested(matrix: [[Double]], lookup: JSONObject) throws -> String {
        let sum = matrix.joined().reduce(0, +)
        let profiles = try OrderedMapArgument.decode(
            lookup, as: [String: [AccountProfile]].self, name: "lookup", index: 1
        )
        .flatMap(\.value)
        return Self.kotlinDoubleText(sum) + "|"
            + profiles.map { "\($0.userId):\($0.status.rawValue)" }.joined(separator: ", ")
    }

    /// Kotlin's `Double.toString()`. The codec's formatter covers finite, non-zero values only.
    nonisolated static func kotlinDoubleText(_ value: Double) -> String {
        if value.isNaN { return "NaN" }
        if value.isInfinite { return value < 0 ? "-Infinity" : "Infinity" }
        if value == 0 { return value.sign == .minus ? "-0.0" : "0.0" }
        return JavaNumberFormat.javaDoubleString(value)
    }

    /// `byId` is `Map<Int, String>` in Kotlin; entries are listed in the page's key order.
    @JSMethod
    func keyed(byId: JSONObject) throws -> String {
        try OrderedMapArgument.decode(byId, as: [Int32: String].self, name: "byId", index: 0)
            .map { "\($0.key &+ 1)=\($0.value)" }
            .joined(separator: ", ")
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
