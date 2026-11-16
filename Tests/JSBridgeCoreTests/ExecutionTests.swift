import Foundation
import JSBridgeSampleBridges
import Testing

@testable import JSBridgeCore

/// The label of the dispatch queue running the caller, or `nil` off any labelled queue.
func currentQueueLabel() -> String? {
    String(validatingCString: __dispatch_queue_get_label(nil)).flatMap { $0.isEmpty ? nil : $0 }
}

/// Records where its members run. Hand-written like generated code for a non-isolated class with one implicit,
/// one `.main`, one `.background` and one `.io` member.
final class PlacementBridge: Sendable {
    let observed = Recorder<[String: (queue: String?, main: Bool)]>([:])

    private func record(_ member: String) {
        let place = (currentQueueLabel(), Thread.isMainThread)
        observed.update { $0[member] = place }
    }

    // @JSMethod
    func implicitMember() { record("implicitMember") }

    // @JSMethod @JSRunOn(.main)
    func mainMember() { record("mainMember") }

    // @JSMethod @JSRunOn(.background)
    nonisolated func backgroundMember() { record("backgroundMember") }

    // @JSMethod @JSRunOn(.io)
    nonisolated func ioMember() { record("ioMember") }
}

extension PlacementBridge: JSBridgeExportable {
    nonisolated static let bridgeDescriptor = BridgeDescriptor(
        namespace: "placement",
        isRoot: false,
        capabilities: [
            .init(path: "placement", kind: .namespace, readable: true, writable: false),
            .init(path: "placement:implicitMember", kind: .function, readable: true, writable: false),
            .init(path: "placement:mainMember", kind: .function, readable: true, writable: false),
            .init(path: "placement:backgroundMember", kind: .function, readable: true, writable: false),
            .init(path: "placement:ioMember", kind: .function, readable: true, writable: false),
        ],
        execution: ["mainMember": .main, "backgroundMember": .background, "ioMember": .io]
    )

    func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
        switch member {
        case "implicitMember":
            codec._checkImplicitExecution(Self.self, "implicitMember", #fileID)
            implicitMember()
            return .void
        case "mainMember":
            await MainActor.run { self.mainMember() }
            return .void
        case "backgroundMember":
            return await { @concurrent () async -> BridgeResult in
                self.backgroundMember()
                return .void
            }()
        case "ioMember":
            return await withTaskExecutorPreference(codec.configuration.executors.io) {
                await { @concurrent () async -> BridgeResult in
                    self.ioMember()
                    return .void
                }()
            }
        default:
            throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
        }
    }

    func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
        throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
    }

    func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
        throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
    }
}

@Suite struct ExecutionTests {
    static func invoke(_ member: String) throws -> String {
        try request("invoke", id: member, payload: ["path": .string("placement:\(member)"), "args": []])
    }

    static let members = ["implicitMember", "mainMember", "backgroundMember", "ioMember"]

    @Test func configuredExecutorsAreUsedForBackgroundAndIOWork() async throws {
        let background = DispatchQueueTaskExecutor(
            queue: DispatchQueue(label: "test.background", attributes: .concurrent))
        let io = DispatchQueueTaskExecutor(queue: DispatchQueue(label: "test.io", attributes: .concurrent))
        let runtime = BridgeRuntime(configuration: .init(executors: .init(background: background, io: io)))
        let bridge = PlacementBridge()
        try runtime.register(bridge)

        // Through the transport.
        let endpoint = MockEndpoint()
        let transport = BridgeTransport(endpoint: endpoint, runtime: runtime)
        defer { transport.dispose() }
        for member in Self.members { endpoint.receiveFromJS(try Self.invoke(member)) }
        _ = try await endpoint.waitForSent(count: 4)
        var observed = bridge.observed.value
        #expect(observed["implicitMember"]?.queue == "test.background")
        #expect(observed["backgroundMember"]?.queue == "test.background")
        #expect(observed["ioMember"]?.queue == "test.io")
        #expect(observed["mainMember"]?.main == true)
        #expect(observed["implicitMember"]?.main == false)

        // Directly through the runtime, called from the main actor.
        bridge.observed.update { $0 = [:] }
        await MainActor.run {}
        for member in Self.members { _ = await runtime.handle(rawMessage: try Self.invoke(member)) }
        observed = bridge.observed.value
        #expect(observed["implicitMember"]?.queue == "test.background")
        #expect(observed["ioMember"]?.queue == "test.io")
        #expect(observed["mainMember"]?.main == true)
    }

    @Test func ioFallsBackToTheBackgroundPool() async throws {
        let background = DispatchQueueTaskExecutor(queue: DispatchQueue(label: "test.only", attributes: .concurrent))
        let runtime = BridgeRuntime(configuration: .init(executors: .init(background: background)))
        let bridge = PlacementBridge()
        try runtime.register(bridge)
        _ = await runtime.handle(rawMessage: try Self.invoke("ioMember"))
        #expect(bridge.observed.value["ioMember"]?.queue == "test.only")
    }

    @Test func defaultExecutorsRunOffTheMainThread() async throws {
        let runtime = BridgeRuntime()
        let bridge = PlacementBridge()
        try runtime.register(bridge)
        @MainActor func callFromMain() async throws {
            for member in Self.members { _ = await runtime.handle(rawMessage: try Self.invoke(member)) }
        }
        try await callFromMain()
        let observed = bridge.observed.value
        #expect(observed["implicitMember"]?.main == false)
        #expect(observed["backgroundMember"]?.main == false)
        #expect(observed["ioMember"]?.main == false)
        #expect(observed["mainMember"]?.main == true)
    }

    @Test func dispatchQueueExecutorRunsJobs() async {
        let executor = BridgeExecutors.dispatchQueueExecutor(label: "test.public", qos: .utility)
        let label = await Task(executorPreference: executor) { currentQueueLabel() }.value
        #expect(label == "test.public")
    }

    // MARK: expectedDefaultExecution

    static func checkedRuntime(expecting expected: BridgeExecution?, reports: Recorder<[String]>) -> BridgeRuntime {
        var configuration = BridgeConfiguration(expectedDefaultExecution: expected)
        configuration.executionMismatchHandler = { message in reports.update { $0.append(message) } }
        return BridgeRuntime(configuration: configuration)
    }

    @Test(.enabled(if: isDebugBuild, "the check exists only in debug builds"))
    func mismatchIsReportedOncePerBridgeType() async throws {
        let reports = Recorder<[String]>([])
        let runtime = Self.checkedRuntime(expecting: .main, reports: reports)
        try runtime.register(PlacementBridge())
        try runtime.register(SampleBridges.rootBridge(platformDescription: "ios"))
        for _ in 0..<3 {
            _ = await runtime.handle(rawMessage: try Self.invoke("implicitMember"))
            _ = try await reply(runtime, "invoke", payload: ["path": "platform"])
        }
        #expect(reports.value.count == 2)
        #expect(reports.value.contains { $0.contains("PlacementBridge") && $0.contains("run off the main thread") })
        #expect(reports.value.contains { $0.contains("RootBridge") })
    }

    @Test func explicitMembersAndMatchingDefaultsAreNotReported() async throws {
        let reports = Recorder<[String]>([])
        let mismatching = Self.checkedRuntime(expecting: .main, reports: reports)
        try mismatching.register(PlacementBridge())
        for member in ["mainMember", "backgroundMember", "ioMember"] {
            _ = await mismatching.handle(rawMessage: try Self.invoke(member))
        }
        let matching = Self.checkedRuntime(expecting: .background, reports: reports)
        try matching.register(PlacementBridge())
        _ = await matching.handle(rawMessage: try Self.invoke("implicitMember"))
        let io = Self.checkedRuntime(expecting: .io, reports: reports)
        try io.register(PlacementBridge())
        _ = await io.handle(rawMessage: try Self.invoke("implicitMember"))
        let unchecked = Self.checkedRuntime(expecting: nil, reports: reports)
        try unchecked.register(PlacementBridge())
        _ = await unchecked.handle(rawMessage: try Self.invoke("implicitMember"))
        #expect(reports.value.isEmpty)
    }

    /// An implicit member that ends up on the main thread (a MainActor-by-default module) is reported when
    /// background was expected.
    @Test(.enabled(if: isDebugBuild, "the check exists only in debug builds"))
    func mainThreadMemberIsReportedWhenBackgroundIsExpected() async {
        let reports = Recorder<[String]>([])
        let codec = Self.checkedRuntime(expecting: .background, reports: reports).codec
        await MainActor.run { codec._checkImplicitExecution(PlacementBridge.self, "implicitMember", "App/File.swift") }
        #expect(reports.value.count == 1)
        #expect(reports.value.first?.contains("run on the main thread") == true)
        #expect(reports.value.first?.contains("App/File.swift") == true)
    }

    @Test func aStandaloneCodecNeverChecks() {
        BridgeCodec.default._checkImplicitExecution(PlacementBridge.self, "implicitMember", #fileID)
        #expect(BridgeCodec.default.executionCheck == nil)
        #expect(BridgeCodec.default.configuration.expectedDefaultExecution == nil)
    }
}
