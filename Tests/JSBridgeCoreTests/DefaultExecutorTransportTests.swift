import Foundation
import Testing

@testable import JSBridgeCore

/// A transport with the default executors (no executor preference) must start and answer. Creating a task with a
/// `nil` executor preference crashes the iOS 18 Swift runtime, so this suite also runs on the iOS simulator.
@Suite struct DefaultExecutorTransportTests {
    @Test func aTransportWithDefaultExecutorsAnswersInvokeAndSet() async throws {
        let runtime = BridgeRuntime(configuration: BridgeConfiguration(executors: .default))
        #expect(runtime.configuration.executors.background == nil)
        try runtime.register(namespace: "probe") { b in
            b.method("fast") { _ in "fast" }
            b.property("x", get: { 0 }, set: { _ in })
        }
        let endpoint = MockEndpoint()
        let transport = BridgeTransport(endpoint: endpoint, runtime: runtime)
        defer { transport.dispose() }

        endpoint.receiveFromJS(try request("invoke", id: "i1", payload: ["path": "probe:fast", "args": []]))
        endpoint.receiveFromJS(try request("set", id: "s1", payload: ["path": "probe:x", "value": .int(1)]))
        let sent = try await endpoint.waitForSent(count: 2)
        #expect(sent.contains { $0.contains(#""id":"i1""#) && $0.contains(#""result":"fast""#) })
        #expect(sent.contains { $0.contains(#""id":"s1""#) })
    }
}
