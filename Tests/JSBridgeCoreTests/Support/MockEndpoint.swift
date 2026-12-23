import Foundation
import Synchronization
import Testing

@testable import JSBridgeCore

/// An in-memory endpoint: tests push page messages with ``receiveFromJS(_:)`` and read what the host sent.
final class MockEndpoint: BridgeEndpoint {
    private struct State {
        var handlers: [UInt64: @Sendable (String) -> Void] = [:]
        var nextHandlerID: UInt64 = 0
        var sent: [String] = []
        var disposeCount = 0
    }

    let name = BridgeConstants.defaultBridgeName
    let platform = "mock"
    private let state = Mutex(State())

    /// Delivers `raw` to every subscribed handler, synchronously on the calling thread.
    func receiveFromJS(_ raw: String) {
        let handlers = state.withLock { Array($0.handlers.sorted { $0.key < $1.key }.map(\.value)) }
        for handler in handlers { handler(raw) }
    }

    func send(_ message: String) {
        state.withLock { $0.sent.append(message) }
    }

    func onMessage(_ handler: @escaping @Sendable (String) -> Void) -> BridgeSubscription {
        let id = state.withLock { state in
            let id = state.nextHandlerID
            state.nextHandlerID += 1
            state.handlers[id] = handler
            return id
        }
        return BridgeSubscription { [weak self] in
            self?.state.withLock { _ = $0.handlers.removeValue(forKey: id) }
        }
    }

    func dispose() {
        state.withLock { $0.disposeCount += 1 }
    }

    var sent: [String] { state.withLock { $0.sent } }
    var handlerCount: Int { state.withLock { $0.handlers.count } }
    var disposeCount: Int { state.withLock { $0.disposeCount } }

    /// The sent messages once at least `count` have been sent.
    ///
    /// - Throws: ``Timeout`` if fewer than `count` arrive within `timeout`.
    func waitForSent(count: Int, timeout: Duration = hangTimeout) async throws -> [String] {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while true {
            let sent = self.sent
            if sent.count >= count { return sent }
            if clock.now >= deadline { throw Timeout(expected: count, sent: sent) }
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    /// The sent replies parsed and keyed by `id`.
    func waitForReplies(count: Int, timeout: Duration = hangTimeout) async throws -> [String: JSONValue] {
        var replies: [String: JSONValue] = [:]
        for message in try await waitForSent(count: count, timeout: timeout) {
            let reply = try JSONValue.parse(message)
            if let id = reply["id"]?.stringValue { replies[id] = reply }
        }
        return replies
    }

    struct Timeout: Error, CustomStringConvertible {
        let expected: Int
        let sent: [String]
        var description: String { "expected \(expected) sent messages, got \(sent.count): \(sent)" }
    }
}

/// How long the tests wait for something that must happen. It only decides when a hang is reported, so it is generous:
/// a busy CI machine can stall the whole test process for many seconds.
let hangTimeout: Duration = .seconds(60)

/// A wire request.
func request(_ operation: String, id: String, payload: JSONValue) throws -> String {
    try JSONValue.object([
        "type": "request", "operation": .string(operation), "id": .string(id), "payload": payload,
    ]).serialized()
}

/// A one-shot signal that tasks can wait for.
final class Gate: Sendable {
    private let state = Mutex<(open: Bool, waiters: [CheckedContinuation<Void, Never>])>((false, []))

    func open() {
        let waiters = state.withLock { state in
            state.open = true
            defer { state.waiters = [] }
            return state.waiters
        }
        for waiter in waiters { waiter.resume() }
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let resumeNow = state.withLock { state in
                if state.open { return true }
                state.waiters.append(continuation)
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }
}

/// Thread-safe value box for test observations.
final class Recorder<Value: Sendable>: Sendable {
    private let storage: Mutex<Value>

    init(_ value: Value) {
        storage = Mutex(value)
    }

    var value: Value { storage.withLock { $0 } }

    func update<R: Sendable>(_ body: (inout Value) -> R) -> R {
        storage.withLock { body(&$0) }
    }
}
