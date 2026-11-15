import Foundation
import JSBridge
import Synchronization

// Shared by the two thread-placement test targets, which declare the same bridges in modules with different default
// actor isolation. This module itself uses no default isolation, so its globals are non-isolated.

/// Where a member ran: on the main thread, or on one of the recording executors (`nil` for any other thread).
public struct Placement: Equatable, Sendable, CustomStringConvertible {
    public let onMain: Bool
    public let pool: String?

    public static let main = Placement(onMain: true, pool: nil)
    public static let background = Placement(onMain: false, pool: PlacementExecutors.backgroundName)
    public static let io = Placement(onMain: false, pool: PlacementExecutors.ioName)

    public var description: String { onMain ? "main" : (pool ?? "other thread") }
}

/// Task executors that mark their threads, so a member can tell which pool runs it.
public enum PlacementExecutors {
    public static let backgroundName = "background"
    public static let ioName = "io"

    fileprivate static let key = DispatchSpecificKey<String>()

    public static let background: any TaskExecutor = RecordingExecutor(name: backgroundName)
    public static let io: any TaskExecutor = RecordingExecutor(name: ioName)

    public static var executors: BridgeExecutors { BridgeExecutors(background: background, io: io) }

    /// The pool running the current code, if it is one of the recording executors.
    public static var currentPool: String? { DispatchQueue.getSpecific(key: key) }
}

private final class RecordingExecutor: TaskExecutor {
    let queue: DispatchQueue

    init(name: String) {
        queue = DispatchQueue(label: "placement.\(name)", attributes: .concurrent)
        queue.setSpecific(key: PlacementExecutors.key, value: name)
    }

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        let executor = asUnownedTaskExecutor()
        queue.async { job.runSynchronously(on: executor) }
    }
}

/// Records where each member ran, by key (`"<class>.<member>"`).
public final class PlacementRecorder: Sendable {
    private let placements = Mutex<[String: [Placement]]>([:])
    private let active = Mutex((current: 0, maximum: 0))

    public init() {}

    public func record(_ key: String) {
        let placement = Placement(onMain: pthread_main_np() != 0, pool: PlacementExecutors.currentPool)
        placements.withLock { $0[key, default: []].append(placement) }
    }

    public func placements(of key: String) -> [Placement] { placements.withLock { $0[key] ?? [] } }

    /// Runs a few milliseconds of synchronous work and tracks how many such calls overlap.
    public func overlappingWork() {
        active.withLock { state in
            state.current += 1
            state.maximum = max(state.maximum, state.current)
        }
        usleep(2_000)
        active.withLock { $0.current -= 1 }
    }

    public var maximumOverlap: Int { active.withLock { $0.maximum } }
}

/// Whether this is a debug build. The default-execution check exists only there; release builds compile it away.
#if DEBUG
    public let isDebugBuild = true
#else
    public let isDebugBuild = false
#endif

/// The recorder the bridges of both placement targets write to.
public let placementRecorder = PlacementRecorder()

/// Records where the calling member runs.
public func recordPlacement(_ key: String) { placementRecorder.record(key) }

/// Collects default-execution mismatch reports.
public final class MismatchLog: Sendable {
    private let messages = Mutex<[String]>([])

    public init() {}

    public func append(_ message: String) { messages.withLock { $0.append(message) } }

    public var all: [String] { messages.withLock { $0 } }
}

/// Sends one `invoke` (or `get`) request to `runtime` and returns the reply's status.
@discardableResult
public func call(_ runtime: BridgeRuntime, _ path: String, get: Bool = false) async -> String {
    let operation = get ? "get" : "invoke"
    let payload = get ? #"{"path":"\#(path)"}"# : #"{"path":"\#(path)","args":[]}"#
    let request = #"{"type":"request","operation":"\#(operation)","id":"p","payload":\#(payload)}"#
    guard let reply = await runtime.handle(rawMessage: request),
        case .object(let object) = try? JSONValue.parse(reply),
        case .string(let status) = object["status"]
    else { return "no reply" }
    if status == "error", case .object(let error) = object["error"], case .string(let message) = error["message"] {
        return "error: \(message)"
    }
    return status
}
