import Foundation
import JSBridge
import Synchronization
import Testing
import WebKit

@testable import JSBridgeWebKit

#if canImport(UIKit)
    import UIKit
#endif

/// How long the tests wait for something that must happen. It only decides when a hang is reported, so it is generous:
/// on a freshly booted CI simulator, starting WebKit's processes alone can take over 10 seconds.
let hangTimeout: Duration = .seconds(60)

struct HarnessError: Error, CustomStringConvertible {
    let description: String
}

/// A real `WKWebView` with the endpoint, a runtime with the test bridges, and the transport, wired as an app would
/// wire them. Pages come from ``TestSchemeHandler``; scripts run in the page content world, where the JS client
/// lives.
@MainActor
final class WebHarness: NSObject, WKNavigationDelegate {
    static let allowedOrigin = "app://local"
    static let disallowedOrigin = "app://evil"

    let schemeHandler = TestSchemeHandler()
    let gate = Gate()
    let namespace = NamespaceBridge()
    /// Messages that passed the endpoint's checks and reached its listeners.
    let inbound = Counter()
    let runtime: BridgeRuntime
    let configuration: WKWebViewConfiguration
    private(set) var webView: WKWebView?
    private(set) var endpoint: WebKitEndpoint?
    private(set) var transport: BridgeTransport?
    private(set) var processTerminations = 0
    /// Called from `webViewWebContentProcessDidTerminate(_:)`, as an app's navigation delegate would.
    var resetsOnProcessTermination = true

    init(
        name: String = "NativeBridge",
        origins: [OriginRule] = [.scheme("app", host: "local")],
        allowsSubframes: Bool = true,
        maximumMessageLength: Int = WebKitEndpoint.defaultMaximumMessageLength,
        pendingCapacity: Int = WebKitEndpoint.defaultPendingCapacity
    ) throws {
        runtime = BridgeRuntime(bridgeName: name)
        try runtime.register(TestBridge(gate: gate))
        try runtime.register(namespace)

        configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(schemeHandler, forURLScheme: TestSchemeHandler.scheme)
        super.init()

        let endpoint = try WebKitEndpoint(
            name: name,
            host: configuration.userContentController,
            origins: origins,
            allowsSubframes: allowsSubframes,
            maximumMessageLength: maximumMessageLength,
            requiresStrictName: false,
            pendingCapacity: pendingCapacity
        )
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: configuration)
        webView.navigationDelegate = self
        #if DEBUG
            webView.isInspectable = true
        #endif
        endpoint.attach(to: webView)
        let inbound = inbound
        _ = endpoint.onMessage { _ in inbound.increment() }
        transport = BridgeTransport(endpoint: endpoint, runtime: runtime, disposesEndpoint: true)
        self.endpoint = endpoint
        self.webView = webView
        #if canImport(UIKit)
            let window = UIApplication.shared.connectedScenes
                .compactMap { ($0 as? UIWindowScene)?.windows.first }
                .first
            window?.addSubview(webView)
        #endif
    }

    /// Releases everything this harness holds.
    func close() {
        transport?.dispose()
        transport = nil
        endpoint = nil
        #if canImport(UIKit)
            webView?.removeFromSuperview()
        #endif
        webView?.navigationDelegate = nil
        webView = nil
    }

    /// Drops the harness's references to the transport and the endpoint without disposing them, as an owner that
    /// simply goes away would. The web view stays.
    func releaseBridge() {
        transport = nil
        endpoint = nil
    }

    var callbackName: String { endpoint?.receiveCallbackName ?? "" }

    // MARK: Pages

    /// Serves `html` at `app://<host>/<path>`.
    func serve(_ html: String, host: String = "local", path: String = "index.html") {
        schemeHandler.pages["\(host)/\(path)"] = html
    }

    /// Loads `url` and waits until the document has finished loading.
    func load(_ url: String) async throws {
        guard let webView, let target = URL(string: url) else { throw HarnessError(description: "no web view") }
        webView.load(URLRequest(url: target))
        try await waitForDocument(url)
    }

    /// Waits until the main frame shows `url` and its document has finished loading.
    func waitForDocument(_ url: String, timeout: Duration = hangTimeout) async throws {
        try await waitUntil("document \(url)", timeout: timeout) { [weak self] in
            guard let self, let webView = self.webView, webView.url?.absoluteString == url, !webView.isLoading
            else { return false }
            return (try? await self.evaluate("return document.readyState")) == "complete"
        }
    }

    /// Builds the bridge in the page (`window.bridge`) and returns the protocol version the client reports.
    @discardableResult
    func buildBridge(name: String = "NativeBridge") async throws -> String? {
        try await evaluate(
            """
            window.__events = window.__events || [];
            const bridge = await WebViewBridge.buildNativeBridge(name);
            if (!bridge) return 'null';
            window.bridge = bridge;
            return String(WebViewBridge.PROTOCOL_VERSION);
            """,
            arguments: ["name": name]
        )
    }

    /// Builds the bridge and reports `{ built, error }`, where `error` is the message passed to `onInitError`.
    func buildBridgeReportingError(name: String = "NativeBridge") async throws -> [String: Any] {
        try await evaluateJSON(
            """
            let error = null;
            const bridge = await WebViewBridge.buildNativeBridge(name, { onInitError: (e) => { error = e.message; } });
            if (bridge) window.bridge = bridge;
            return JSON.stringify({ built: !!bridge, error });
            """,
            arguments: ["name": name]
        )
    }

    /// Subscribes the page's bridge to `event`; payloads collect in `window.__events`.
    func listen(to event: String) async throws {
        try await evaluate(
            """
            window.bridge.onEvent(name, (p) => {
              window.__events.push({ name, payload: p === undefined ? '__undefined__' : p });
            });
            """,
            arguments: ["name": event]
        )
    }

    /// The events the page received.
    func receivedEvents() async throws -> [[String: Any]] {
        let text = try await evaluate("return JSON.stringify(window.__events || [])")
        return (text.flatMap(JSONText.array) as? [[String: Any]]) ?? []
    }

    // MARK: Script

    /// Runs `body` as an async function in the page content world of the main frame. The result must be a string
    /// (or `undefined`/`null`, which reads as `nil`).
    @discardableResult
    func evaluate(_ body: String, arguments: [String: String] = [:]) async throws -> String? {
        guard let webView else { throw HarnessError(description: "no web view") }
        return try await withCheckedThrowingContinuation { continuation in
            webView.callAsyncJavaScript(body, arguments: arguments, in: nil, in: .page) { result in
                switch result {
                case .success(let value): continuation.resume(returning: value as? String)
                case .failure(let error): continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Runs `body` and decodes its string result as a JSON object.
    func evaluateJSON(_ body: String, arguments: [String: String] = [:]) async throws -> [String: Any] {
        let text = try await evaluate(body, arguments: arguments)
        guard let text, let object = JSONText.object(text) else {
            throw HarnessError(description: "not a JSON object: \(text ?? "nil")")
        }
        return object
    }

    /// Calls `bridge.<path>(...args)` and returns `{ ok, value }` or `{ ok: false, code, message, name }`.
    func call(_ expression: String) async throws -> [String: Any] {
        try await evaluateJSON(
            """
            try {
              const value = await (\(expression));
              return JSON.stringify({ ok: true, value: value === undefined ? '__undefined__' : value });
            } catch (e) {
              return JSON.stringify({ ok: false, code: e && e.code, message: String(e && e.message), name: e && e.name });
            }
            """
        )
    }

    /// Posts `body` straight to the native handler (bypassing the client) and reports how the promise settled.
    func postRaw(_ bodyExpression: String, name: String = "NativeBridge") async throws -> [String: Any] {
        try await evaluateJSON(
            """
            try {
              const reply = await window.webkit.messageHandlers[name].postMessage(\(bodyExpression));
              return JSON.stringify({ settled: 'resolved', reply: reply === undefined ? null : reply });
            } catch (e) {
              return JSON.stringify({ settled: 'rejected', message: String(e && e.message !== undefined ? e.message : e) });
            }
            """,
            arguments: ["name": name]
        )
    }

    // MARK: Waiting

    func waitUntil(
        _ what: String,
        timeout: Duration = hangTimeout,
        _ condition: @MainActor () async -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw HarnessError(description: "timed out waiting for \(what)")
    }

    // MARK: WKNavigationDelegate

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        processTerminations += 1
        if resetsOnProcessTermination { endpoint?.reset() }
    }
}

final class Counter: Sendable {
    private let value = Mutex(0)
    var count: Int { value.withLock { $0 } }
    func increment() { value.withLock { $0 += 1 } }
}

/// Measures the longest gap between main-thread timer ticks while it runs.
@MainActor
final class MainThreadWatch {
    private var timer: Timer?
    private var last = ContinuousClock.now
    private(set) var longestGap: Duration = .zero

    func start() {
        last = ContinuousClock.now
        longestGap = .zero
        let timer = Timer(timeInterval: 0.005, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @discardableResult
    func stop() -> Duration {
        tick()
        timer?.invalidate()
        timer = nil
        return longestGap
    }

    private func tick() {
        let now = ContinuousClock.now
        longestGap = max(longestGap, now - last)
        last = now
    }
}
