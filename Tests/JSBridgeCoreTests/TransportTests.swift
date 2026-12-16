import Foundation
import JSBridgeSampleBridges
import Testing

@testable import JSBridgeCore

@Suite struct TransportTests {
    /// A runtime with a `probe` namespace whose members the tests control.
    static func runtime(
        setter: @escaping @Sendable (String, Int64) async -> Void = { _, _ in },
        slow: Gate = Gate(),
        started: Recorder<Int> = Recorder(0),
        cancelled: Recorder<Int> = Recorder(0)
    ) throws -> BridgeRuntime {
        let runtime = BridgeRuntime()
        try runtime.register(namespace: "probe") { b in
            b.method("fast") { _ in "fast" }
            b.method("slow") { _ in
                await slow.wait()
                return "slow"
            }
            b.method("hang") { _ in
                started.update { $0 += 1 }
                do {
                    try await Task.sleep(for: .seconds(60))
                } catch {
                    cancelled.update { $0 += 1 }
                    throw error
                }
                return "finished"
            }
            for name in ["x", "y"] {
                b.property(name, get: { 0 }, set: { await setter("probe:\(name)", try $0.decode(Int64.self)) })
            }
        }
        return runtime
    }

    static func set(_ path: String, _ value: Int64, id: String) throws -> String {
        try request("set", id: id, payload: ["path": .string(path), "value": .int(value)])
    }

    static func invoke(_ path: String, id: String) throws -> String {
        try request("invoke", id: id, payload: ["path": .string(path), "args": []])
    }

    // MARK: set ordering

    /// `bridge.probe.x = 1; bridge.probe.x = 2` must end with 2, every time, although setters yield and the
    /// requests otherwise run concurrently.
    @Test func setsForTheSamePathApplyInArrivalOrderOver1000Iterations() async throws {
        for iteration in 0..<1000 {
            let applied = Recorder<[Int64]>([])
            let runtime = try Self.runtime(setter: { _, value in
                for _ in 0..<Int.random(in: 0...3) { await Task.yield() }
                applied.update { $0.append(value) }
            })
            let endpoint = MockEndpoint()
            let transport = BridgeTransport(endpoint: endpoint, runtime: runtime)
            endpoint.receiveFromJS(try Self.set("probe:x", 1, id: "a"))
            endpoint.receiveFromJS(try Self.set("probe:x", 2, id: "b"))
            _ = try await endpoint.waitForSent(count: 2)
            #expect(applied.value == [1, 2], "iteration \(iteration)")
            transport.dispose()
        }
    }

    /// A burst of 1000 sets on two paths, interleaved with invokes: each path sees its values in arrival order.
    @Test func burstOfSetsKeepsPerPathOrder() async throws {
        let applied = Recorder<[String: [Int64]]>([:])
        let runtime = try Self.runtime(setter: { path, value in
            if Bool.random() { await Task.yield() }
            applied.update { $0[path, default: []].append(value) }
        })
        let endpoint = MockEndpoint()
        let transport = BridgeTransport(endpoint: endpoint, runtime: runtime)
        defer { transport.dispose() }
        for i in 0..<1000 {
            endpoint.receiveFromJS(try Self.set(i.isMultiple(of: 3) ? "probe:y" : "probe:x", Int64(i), id: "s\(i)"))
            if i.isMultiple(of: 10) { endpoint.receiveFromJS(try Self.invoke("probe:fast", id: "f\(i)")) }
        }
        let replies = try await endpoint.waitForReplies(count: 1100)
        #expect(replies.count == 1100)
        #expect(replies.values.allSatisfy { $0["status"] != "error" })
        let all = (0..<1000).map { Int64($0) }
        #expect(applied.value["probe:x"] == all.filter { !$0.isMultiple(of: 3) })
        #expect(applied.value["probe:y"] == all.filter { $0.isMultiple(of: 3) })
    }

    /// A blocked `set` delays only later sets for the same path.
    @Test func blockedSetDoesNotDelayOtherPathsOrOtherOperations() async throws {
        let gate = Gate()
        let runtime = try Self.runtime(setter: { path, _ in
            if path == "probe:x" { await gate.wait() }
        })
        let endpoint = MockEndpoint()
        let transport = BridgeTransport(endpoint: endpoint, runtime: runtime)
        defer { transport.dispose() }
        endpoint.receiveFromJS(try Self.set("probe:x", 1, id: "x1"))
        endpoint.receiveFromJS(try Self.set("probe:x", 2, id: "x2"))
        endpoint.receiveFromJS(try Self.set("probe:y", 1, id: "y1"))
        endpoint.receiveFromJS(try request("get", id: "g1", payload: ["path": "probe:x"]))
        let early = try await endpoint.waitForReplies(count: 2)
        #expect(Set(early.keys) == ["y1", "g1"])
        gate.open()
        let all = try await endpoint.waitForSent(count: 4)
        #expect(try all.suffix(2).map { try JSONValue.parse($0)["id"] } == ["x1", "x2"])
    }

    // MARK: concurrency

    @Test func repliesArriveOutOfOrder() async throws {
        let gate = Gate()
        let runtime = try Self.runtime(slow: gate)
        let endpoint = MockEndpoint()
        let transport = BridgeTransport(endpoint: endpoint, runtime: runtime)
        defer { transport.dispose() }
        endpoint.receiveFromJS(try Self.invoke("probe:slow", id: "s"))
        endpoint.receiveFromJS(try Self.invoke("probe:fast", id: "f"))
        let first = try await endpoint.waitForSent(count: 1)
        #expect(
            try JSONValue.parse(first[0])
                == json(#"{"type":"reply","operation":"invoke","id":"f","status":"success","result":"fast"}"#))
        gate.open()
        let both = try await endpoint.waitForSent(count: 2)
        #expect(try JSONValue.parse(both[1])["id"] == "s")
        #expect(try JSONValue.parse(both[1])["result"] == "slow")
    }

    @Test func manyConcurrentRequestsGetExactlyOneReplyEach() async throws {
        let runtime = try await SampleBridges.makeRuntime()
        let endpoint = MockEndpoint()
        let transport = BridgeTransport(endpoint: endpoint, runtime: runtime)
        defer { transport.dispose() }
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<200 {
                group.addTask {
                    let raw = try? request(
                        "invoke", id: "r\(i)", payload: ["path": "echo", "args": [.int(Int64(i))]])
                    endpoint.receiveFromJS(raw ?? "")
                }
            }
        }
        let replies = try await endpoint.waitForReplies(count: 200)
        #expect(replies.count == 200)
        for i in 0..<200 {
            #expect(replies["r\(i)"]?["result"] == .string("Echo: \(i)"))
        }
        try await Task.sleep(for: .milliseconds(20))
        #expect(endpoint.sent.count == 200)
    }

    @Test func ignoredInputGetsNoReplyAndInvalidInputIsAnswered() async throws {
        let runtime = try await SampleBridges.makeRuntime()
        let endpoint = MockEndpoint()
        let transport = BridgeTransport(endpoint: endpoint, runtime: runtime)
        defer { transport.dispose() }
        for raw in [
            "not json", #"{"type":"reply","id":"x"}"#, #"{"type":"request","operation":"set","payload":{}}"#, "",
        ] {
            endpoint.receiveFromJS(raw)
        }
        endpoint.receiveFromJS(#"{"type":"request","operation":"set","id":"bad","payload":"oops"}"#)
        endpoint.receiveFromJS(#"{"type":"request","operation":"invoke","id":"bad2","payload":{"args":[]}}"#)
        let replies = try await endpoint.waitForReplies(count: 2)
        #expect(replies["bad"]?["error"]?["code"] == .string(BridgeErrorCode.invalidRequest))
        #expect(replies["bad2"]?["error"]?["code"] == .string(BridgeErrorCode.invalidRequest))
        try await Task.sleep(for: .milliseconds(20))
        #expect(endpoint.sent.count == 2)
    }

    // MARK: dispose

    @Test func disposeCancelsRunningTasksAndSendsNoReplies() async throws {
        let started = Recorder(0)
        let cancelled = Recorder(0)
        let runtime = try Self.runtime(started: started, cancelled: cancelled)
        let endpoint = MockEndpoint()
        let transport = BridgeTransport(endpoint: endpoint, runtime: runtime)
        for i in 0..<5 { endpoint.receiveFromJS(try Self.invoke("probe:hang", id: "h\(i)")) }
        try await waitUntil { started.value == 5 }
        #expect(endpoint.handlerCount == 1)

        transport.dispose()
        try await waitUntil { cancelled.value == 5 }
        #expect(transport.isDisposed)
        #expect(endpoint.handlerCount == 0, "dispose unsubscribes")
        #expect(endpoint.disposeCount == 0, "the endpoint belongs to its creator by default")

        endpoint.receiveFromJS(try Self.invoke("probe:fast", id: "late"))
        try await Task.sleep(for: .milliseconds(50))
        #expect(endpoint.sent.isEmpty, "no replies for cancelled tasks or after dispose")
        transport.dispose()  // idempotent
    }

    @Test func disposeCancelsQueuedSetsAndDisposesTheEndpointWhenAsked() async throws {
        let gate = Gate()
        let applied = Recorder<[Int64]>([])
        let runtime = try Self.runtime(setter: { _, value in
            await gate.wait()
            applied.update { $0.append(value) }
        })
        let endpoint = MockEndpoint()
        let transport = BridgeTransport(endpoint: endpoint, runtime: runtime, disposesEndpoint: true)
        endpoint.receiveFromJS(try Self.set("probe:x", 1, id: "a"))
        endpoint.receiveFromJS(try Self.set("probe:x", 2, id: "b"))
        try await Task.sleep(for: .milliseconds(20))
        transport.dispose()
        transport.dispose()
        gate.open()
        try await Task.sleep(for: .milliseconds(50))
        #expect(endpoint.disposeCount == 1)
        #expect(endpoint.sent.isEmpty)
        #expect(applied.value.count <= 1, "the queued set never runs")
    }

    @Test func releasingTheTransportUnsubscribes() async throws {
        let endpoint = MockEndpoint()
        do {
            let transport = BridgeTransport(endpoint: endpoint, runtime: BridgeRuntime())
            #expect(endpoint.handlerCount == 1)
            _ = transport
        }
        try await waitUntil { endpoint.handlerCount == 0 }
    }

    // MARK: events

    struct NetworkState: Encodable, Sendable {
        let online: Bool
        let type: String
        let detail: String?
    }

    @Test func sendEventEncodesThePayload() throws {
        let endpoint = MockEndpoint()
        let transport = BridgeTransport(endpoint: endpoint, runtime: BridgeRuntime())
        defer { transport.dispose() }
        try transport.sendEvent("networkChanged", payload: NetworkState(online: true, type: "wifi", detail: nil))
        try transport.sendEvent("literal", payload: ["online": true, "type": "wifi"] as JSONValue)
        try transport.sendEvent("ping")
        try transport.sendEvent("number", payload: 1.0)
        #expect(
            endpoint.sent == [
                #"{"type":"event","name":"networkChanged","payload":{"online":true,"type":"wifi"}}"#,
                #"{"type":"event","name":"literal","payload":{"online":true,"type":"wifi"}}"#,
                #"{"type":"event","name":"ping","payload":null}"#,
                #"{"type":"event","name":"number","payload":1}"#,
            ])
    }

    @Test func sendEventThrowsForUnencodablePayloadsAndSendsNothing() {
        let endpoint = MockEndpoint()
        let transport = BridgeTransport(endpoint: endpoint, runtime: BridgeRuntime())
        defer { transport.dispose() }
        let nan = bridgeError { try transport.sendEvent("bad", payload: Double.nan) }
        #expect(nan?.code == BridgeErrorCode.serializationError)
        #expect(nan?.message == "NaN cannot be sent over the bridge: NaN and Infinity are not valid JSON.")
        let nested = bridgeError { try transport.sendEvent("bad", payload: ["x": [.double(.infinity)]] as JSONValue) }
        #expect(nested?.code == BridgeErrorCode.serializationError)
        let dto = bridgeError { try transport.sendEvent("bad", payload: ["ratio": Float.nan]) }
        #expect(dto?.code == BridgeErrorCode.serializationError)
        #expect(endpoint.sent.isEmpty)
    }

    @Test func sendEventAfterDisposeDoesNothing() throws {
        let endpoint = MockEndpoint()
        let transport = BridgeTransport(endpoint: endpoint, runtime: BridgeRuntime())
        transport.dispose()
        try transport.sendEvent("ping")
        try transport.sendEvent("bad", payload: Double.nan)
        #expect(endpoint.sent.isEmpty)
    }
}

/// Waits (polling) until `condition` holds, failing after `timeout`.
func waitUntil(
    timeout: Duration = .seconds(10),
    sourceLocation: SourceLocation = #_sourceLocation,
    _ condition: @Sendable () -> Bool
) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while !condition() {
        if clock.now >= deadline {
            Issue.record("condition not met within \(timeout)", sourceLocation: sourceLocation)
            return
        }
        try await Task.sleep(for: .milliseconds(1))
    }
}
