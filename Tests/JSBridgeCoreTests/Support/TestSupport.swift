import Foundation
import Testing

@testable import JSBridgeCore

/// Whether this is a debug build. The default-execution check exists only there; release builds compile it away.
#if DEBUG
    let isDebugBuild = true
#else
    let isDebugBuild = false
#endif

/// Parses JSON text in tests; fails the test (instead of crashing) on bad fixtures.
func json(_ text: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> JSONValue {
    try #require(try? JSONValue.parse(text), "fixture is not valid JSON: \(text)", sourceLocation: sourceLocation)
}

/// Decodes `T` from JSON text with the default (lenient) codec.
func decode<T: Decodable>(_ type: T.Type, _ text: String) throws -> T {
    try BridgeValueDecoder().decode(type, from: try json(text))
}

/// The `BridgeError` thrown by `body`, or `nil` if it did not throw.
func bridgeError<T>(_ body: () throws -> T) -> BridgeError? {
    do {
        _ = try body()
        return nil
    } catch let error as BridgeError {
        return error
    } catch {
        return BridgeError(code: "UNEXPECTED", message: String(describing: error))
    }
}

/// Runs `body` on a thread with a small stack, the way page input reaches the codec on a background thread.
/// A recursive parser or scanner would overflow here on deeply nested input.
func onSmallStack<T: Sendable>(bytes: Int = 256 * 1024, _ body: @escaping @Sendable () -> T) -> T? {
    let job = Job(body)
    let done = DispatchSemaphore(value: 0)
    let thread = Thread {
        job.run()
        done.signal()
    }
    thread.stackSize = bytes
    thread.start()
    done.wait()
    return job.result
}

private final class Job<T>: @unchecked Sendable {
    // Accessed by the worker thread before the semaphore is signalled, and by the caller only after waiting on it.
    private var body: (@Sendable () -> T)?
    private(set) var result: T?

    init(_ body: @escaping @Sendable () -> T) {
        self.body = body
    }

    /// Runs and then drops the closure, so whatever it captured is released before the caller resumes, never
    /// later on the small-stack thread (releasing a deeply nested value is recursive).
    func run() {
        result = body?()
        body = nil
    }
}

extension String {
    func repeated(_ count: Int) -> String { String(repeating: self, count: count) }
}

// MARK: - Fixture types

struct User: Codable, Equatable, Sendable {
    let name: String
    let age: Int32
}

struct Page<T: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    let items: [T]
    let total: Int32
}

/// Wire names differ from case names, so tests can tell which one was accepted.
enum AccountStatus: String, Codable, CaseIterable, Sendable {
    case active = "ACTIVE"
    case suspendedByAdmin = "suspended"
}

struct AccountProfile: Codable, Equatable, Sendable {
    let userId: String
    let tags: [String]
    let status: AccountStatus
    let note: String?

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case tags
        case status
        case note
    }
}

struct Measurements: Codable, Equatable, Sendable {
    let ratio: Double
    let small: Float
    let flag: Bool
    let when: Date?
}
