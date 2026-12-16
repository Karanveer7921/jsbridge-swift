import Synchronization

/// A channel that moves wire strings between the page and the host. The core never touches WebKit; endpoints
/// only move strings.
public protocol BridgeEndpoint: AnyObject, Sendable {
    /// The endpoint name the page uses (`NativeBridge` by default).
    var name: String { get }
    /// A short platform label, for example `ios-webkit`.
    var platform: String { get }
    /// Delivers a reply or event to the page. Callable from any thread; the endpoint hops where it must.
    func send(_ message: String)
    /// Subscribes to messages from the page. The handler may be called on any thread, in arrival order.
    func onMessage(_ handler: @escaping @Sendable (String) -> Void) -> BridgeSubscription
    /// Releases the channel. Pending replies are failed by the endpoint.
    func dispose()
}

/// Cancels an ``BridgeEndpoint/onMessage(_:)`` subscription. Cancelling more than once does nothing.
public final class BridgeSubscription: Sendable {
    private let onCancel: Mutex<(@Sendable () -> Void)?>

    public init(_ onCancel: @escaping @Sendable () -> Void) {
        self.onCancel = Mutex(onCancel)
    }

    public func cancel() {
        let action = onCancel.withLock { action in
            defer { action = nil }
            return action
        }
        action?()
    }

    public var isCancelled: Bool {
        onCancel.withLock { $0 == nil }
    }
}
