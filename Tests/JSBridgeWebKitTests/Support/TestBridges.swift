import Foundation
import JSBridge
import Synchronization

/// Thrown by `test.fail`; its description becomes the `NATIVE_ERROR` message.
struct TestFailure: LocalizedError {
    var errorDescription: String? { "Deliberate failure" }
}

/// Requests that wait until the test opens them, to keep reply handlers pending.
final class Gate: Sendable {
    private let state = Mutex<(open: Bool, waiters: [CheckedContinuation<Void, Never>])>((false, []))
    private let arrivals = Mutex(0)

    var arrived: Int { arrivals.withLock { $0 } }

    func wait() async {
        arrivals.withLock { $0 += 1 }
        await withCheckedContinuation { continuation in
            let resume = state.withLock { state -> Bool in
                if state.open { return true }
                state.waiters.append(continuation)
                return false
            }
            if resume { continuation.resume() }
        }
    }

    func open() {
        let waiters = state.withLock { state in
            state.open = true
            defer { state.waiters = [] }
            return state.waiters
        }
        for waiter in waiters { waiter.resume() }
    }
}

@JSBridge("test")
final class TestBridge: Sendable {
    let gate: Gate

    init(gate: Gate) {
        self.gate = gate
    }

    @JSMethod
    func echo(text: String) -> String { text }

    @JSMethod
    func nothing() {}

    @JSMethod
    func nothingThere() -> String? { nil }

    @JSMethod
    func fail() throws -> String { throw TestFailure() }

    @JSMethod
    func slow(label: String, milliseconds: Int) async -> String {
        try? await Task.sleep(for: .milliseconds(milliseconds))
        return label
    }

    @JSMethod
    func held(label: String) async -> String {
        await gate.wait()
        return label
    }

    @JSMethod
    func length(text: String) -> Int { text.utf16.count }
}

@JSBridge("ns")
@MainActor final class NamespaceBridge {
    @JSProperty(writable: true)
    var x: Int = 0
}
