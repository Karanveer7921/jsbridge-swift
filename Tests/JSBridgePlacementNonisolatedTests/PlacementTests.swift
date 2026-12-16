import JSBridge
import PlacementTestSupport
import Testing

@testable import JSBridgeCore

// Module default: nonisolated. Expected placement of every member of `Bridges.swift`, called through the runtime
// with recording background and I/O executors.

nonisolated struct PlacementCase: Sendable, CustomTestStringConvertible {
    let path: String
    let key: String
    let isProperty: Bool
    let expected: Placement

    init(_ path: String, _ key: String, _ expected: Placement, isProperty: Bool = false) {
        self.path = path
        self.key = key
        self.isProperty = isProperty
        self.expected = expected
    }

    var testDescription: String { "\(path) runs on \(expected)" }
}

@MainActor
func makeRuntime(expecting expected: BridgeExecution? = nil, log: MismatchLog? = nil) throws -> BridgeRuntime {
    var configuration = BridgeConfiguration(executors: PlacementExecutors.executors, expectedDefaultExecution: expected)
    if let log { configuration.executionMismatchHandler = { log.append($0) } }
    let runtime = BridgeRuntime(configuration: configuration)
    try runtime.register(UnannotatedBridge())
    try runtime.register(MainActorBridge())
    try runtime.register(NonisolatedBridge())
    try runtime.register(ActorBridge())
    return runtime
}

/// Paths of the members whose execution is written explicitly (on the member or its type).
let explicitPaths = [
    "unannotatedBridge:mainMember", "unannotatedBridge:backgroundMember", "unannotatedBridge:ioMember",
    "unannotatedBridge:asyncBackgroundMember", "mainActorBridge:implicitMember", "mainActorBridge:mainMember",
    "mainActorBridge:backgroundMember", "mainActorBridge:ioMember", "mainActorBridge:asyncBackgroundMember",
    "nonisolatedBridge:implicitMember", "nonisolatedBridge:mainMember", "nonisolatedBridge:backgroundMember",
    "nonisolatedBridge:ioMember", "nonisolatedBridge:asyncMember", "actorBridge:implicitMember",
    "actorBridge:mainMember", "actorBridge:backgroundMember", "actorBridge:ioMember",
    "actorBridge:asyncBackgroundMember",
]

@Suite("Thread placement, nonisolated module default")
struct PlacementTests {
    nonisolated static let cases: [PlacementCase] = [
        .init("unannotatedBridge:implicitMember", "unannotated.none", .background),
        .init("unannotatedBridge:implicitProperty", "unannotated.property", .background, isProperty: true),
        .init("unannotatedBridge:mainMember", "unannotated.main", .main),
        .init("unannotatedBridge:backgroundMember", "unannotated.background", .background),
        .init("unannotatedBridge:ioMember", "unannotated.io", .io),
        .init("unannotatedBridge:asyncBackgroundMember", "unannotated.asyncBackground", .background),
        .init("mainActorBridge:implicitMember", "mainActor.none", .main),
        .init("mainActorBridge:mainMember", "mainActor.main", .main),
        .init("mainActorBridge:backgroundMember", "mainActor.background", .background),
        .init("mainActorBridge:ioMember", "mainActor.io", .io),
        .init("mainActorBridge:asyncBackgroundMember", "mainActor.asyncBackground", .background),
        .init("nonisolatedBridge:implicitMember", "nonisolated.none", .background),
        .init("nonisolatedBridge:mainMember", "nonisolated.main", .main),
        .init("nonisolatedBridge:backgroundMember", "nonisolated.background", .background),
        .init("nonisolatedBridge:ioMember", "nonisolated.io", .io),
        .init("nonisolatedBridge:asyncMember", "nonisolated.async", .background),
        // A default actor stays serialised but runs on the preferred executor's threads.
        .init("actorBridge:implicitMember", "actor.none", .background),
        .init("actorBridge:mainMember", "actor.main", .main),
        .init("actorBridge:backgroundMember", "actor.background", .background),
        .init("actorBridge:ioMember", "actor.io", .io),
        .init("actorBridge:asyncBackgroundMember", "actor.asyncBackground", .background),
    ]

    @Test(arguments: cases)
    func memberRunsWhereExpected(_ placement: PlacementCase) async throws {
        let runtime = try await makeRuntime()
        let status = await call(runtime, placement.path, get: placement.isProperty)
        #expect(status == (placement.isProperty ? "success" : "ack"))
        let recorded = placementRecorder.placements(of: placement.key)
        #expect(!recorded.isEmpty)
        #expect(recorded.allSatisfy { $0 == placement.expected }, "recorded \(recorded)")
    }

    @Test func actorBridgeIsSerialised() async throws {
        let runtime = try await makeRuntime()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<12 {
                group.addTask { await call(runtime, "actorBridge:serialWork") }
            }
        }
        #expect(placementRecorder.maximumOverlap == 1)
    }

    @Test(.enabled(if: isDebugBuild, "the check exists only in debug builds"))
    func mismatchedImplicitMembersAreReportedOncePerType() async throws {
        let log = MismatchLog()
        let runtime = try await makeRuntime(expecting: .main, log: log)
        for _ in 0..<3 {
            await call(runtime, "unannotatedBridge:implicitMember")
        }
        await call(runtime, "unannotatedBridge:implicitProperty", get: true)
        for path in explicitPaths {
            await call(runtime, path)
        }
        #expect(log.all.count == 1)
        #expect(log.all.first?.contains("UnannotatedBridge") == true)
        #expect(log.all.first?.contains("JSBridgePlacementNonisolatedTests/Bridges.swift") == true)
    }

    @Test(.enabled(if: !isDebugBuild, "release builds compile the check away"))
    func mismatchedImplicitMembersAreNeverReportedInRelease() async throws {
        let log = MismatchLog()
        let runtime = try await makeRuntime(expecting: .main, log: log)
        for _ in 0..<3 {
            await call(runtime, "unannotatedBridge:implicitMember")
        }
        await call(runtime, "unannotatedBridge:implicitProperty", get: true)
        #expect(placementRecorder.placements(of: "unannotated.none").allSatisfy { $0 == .background })
        #expect(log.all.isEmpty)
    }

    @Test func matchingImplicitMembersAreNotReported() async throws {
        let log = MismatchLog()
        let runtime = try await makeRuntime(expecting: .background, log: log)
        await call(runtime, "unannotatedBridge:implicitMember")
        await call(runtime, "unannotatedBridge:implicitProperty", get: true)
        #expect(log.all.isEmpty)
    }

    @Test(arguments: [BridgeExecution.main, .background])
    func explicitMembersAreNeverReported(_ expected: BridgeExecution) async throws {
        let log = MismatchLog()
        let runtime = try await makeRuntime(expecting: expected, log: log)
        for path in explicitPaths {
            await call(runtime, path)
        }
        #expect(log.all.isEmpty)
    }
}
