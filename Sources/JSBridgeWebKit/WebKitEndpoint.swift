import Foundation
import JSBridgeCore
import Synchronization
import WebKit
import os

/// Ids, codes and reasons only; never payloads.
let logger = Logger(subsystem: "in.karanxdev.jsbridge", category: "JSBridge")

/// Why a ``WebKitEndpoint`` could not be created.
public enum WebKitEndpointError: Error, Sendable, Hashable, CustomStringConvertible {
    /// No origin rules were given. Rules are mandatory.
    case noOriginRules
    /// An origin rule could not be read, for example `https://example.com/path`.
    case invalidOriginRule(String)
    /// The name is empty, or (with strict name validation) not made of `A-Z a-z 0-9 _` only.
    case invalidName(String)
    /// Another live endpoint already uses this name on the user content controller.
    case nameAlreadyRegistered(String)
    /// The maximum message length is not positive.
    case invalidMaximumMessageLength(Int)

    public var description: String {
        switch self {
        case .noOriginRules: "At least one origin rule is required"
        case .invalidOriginRule(let rule): "Invalid origin rule '\(rule)'"
        case .invalidName(let name): "Invalid endpoint name '\(name)'"
        case .nameAlreadyRegistered(let name): "An endpoint named '\(name)' is already registered"
        case .invalidMaximumMessageLength(let length): "Invalid maximum message length \(length)"
        }
    }
}

/// The WKWebView channel: requests arrive through a script message handler with reply in the page content world,
/// replies go back through each message's own reply handler, and events are delivered with `callAsyncJavaScript`.
///
/// ```swift
/// let configuration = WKWebViewConfiguration()
/// let endpoint = try WebKitEndpoint(
///     userContentController: configuration.userContentController,
///     origins: [.exact("https://app.example.com")]
/// )
/// let webView = WKWebView(frame: .zero, configuration: configuration)
/// endpoint.attach(to: webView)
/// let transport = BridgeTransport(endpoint: endpoint, runtime: runtime, disposesEndpoint: true)
/// webView.load(URLRequest(url: appURL))
/// ```
///
/// Create the endpoint before the page loads: the JS client looks for the handler once, when the page builds its
/// bridge. Every message is checked against the origin rules and must come from the attached web view.
///
/// The app owns the web view's navigation delegate. Call ``reset()`` from
/// `webViewWebContentProcessDidTerminate(_:)`.
///
/// Every WebKit reply handler is called exactly once: with the reply, or with an error message the JS client
/// turns into a `NATIVE_ERROR` reply for that request (for example `Origin not allowed`, `Invalid bridge request`,
/// `Too many pending bridge requests`, `Bridge disposed`).
@MainActor
public final class WebKitEndpoint: BridgeEndpoint {
    /// The default for `maximumMessageLength`: 16 Mi UTF-16 code units.
    public nonisolated static let defaultMaximumMessageLength = 16 * 1024 * 1024
    /// Requests waiting for a reply at most; when exceeded, the oldest fails.
    nonisolated static let defaultPendingCapacity = 1024

    public nonisolated let name: String
    public nonisolated var platform: String { "ios-webkit" }
    /// The global function the JS client installs for events, `__<sanitized name>_ios_receive__`.
    public nonisolated let receiveCallbackName: String
    public nonisolated let originRules: [OriginRule]
    /// Whether messages from subframes are accepted. When `false`, only the main frame may talk to the bridge.
    public nonisolated let allowsSubframes: Bool
    /// Longer messages (in UTF-16 code units) are rejected before they are read.
    public nonisolated let maximumMessageLength: Int

    private struct Shared: ~Copyable {
        var disposed = false
        var pending: PendingReplies
        var listeners: [UInt64: @Sendable (String) -> Void] = [:]
        var nextListener: UInt64 = 0
    }

    private nonisolated let shared: Mutex<Shared>
    /// Accepted messages are classified here, in arrival order, off the main thread.
    private nonisolated let intake = DispatchQueue(label: "in.karanxdev.jsbridge.webkit-intake", qos: .userInitiated)
    nonisolated let statistics = ReplyStatistics()

    private weak var host: (any ScriptMessageHost)?
    private var trampoline: WeakReplyHandler?
    private var delivery: (any EventDelivery)?

    /// Registers the endpoint's message handler on `userContentController`, in the page content world.
    ///
    /// - Parameters:
    ///   - name: the name the web app passes to `buildNativeBridge(name)`.
    ///   - origins: the origins allowed to use the bridge. Required, not empty.
    ///   - allowsSubframes: whether subframes whose origin passes the rules may use the bridge.
    ///   - maximumMessageLength: messages longer than this (in UTF-16 code units) are rejected.
    ///   - requiresStrictName: whether a name outside `A-Z a-z 0-9 _` throws (otherwise a warning is logged).
    /// - Throws: ``WebKitEndpointError``.
    public convenience init(
        name: String = BridgeConstants.defaultBridgeName,
        userContentController: WKUserContentController,
        origins: [OriginRule],
        allowsSubframes: Bool = true,
        maximumMessageLength: Int = WebKitEndpoint.defaultMaximumMessageLength,
        requiresStrictName: Bool = false
    ) throws(WebKitEndpointError) {
        try self.init(
            name: name,
            host: userContentController,
            origins: origins,
            allowsSubframes: allowsSubframes,
            maximumMessageLength: maximumMessageLength,
            requiresStrictName: requiresStrictName,
            pendingCapacity: Self.defaultPendingCapacity
        )
    }

    init(
        name: String,
        host: any ScriptMessageHost,
        origins: [OriginRule],
        allowsSubframes: Bool,
        maximumMessageLength: Int,
        requiresStrictName: Bool,
        pendingCapacity: Int
    ) throws(WebKitEndpointError) {
        guard !name.isEmpty else { throw .invalidName(name) }
        let isPlainName = name.utf8.allSatisfy { c in
            (0x30...0x39).contains(c) || (0x41...0x5A).contains(c) || (0x61...0x7A).contains(c) || c == 0x5F
        }
        if !isPlainName {
            if requiresStrictName { throw .invalidName(name) }
            logger.warning(
                "Endpoint name '\(name, privacy: .public)' has characters outside A-Z a-z 0-9 _; the page must use it exactly"
            )
        }
        guard !origins.isEmpty else { throw .noOriginRules }
        if let invalid = origins.first(where: { !$0.isValid }) { throw .invalidOriginRule(invalid.description) }
        guard maximumMessageLength > 0 else { throw .invalidMaximumMessageLength(maximumMessageLength) }

        self.name = name
        self.receiveCallbackName = JavaScriptText.receiveCallbackName(forEndpointName: name)
        self.originRules = origins
        self.allowsSubframes = allowsSubframes
        self.maximumMessageLength = maximumMessageLength
        self.shared = Mutex(Shared(pending: PendingReplies(capacity: pendingCapacity)))
        self.host = host

        let trampoline = WeakReplyHandler(self)
        guard HandlerRegistry.register(trampoline, name: name, on: host) else { throw .nameAlreadyRegistered(name) }
        self.trampoline = trampoline
    }

    deinit {
        // Released without dispose(): no reply can come any more, so fail what is still waiting. The registered
        // trampoline answers later messages itself and is replaced when the name is registered again.
        let slots = shared.withLock { $0.pending.takeAll() }
        guard !slots.isEmpty else { return }
        Self.onMain {
            for slot in slots { slot.fail("Bridge disposed") }
        }
    }

    /// Attaches the web view whose configuration holds the user content controller. Messages from any other web
    /// view are rejected, and events are delivered to this one. Call it before the page loads.
    public func attach(to webView: WKWebView) {
        attach(FrameDelivery(evaluator: webView, webView: webView))
    }

    func attach(_ delivery: any EventDelivery) {
        guard !isDisposed else { return }
        self.delivery = delivery
    }

    /// Fails every waiting reply handler and forgets the documents that connected. Call it when the web content
    /// process terminated (`webViewWebContentProcessDidTerminate(_:)`): those documents are gone. The endpoint
    /// keeps working for the next page.
    public func reset() {
        let slots = shared.withLock { $0.pending.takeAll() }
        for slot in slots { slot.fail("Bridge disposed") }
        delivery?.forgetTargets()
    }

    // MARK: BridgeEndpoint

    public nonisolated func onMessage(_ handler: @escaping @Sendable (String) -> Void) -> BridgeSubscription {
        let id = shared.withLock { shared -> UInt64? in
            guard !shared.disposed else { return nil }
            let id = shared.nextListener
            shared.nextListener += 1
            shared.listeners[id] = handler
            return id
        }
        guard let id else { return BridgeSubscription {} }
        return BridgeSubscription { [weak self] in
            _ = self?.shared.withLock { $0.listeners.removeValue(forKey: id) }
        }
    }

    /// Routes a reply (`reply`/`ack`) to the reply handler of its request, or delivers an event to the connected
    /// documents. Callable from any thread. A reply for a request that is no longer waiting is dropped.
    public nonisolated func send(_ message: String) {
        guard let envelope = EnvelopeScanner.scan(message) else {
            logger.debug("Outgoing message dropped: not a JSON object")
            return
        }
        switch envelope.type {
        case BridgeConstants.MessageType.reply?, BridgeConstants.MessageType.ack?:
            guard let id = envelope.id else { return }
            let slot = shared.withLock { $0.disposed ? nil : $0.pending.take(id) }
            guard let slot else {
                logger.debug("Reply dropped: request \(id, privacy: .public) is not waiting")
                return
            }
            Self.onMain { slot.reply(message) }
        case BridgeConstants.MessageType.event?:
            guard !isDisposed else { return }
            Self.onMain { [weak self] in self?.deliverEvent(message) }
        default:
            logger.debug("Outgoing message dropped: unknown type")
        }
    }

    /// Fails every waiting reply handler with `Bridge disposed`, removes the message handler and forgets the
    /// connected documents. Callable from any thread; calling it again does nothing.
    public nonisolated func dispose() {
        let slots = shared.withLock { shared -> [ReplySlot]? in
            guard !shared.disposed else { return nil }
            shared.disposed = true
            shared.listeners = [:]
            return shared.pending.takeAll()
        }
        guard let slots else { return }
        Self.onMain { [weak self] in
            for slot in slots { slot.fail("Bridge disposed") }
            self?.unregister()
        }
    }

    nonisolated var isDisposed: Bool {
        shared.withLock { $0.disposed }
    }

    nonisolated var pendingCount: Int {
        shared.withLock { $0.pending.count }
    }

    /// The waiting slot for `id`, left in the table (tests use it to force a second reply).
    nonisolated func peekPendingSlot(for id: String) -> ReplySlot? {
        shared.withLock { $0.pending.peek(id) }
    }

    var targetCount: Int {
        delivery?.targetCount ?? 0
    }

    private func unregister() {
        if let trampoline, let host {
            HandlerRegistry.unregister(trampoline, name: name, on: host)
        }
        trampoline = nil
        delivery?.forgetTargets()
        delivery = nil
    }

    // MARK: Incoming

    /// Checks a message on the main thread (web view, frame, origin, body type, length) and passes it to the
    /// intake queue. Rejected messages are never logged with their payload.
    func receive(_ message: WKScriptMessage, replyHandler: @escaping ReplySlot.Handler) {
        let slot = ReplySlot(replyHandler, statistics: statistics)
        guard !isDisposed else {
            slot.fail("Bridge disposed")
            return
        }
        guard let delivery, delivery.isAttached(to: message.webView) else {
            logger.info("Message rejected: not from the attached web view")
            slot.fail("Unknown web view")
            return
        }
        let frame = message.frameInfo
        let securityOrigin = frame.securityOrigin
        let origin = PageOrigin(scheme: securityOrigin.protocol, host: securityOrigin.host, port: securityOrigin.port)
        guard allowsSubframes || frame.isMainFrame, originRules.contains(where: { $0.matches(origin) }) else {
            logger.info("Message rejected: origin or frame not allowed (main frame: \(frame.isMainFrame))")
            slot.fail("Origin not allowed")
            return
        }
        guard let raw = message.body as? String else {
            logger.info("Message rejected: the body is not a string")
            slot.fail("Invalid message body")
            return
        }
        guard raw.utf16.count <= maximumMessageLength else {
            logger.info("Message rejected: longer than \(self.maximumMessageLength) UTF-16 code units")
            slot.fail("Message too large")
            return
        }
        let candidate = delivery.addCandidate(frame: frame, origin: origin.serialized)
        intake.async { [weak self] in
            guard let self else {
                Self.onMain { slot.fail("Bridge endpoint is gone") }
                return
            }
            self.classify(raw, slot: slot, candidate: candidate)
        }
    }

    /// Runs on the intake queue. Unanswerable input is rejected here, so the transport's silence for it never
    /// leaves a reply handler waiting; answerable requests wait in the pending table and go to the listeners.
    private nonisolated func classify(_ raw: String, slot: ReplySlot, candidate: UInt64) {
        let id: String
        let connects: Bool
        switch BridgeCodec.default.decodeRequest(raw) {
        case .ignored:
            Self.onMain { [weak self] in
                slot.fail("Invalid bridge request")
                self?.delivery?.resolveCandidate(candidate, connected: false)
            }
            return
        case .invalid(let invalidID, _, _):
            id = invalidID
            connects = false
        case .valid(let request):
            id = request.id
            connects = request.operation == .`init`
        }

        let accepted = shared.withLock { shared -> (displaced: [ReplySlot], listeners: [@Sendable (String) -> Void])? in
            guard !shared.disposed else { return nil }
            let displaced = shared.pending.insert(slot, id: id)
            return (displaced, Array(shared.listeners.sorted { $0.key < $1.key }.map(\.value)))
        }
        guard let accepted else {
            Self.onMain { slot.fail("Bridge disposed") }
            return
        }
        // Queued before the listeners run, so the frame is a target before any reply or event can follow.
        Self.onMain { [weak self] in
            for displaced in accepted.displaced { displaced.fail("Too many pending bridge requests") }
            self?.delivery?.resolveCandidate(candidate, connected: connects)
        }
        for listener in accepted.listeners { listener(raw) }
    }

    // MARK: Events

    private func deliverEvent(_ message: String) {
        guard !isDisposed, let delivery else {
            logger.debug("Event dropped: no web view attached")
            return
        }
        delivery.deliver(message, callbackName: receiveCallbackName, rules: originRules)
    }

    /// Runs `body` on the main actor: now when already on the main thread, otherwise queued in order.
    nonisolated static func onMain(_ body: @escaping @MainActor @Sendable () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(body)
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated(body) }
        }
    }
}
