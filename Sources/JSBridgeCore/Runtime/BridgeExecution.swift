import Foundation
import Synchronization

/// Where a bridge member runs when it says so explicitly with `@JSRunOn`.
public enum BridgeExecution: String, Sendable, Hashable, CaseIterable {
    /// The main thread (main actor).
    case main
    /// Off the main thread, on ``BridgeExecutors/background``.
    case background
    /// Off the main thread, on ``BridgeExecutors/io`` (the same pool as `background` unless configured).
    case io
}

/// The pools that serve background work, chosen at run time through Swift's task executor preference.
///
/// The transport starts every request task with ``background`` as its executor preference, so decoding,
/// encoding and non-isolated members run there. Members marked `.io` additionally prefer ``io``.
///
/// Executor preference does not move main-actor code: `@MainActor` members stay on the main thread. A default
/// `actor` bridge stays serialised but runs on the preferred executor's threads; an actor with its own custom
/// executor ignores the preference.
public struct BridgeExecutors: Sendable {
    /// The pool for background work. `nil` is Swift's global concurrent executor.
    public var background: (any TaskExecutor)?
    /// The pool for `.io` members. `nil` is the same pool as ``background``.
    public var io: (any TaskExecutor)?

    public init(background: (any TaskExecutor)? = nil, io: (any TaskExecutor)? = nil) {
        self.background = background
        self.io = io
    }

    /// Plain Swift behaviour: everything on the global concurrent executor.
    public static let `default` = BridgeExecutors()

    /// A task executor backed by a concurrent `DispatchQueue`, for example a dedicated I/O pool.
    public static func dispatchQueueExecutor(label: String, qos: DispatchQoS = .default) -> any TaskExecutor {
        DispatchQueueTaskExecutor(queue: DispatchQueue(label: label, qos: qos, attributes: .concurrent))
    }
}

/// A task executor that runs jobs on a dispatch queue.
final class DispatchQueueTaskExecutor: TaskExecutor {
    let queue: DispatchQueue

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        let executor = asUnownedTaskExecutor()
        queue.async { job.runSynchronously(on: executor) }
    }
}

/// Run-time configuration of a ``BridgeRuntime``.
public struct BridgeConfiguration: Sendable {
    /// The pools for background and I/O work.
    public var executors: BridgeExecutors
    /// The default execution the developer expects for members that do not choose one explicitly (no
    /// `@JSRunOn` and no isolation written on the member or its type). `nil` (the default) disables the check.
    ///
    /// The check never changes behaviour. In debug builds, the first implicit member call per bridge type
    /// compares the actual thread with this expectation and raises an assertion failure on a mismatch, which
    /// usually means the module's Default Actor Isolation setting is not the one intended. `.io` counts as
    /// `.background`. Release builds compile the check away.
    public var expectedDefaultExecution: BridgeExecution?

    /// Receives the mismatch message instead of `assertionFailure` (tests).
    var executionMismatchHandler: (@Sendable (String) -> Void)?

    public init(executors: BridgeExecutors = .default, expectedDefaultExecution: BridgeExecution? = nil) {
        self.executors = executors
        self.expectedDefaultExecution = expectedDefaultExecution
    }

    public static let `default` = BridgeConfiguration()
}

/// The once-per-bridge-type state of the default-execution check.
final class ImplicitExecutionCheck: Sendable {
    let expected: BridgeExecution
    private let report: @Sendable (String) -> Void
    private let checkedTypes = Mutex<Set<ObjectIdentifier>>([])

    init(expected: BridgeExecution, report: (@Sendable (String) -> Void)?) {
        self.expected = expected
        self.report = report ?? { message in assertionFailure(message) }
    }

    func check(_ type: Any.Type, member: String, fileID: String) {
        let isFirst = checkedTypes.withLock { $0.insert(ObjectIdentifier(type)).inserted }
        guard isFirst else { return }
        let onMain = Self.isMainThread
        let expectsMain = expected == .main
        guard onMain != expectsMain else { return }
        let typeName = String(describing: type)
        if onMain {
            report(
                "JSBridge: members of \(typeName) (\(fileID)) run on the main thread, but expectedDefaultExecution "
                    + "is .\(expected.rawValue) (checked at '\(member)'). Its module probably uses Default Actor "
                    + "Isolation = MainActor. Put bridges in a nonisolated module, or write the class nonisolated."
            )
        } else {
            report(
                "JSBridge: members of \(typeName) (\(fileID)) run off the main thread, but "
                    + "expectedDefaultExecution is .main (checked at '\(member)'). Its module probably uses Default "
                    + "Actor Isolation = nonisolated. Set it to MainActor, or write the class @MainActor."
            )
        }
    }

    private static var isMainThread: Bool {
        #if canImport(Darwin)
            return pthread_main_np() != 0
        #else
            return Thread.isMainThread
        #endif
    }
}

extension BridgeCodec {
    /// Implementation detail of generated adapters; do not call directly.
    ///
    /// Generated code calls it at the start of a member whose execution is implicit. It is a no-op unless the
    /// runtime has an ``BridgeConfiguration/expectedDefaultExecution``, and in release builds.
    public func _checkImplicitExecution(_ type: Any.Type, _ member: String, _ fileID: String) {
        #if DEBUG
            executionCheck?.check(type, member: member, fileID: fileID)
        #endif
    }

    /// This codec carrying `configuration`, with fresh check state when the check is enabled.
    func configured(with configuration: BridgeConfiguration) -> BridgeCodec {
        var codec = self
        codec.configuration = configuration
        codec.executionCheck = configuration.expectedDefaultExecution.map {
            ImplicitExecutionCheck(expected: $0, report: configuration.executionMismatchHandler)
        }
        return codec
    }
}
