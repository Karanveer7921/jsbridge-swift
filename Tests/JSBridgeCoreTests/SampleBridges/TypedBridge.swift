import Foundation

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

// @JSBridge("typed")
@MainActor final class TypedBridge {
    // @JSMethod
    func sumInts(values: [Int32]) -> Int32 { values.reduce(0, &+) }  // wraps on overflow, like Kotlin `Int`

    // @JSMethod
    func uniqueCount(values: Set<String>) -> Int32 { Int32(values.count) }

    // @JSMethod
    func arrayLength(values: [String], extra: [Int32]) -> Int32 { Int32(values.count + extra.count) }

    // @JSMethod @JSRunOn(.background)
    nonisolated func nested(matrix: [[Double]], lookup: [String: [AccountProfile]]) -> String {
        let sum = matrix.joined().reduce(0, +)
        let profiles = lookup.keys.sorted().flatMap { lookup[$0] ?? [] }
        // Kotlin's `Double.toString()`; the codec's formatter covers non-zero values only.
        let sumText = sum == 0 ? (sum.sign == .minus ? "-0.0" : "0.0") : JavaNumberFormat.javaDoubleString(sum)
        return sumText + "|"
            + profiles.map { "\($0.userId):\($0.status.rawValue)" }.joined(separator: ", ")
    }

    // @JSMethod
    func keyed(byId: [Int32: String]) -> String {
        byId.keys.sorted().map { "\($0 &+ 1)=\(byId[$0] ?? "")" }.joined(separator: ", ")
    }

    // @JSMethod
    func page(items: [User]) -> Page<User> { Page(items: items, total: Int32(items.count)) }

    // @JSMethod
    func echoPage(page: Page<String>) -> Page<String> { page }

    // @JSMethod
    func greet(name: String = "World", punctuation: String = "!", times: Int32 = 1) -> String {
        Array(repeating: "Hello, \(name)\(punctuation)", count: Int(max(times, 0))).joined(separator: " ")
    }

    // @JSMethod
    func optionalMiddle(a: Int32, b: String? = "dflt", c: Int32 = 3) -> String { "\(a)-\(b ?? "null")-\(c)" }

    // @JSMethod
    func priority(p: Priority) -> Priority { p == .LOW ? .HIGH : .LOW }

    // @JSMethod @JSRunOn(.io)
    nonisolated func laterThan(a: Date, seconds: Int64) -> Date { a.addingTimeInterval(TimeInterval(seconds)) }

    // @JSMethod
    func notANumber() -> Double { .nan }

    // @JSProperty(writable: true)
    var tags: [String] = ["a"]

    // @JSProperty(writable: true)
    var limits: [String: Int32] = [:]
}

extension TypedBridge: JSBridgeExportable {
    nonisolated static let bridgeDescriptor = BridgeDescriptor(
        namespace: "typed",
        isRoot: false,
        capabilities: [
            .init(path: "typed", kind: .namespace, readable: true, writable: false),
            .init(path: "typed:sumInts", kind: .function, readable: true, writable: false),
            .init(path: "typed:uniqueCount", kind: .function, readable: true, writable: false),
            .init(path: "typed:arrayLength", kind: .function, readable: true, writable: false),
            .init(path: "typed:nested", kind: .function, readable: true, writable: false),
            .init(path: "typed:keyed", kind: .function, readable: true, writable: false),
            .init(path: "typed:page", kind: .function, readable: true, writable: false),
            .init(path: "typed:echoPage", kind: .function, readable: true, writable: false),
            .init(path: "typed:greet", kind: .function, readable: true, writable: false),
            .init(path: "typed:optionalMiddle", kind: .function, readable: true, writable: false),
            .init(path: "typed:priority", kind: .function, readable: true, writable: false),
            .init(path: "typed:laterThan", kind: .function, readable: true, writable: false),
            .init(path: "typed:notANumber", kind: .function, readable: true, writable: false),
            .init(path: "typed:tags", kind: .property, readable: true, writable: true),
            .init(path: "typed:limits", kind: .property, readable: true, writable: true),
        ],
        execution: ["nested": .background, "laterThan": .io]
    )

    func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
        switch member {
        case "sumInts":
            let a0 = try args.decode([Int32].self, at: 0, name: "values")
            return try codec.result(sumInts(values: a0))
        case "uniqueCount":
            let a0 = try args.decode(Set<String>.self, at: 0, name: "values")
            return try codec.result(uniqueCount(values: a0))
        case "arrayLength":
            let a0 = try args.decode([String].self, at: 0, name: "values")
            let a1 = try args.decode([Int32].self, at: 1, name: "extra")
            return try codec.result(arrayLength(values: a0, extra: a1))
        case "nested":
            let a0 = try args.decode([[Double]].self, at: 0, name: "matrix")
            let a1 = try args.decode([String: [AccountProfile]].self, at: 1, name: "lookup")
            return try await { @concurrent () async throws -> BridgeResult in
                try codec.result(self.nested(matrix: a0, lookup: a1))
            }()
        case "keyed":
            let a0 = try args.decode([Int32: String].self, at: 0, name: "byId")
            return try codec.result(keyed(byId: a0))
        case "page":
            let a0 = try args.decode([User].self, at: 0, name: "items")
            return try codec.result(page(items: a0))
        case "echoPage":
            let a0 = try args.decode(Page<String>.self, at: 0, name: "page")
            return try codec.result(echoPage(page: a0))
        case "greet":
            let argc = args.effectiveCount(parameters: 3, nullMeansDefault: [true, true, true])
            if argc > 2 {
                let a0 = try args.decode(String.self, at: 0, name: "name")
                let a1 = try args.decode(String.self, at: 1, name: "punctuation")
                let a2 = try args.decode(Int32.self, at: 2, name: "times")
                return try codec.result(greet(name: a0, punctuation: a1, times: a2))
            }
            if argc > 1 {
                let a0 = try args.decode(String.self, at: 0, name: "name")
                let a1 = try args.decode(String.self, at: 1, name: "punctuation")
                return try codec.result(greet(name: a0, punctuation: a1))
            }
            if argc > 0 {
                let a0 = try args.decode(String.self, at: 0, name: "name")
                return try codec.result(greet(name: a0))
            }
            return try codec.result(greet())
        case "optionalMiddle":
            let argc = args.effectiveCount(parameters: 3, nullMeansDefault: [false, false, true])
            if argc > 2 {
                let a0 = try args.decode(Int32.self, at: 0, name: "a")
                let a1 = try args.decode(String?.self, at: 1, name: "b")
                let a2 = try args.decode(Int32.self, at: 2, name: "c")
                return try codec.result(optionalMiddle(a: a0, b: a1, c: a2))
            }
            if argc > 1 {
                let a0 = try args.decode(Int32.self, at: 0, name: "a")
                let a1 = try args.decode(String?.self, at: 1, name: "b")
                return try codec.result(optionalMiddle(a: a0, b: a1))
            }
            let a0 = try args.decode(Int32.self, at: 0, name: "a")
            return try codec.result(optionalMiddle(a: a0))
        case "priority":
            let a0 = try args.decode(Priority.self, at: 0, name: "p")
            return try codec.result(priority(p: a0))
        case "laterThan":
            let a0 = try args.decode(Date.self, at: 0, name: "a")
            let a1 = try args.decode(Int64.self, at: 1, name: "seconds")
            return try await withTaskExecutorPreference(codec.configuration.executors.io) {
                try await { @concurrent () async throws -> BridgeResult in
                    try codec.result(self.laterThan(a: a0, seconds: a1))
                }()
            }
        case "notANumber":
            return try codec.result(notANumber())
        default:
            throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
        }
    }

    func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
        switch member {
        case "tags":
            return try codec.encode(tags)
        case "limits":
            return try codec.encode(limits)
        default:
            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
        }
    }

    func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
        switch member {
        case "tags":
            tags = try codec.decodeProperty([String].self, value, name: "tags")
        case "limits":
            limits = try codec.decodeProperty([String: Int32].self, value, name: "limits")
        default:
            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
        }
    }
}
