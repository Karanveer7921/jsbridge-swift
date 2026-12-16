import Synchronization

/// Connects an endpoint to a runtime: every request from the page runs in its own task, and its reply is sent
/// back through the endpoint when the task finishes.
///
/// * Requests run concurrently and may be answered out of order; the client correlates by `id`.
/// * `set` requests for the same path run one after another, in arrival order. Other requests do not wait.
/// * Ignored input (not an answerable request) gets no reply.
/// * Request tasks start with ``BridgeExecutors/background`` as their executor preference.
/// * ``dispose()`` cancels every running task; no replies are sent for them.
public final class BridgeTransport: Sendable {
    private struct State {
        var disposed = false
        var subscription: BridgeSubscription?
        var nextTaskID: UInt64 = 0
        var tasks: [UInt64: Task<Void, Never>] = [:]
        /// The last `set` task per path, which the next `set` for that path waits for.
        var setChains: [String: (taskID: UInt64, task: Task<Void, Never>)] = [:]
        var setLaneTask: Task<Void, Never>?
    }

    private let endpoint: any BridgeEndpoint
    private let runtime: BridgeRuntime
    private let disposesEndpoint: Bool
    private let state = Mutex(State())
    /// `set` messages in arrival order. They are decoded one at a time (to learn the path) by a single task.
    private let setLane: AsyncStream<String>.Continuation

    /// - Parameter disposesEndpoint: whether ``dispose()`` also disposes the endpoint. Default `false`: the
    ///   creator owns the endpoint.
    public init(endpoint: any BridgeEndpoint, runtime: BridgeRuntime, disposesEndpoint: Bool = false) {
        self.endpoint = endpoint
        self.runtime = runtime
        self.disposesEndpoint = disposesEndpoint
        let (setMessages, setLane) = AsyncStream.makeStream(of: String.self)
        self.setLane = setLane

        let laneTask = Self.task(preferring: runtime.configuration.executors.background) { [weak self] in
            for await raw in setMessages {
                guard let self else { return }
                self.startSet(raw)
            }
        }
        let subscription = endpoint.onMessage { [weak self] raw in self?.receive(raw) }
        state.withLock {
            $0.setLaneTask = laneTask
            $0.subscription = subscription
        }
    }

    deinit {
        // Not disposed by its owner: stop listening and stop the work. The endpoint stays with its owner unless
        // the transport was told to dispose it.
        shutDown()
    }

    /// `true` once ``dispose()`` has been called.
    public var isDisposed: Bool {
        state.withLock { $0.disposed }
    }

    // MARK: Incoming

    /// Called by the endpoint, on its thread, in arrival order. Only a linear envelope scan happens here; parsing
    /// and everything else run in tasks.
    private func receive(_ raw: String) {
        if isDisposed { return }
        if EnvelopeScanner.scan(raw)?.operation == BridgeOperation.set.rawValue {
            setLane.yield(raw)
        } else {
            start { transport in
                await transport.answer(transport.runtime.codec.decodeRequest(raw))
            }
        }
    }

    /// Decodes a `set` message (on the lane, in arrival order) and chains it after the previous `set` for the
    /// same path.
    private func startSet(_ raw: String) {
        let decoded = runtime.codec.decodeRequest(raw)
        guard case .valid(.set(_, let path, _, _)) = decoded else {
            start { transport in await transport.answer(decoded) }
            return
        }
        start(chainingOn: path) { transport in await transport.answer(decoded) }
    }

    /// Starts a tracked task. With `path`, the task first waits for the previous task chained on that path.
    private func start(chainingOn path: String? = nil, _ body: @escaping @Sendable (BridgeTransport) async -> Void) {
        let executor = runtime.configuration.executors.background
        state.withLock { state in
            guard !state.disposed else { return }
            let id = state.nextTaskID
            state.nextTaskID += 1
            let previous = path.flatMap { state.setChains[$0]?.task }
            // The task cannot finish (and unregister itself) before it is registered: `finish` takes this lock.
            let task = Self.task(preferring: executor) {
                await previous?.value
                if !Task.isCancelled {
                    await body(self)
                }
                self.finish(id, path: path)
            }
            state.tasks[id] = task
            if let path { state.setChains[path] = (id, task) }
        }
    }

    /// A task with `executor` as its executor preference, or a plain task when there is none.
    ///
    /// `Task(executorPreference: nil)` crashes in the Swift runtime of iOS 18 (null dereference while creating the
    /// task); newer runtimes treat `nil` as "no preference". The plain task is the same behaviour.
    private static func task(
        preferring executor: (any TaskExecutor)?,
        _ operation: sending @escaping () async -> Void
    ) -> Task<Void, Never> {
        if let executor {
            Task(executorPreference: executor, operation: operation)
        } else {
            Task(operation: operation)
        }
    }

    private func finish(_ id: UInt64, path: String?) {
        state.withLock { state in
            state.tasks[id] = nil
            if let path, state.setChains[path]?.taskID == id { state.setChains[path] = nil }
        }
    }

    private func answer(_ decoded: DecodeResult) async {
        guard let reply = await runtime.reply(to: decoded) else { return }
        // Disposal cancels the task: its reply is never sent.
        guard !Task.isCancelled, !isDisposed else { return }
        endpoint.send(reply)
    }

    // MARK: Events

    /// Sends an event with an encodable payload. Does nothing after ``dispose()``.
    ///
    /// - Throws: ``BridgeError`` with code `SERIALIZATION_ERROR` if the payload cannot be encoded (for example
    ///   NaN); nothing is sent then. Delivery failures are never thrown.
    public func sendEvent<Payload: Encodable & Sendable>(_ name: String, payload: Payload) throws(BridgeError) {
        if isDisposed { return }
        try send(BridgeEvent(name: name, payload: runtime.codec.encode(payload)))
    }

    /// Sends an event with a JSON payload, for example a literal: `["online": true, "type": "wifi"]`.
    ///
    /// - Throws: ``BridgeError`` with code `SERIALIZATION_ERROR` if the payload holds NaN or infinity.
    public func sendEvent(_ name: String, payload: JSONValue) throws(BridgeError) {
        if isDisposed { return }
        try send(BridgeEvent(name: name, payload: payload))
    }

    /// Sends an event with a `null` payload.
    public func sendEvent(_ name: String) throws(BridgeError) {
        try sendEvent(name, payload: JSONValue.null)
    }

    private func send(_ event: BridgeEvent) throws(BridgeError) {
        endpoint.send(try runtime.codec.encodeEvent(event))
    }

    // MARK: Disposal

    /// Stops listening, cancels every running request task (their replies are not sent) and, if the transport
    /// was created with `disposesEndpoint`, disposes the endpoint. Calling it again does nothing.
    public func dispose() {
        if shutDown(), disposesEndpoint {
            endpoint.dispose()
        }
    }

    /// Returns `false` if the transport was already shut down.
    @discardableResult
    private func shutDown() -> Bool {
        let taken = state.withLock { state -> State? in
            guard !state.disposed else { return nil }
            let taken = state
            state = State()
            state.disposed = true
            return taken
        }
        guard let taken else { return false }
        setLane.finish()
        taken.setLaneTask?.cancel()
        taken.subscription?.cancel()
        for task in taken.tasks.values { task.cancel() }
        return true
    }
}
