import Foundation
import JSBridge
import Testing
import WebKit

@testable import JSBridgeWebKit

/// Reply handlers are answered exactly once, the pending table is bounded, and the endpoint is released with its
/// owner.
extension WebViewSuites {
    @MainActor @Suite struct Lifecycle {
        static let heldRequest =
            #"'{"type":"request","operation":"invoke","id":"dup","payload":{"path":"test:held","args":["#

        static func connectedHarness(pendingCapacity: Int = WebKitEndpoint.defaultPendingCapacity) async throws
            -> WebHarness
        {
            let harness = try WebHarness(pendingCapacity: pendingCapacity)
            harness.serve(TestPages.clientPage())
            try await harness.load("app://local/index.html")
            #expect(try await harness.buildBridge() == "1")
            return harness
        }

        /// Starts `count` held calls; their outcomes collect in `window.__outcomes`.
        static func startHeldCalls(_ harness: WebHarness, count: Int) async throws {
            try await harness.evaluate(
                """
                window.__outcomes = [];
                for (let i = 0; i < \(count); i++) {
                  bridge.test.held('h' + i).then(
                    (v) => window.__outcomes.push({ i, ok: true, v }),
                    (e) => window.__outcomes.push({ i, ok: false, m: e.message }));
                }
                """
            )
        }

        static func outcomes(_ harness: WebHarness) async throws -> [[String: Any]] {
            let text = try await harness.evaluate("return JSON.stringify(window.__outcomes)")
            return (text.flatMap(JSONText.array) as? [[String: Any]]) ?? []
        }

        // MARK: Retain cycle

        @Test func theEndpointIsReleasedWhileTheWebViewLives() async throws {
            let harness = try await Self.connectedHarness()
            defer { harness.close() }
            weak var endpoint: WebKitEndpoint?
            weak var transport: BridgeTransport?
            endpoint = harness.endpoint
            transport = harness.transport
            #expect(endpoint != nil)

            harness.releaseBridge()
            try await harness.waitUntil("endpoint released") { endpoint == nil && transport == nil }

            // The registered trampoline outlives the endpoint and answers for it.
            let echo = try await harness.call("bridge.test.echo('gone?')")
            #expect(echo["ok"] as? Bool == false)
            #expect(echo["message"] as? String == "iOS WebKit reply handler rejected: Bridge endpoint is gone")

            // The name can be registered again on the same controller.
            let again = try WebKitEndpoint(
                userContentController: harness.configuration.userContentController,
                origins: [.scheme("app", host: "local")]
            )
            again.dispose()
        }

        @Test func releasingTheWebViewAndItsOwnerReleasesEverything() async throws {
            weak var endpoint: WebKitEndpoint?
            weak var transport: BridgeTransport?
            weak var webView: WKWebView?
            do {
                let harness = try await Self.connectedHarness()
                endpoint = harness.endpoint
                transport = harness.transport
                webView = harness.webView
                let echo = try await harness.call("bridge.test.echo('x')")
                #expect(echo["value"] as? String == "x")
                harness.releaseBridge()
                harness.close()
            }
            let clock = ContinuousClock.now
            while endpoint != nil || transport != nil || webView != nil, ContinuousClock.now - clock < .seconds(10) {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(endpoint == nil)
            #expect(transport == nil)
            #expect(webView == nil)
        }

        // MARK: Exactly once

        @Test func aSecondReplyThroughTheSameHandlerIsSwallowed() async throws {
            let harness = try await Self.connectedHarness()
            defer { harness.close() }
            let endpoint = try #require(harness.endpoint)
            let settled = try await harness.evaluate(
                """
                window.__outcome = null;
                window.webkit.messageHandlers.NativeBridge.postMessage(\(Self.heldRequest)"once"]}}')
                  .then((r) => { window.__outcome = { ok: true, r }; }, (e) => { window.__outcome = { ok: false, m: e.message }; });
                return 'started';
                """
            )
            #expect(settled == "started")
            try await harness.waitUntil("held") { harness.gate.arrived == 1 }
            try await harness.waitUntil("pending") { endpoint.pendingCount == 1 }

            // Force the path that would reply twice through WebKit.
            let slot = try #require(endpoint.peekPendingSlot(for: "dup"))
            let calls = endpoint.statistics.calls
            #expect(
                slot.reply(#"{"type":"reply","operation":"invoke","id":"dup","status":"success","result":"first"}"#))
            #expect(
                !slot.reply(#"{"type":"reply","operation":"invoke","id":"dup","status":"success","result":"again"}"#))
            #expect(!slot.fail("and again"))
            #expect(endpoint.statistics.calls == calls + 1)
            #expect(endpoint.statistics.swallowed == 2)

            // The real reply finds the slot used: swallowed as well, no crash.
            harness.gate.open()
            try await harness.waitUntil("pending drained") { endpoint.pendingCount == 0 }
            try await harness.waitUntil("outcome") {
                (try? await harness.evaluate("return window.__outcome ? 'y' : 'n'")) == "y"
            }
            let outcome = try await harness.evaluateJSON("return JSON.stringify(window.__outcome)")
            #expect(outcome["ok"] as? Bool == true)
            #expect((outcome["r"] as? String)?.contains("first") == true)
            try await harness.waitUntil("third swallow") { endpoint.statistics.swallowed == 3 }
        }

        // MARK: Pending table

        @Test func theOldestPendingRequestFailsWhenTheTableIsFull() async throws {
            let harness = try await Self.connectedHarness()
            defer { harness.close() }
            let endpoint = try #require(harness.endpoint)
            let capacity = WebKitEndpoint.defaultPendingCapacity
            #expect(capacity == 1024)

            try await Self.startHeldCalls(harness, count: capacity + 1)
            try await harness.waitUntil("one failure", timeout: .seconds(30)) {
                (try? await Self.outcomes(harness).count) == 1
            }
            let first = try #require(try await Self.outcomes(harness).first)
            #expect(first["i"] as? Int == 0)
            #expect(first["ok"] as? Bool == false)
            #expect(first["m"] as? String == "iOS WebKit reply handler rejected: Too many pending bridge requests")
            #expect(endpoint.pendingCount == capacity)

            harness.gate.open()
            try await harness.waitUntil("all settled", timeout: .seconds(30)) {
                (try? await Self.outcomes(harness).count) == capacity + 1
            }
            let outcomes = try await Self.outcomes(harness)
            #expect(outcomes.filter { $0["ok"] as? Bool == true }.count == capacity)
            #expect(endpoint.pendingCount == 0)
            #expect(endpoint.statistics.swallowed == 0)
        }

        @Test func aDuplicateIdFailsTheEarlierRequest() async throws {
            let harness = try await Self.connectedHarness()
            defer { harness.close() }
            let endpoint = try #require(harness.endpoint)
            try await harness.evaluate(
                """
                window.__dups = [];
                const post = (label) => window.webkit.messageHandlers.NativeBridge.postMessage(\(Self.heldRequest)' + JSON.stringify(label) + ']}}')
                  .then((r) => window.__dups.push({ label, ok: true, r }), (e) => window.__dups.push({ label, ok: false, m: e.message }));
                post('first');
                post('second');
                """
            )
            try await harness.waitUntil("first failed") {
                (try? await harness.evaluate("return String(window.__dups.length)")) == "1"
            }
            let early = try await harness.evaluate("return JSON.stringify(window.__dups[0])").flatMap(JSONText.object)
            #expect(early?["label"] as? String == "first")
            #expect(early?["m"] as? String == "Too many pending bridge requests")
            #expect(endpoint.pendingCount == 1)

            harness.gate.open()
            try await harness.waitUntil("second answered") {
                (try? await harness.evaluate("return String(window.__dups.length)")) == "2"
            }
            let late = try await harness.evaluate("return JSON.stringify(window.__dups[1])").flatMap(JSONText.object)
            #expect(late?["label"] as? String == "second")
            #expect(late?["ok"] as? Bool == true)
            try await harness.waitUntil("drained") { endpoint.pendingCount == 0 }
            #expect(endpoint.statistics.swallowed == 0)
        }

        // MARK: Dispose and reset

        @Test func disposingFailsEveryPendingHandlerExactlyOnce() async throws {
            let harness = try await Self.connectedHarness()
            defer { harness.close() }
            let endpoint = try #require(harness.endpoint)
            try await Self.startHeldCalls(harness, count: 500)
            try await harness.waitUntil("500 pending") { endpoint.pendingCount == 500 && harness.gate.arrived == 500 }
            let calls = endpoint.statistics.calls

            harness.transport?.dispose()  // disposes the endpoint too
            #expect(endpoint.isDisposed)
            #expect(endpoint.pendingCount == 0)
            try await harness.waitUntil("500 failures") { (try? await Self.outcomes(harness).count) == 500 }
            let outcomes = try await Self.outcomes(harness)
            #expect(outcomes.allSatisfy { $0["m"] as? String == "iOS WebKit reply handler rejected: Bridge disposed" })
            #expect(endpoint.statistics.calls == calls + 500)
            #expect(endpoint.statistics.swallowed == 0)

            // After dispose the handler is gone from the page.
            let present = try await harness.evaluate(
                "return typeof (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.NativeBridge)"
            )
            #expect(present == "undefined")
            harness.gate.open()
        }

        @Test func resetFailsPendingHandlersAndForgetsTheDocuments() async throws {
            let harness = try await Self.connectedHarness()
            defer { harness.close() }
            let endpoint = try #require(harness.endpoint)
            try await Self.startHeldCalls(harness, count: 3)
            try await harness.waitUntil("3 pending") { endpoint.pendingCount == 3 }
            #expect(endpoint.targetCount == 1)

            endpoint.reset()
            #expect(endpoint.pendingCount == 0)
            #expect(endpoint.targetCount == 0)
            try await harness.waitUntil("3 failures") { (try? await Self.outcomes(harness).count) == 3 }
            #expect(
                try await Self.outcomes(harness).allSatisfy {
                    $0["m"] as? String == "iOS WebKit reply handler rejected: Bridge disposed"
                }
            )

            // The endpoint keeps working; late replies to the reset requests are dropped.
            harness.gate.open()
            let echo = try await harness.call("bridge.test.echo('still here')")
            #expect(echo["value"] as? String == "still here")
            #expect(endpoint.statistics.swallowed == 0)
        }

        @Test func aTerminatedWebContentProcessResetsTheEndpoint() async throws {
            let harness = try await Self.connectedHarness()
            defer { harness.close() }
            let endpoint = try #require(harness.endpoint)
            let webView = try #require(harness.webView)
            try await Self.startHeldCalls(harness, count: 3)
            try await harness.waitUntil("3 pending") { endpoint.pendingCount == 3 }
            let calls = endpoint.statistics.calls

            // Test-only: kill the web content process (its pid is private WebKit state) the way a crash would; the
            // app's navigation delegate is told and calls reset().
            let pid = try #require(webView.value(forKey: "_webProcessIdentifier") as? Int32)
            try #require(pid > 0)
            #expect(kill(pid, SIGKILL) == 0)
            try await harness.waitUntil("termination reported") { harness.processTerminations == 1 }
            #expect(endpoint.pendingCount == 0)
            #expect(endpoint.targetCount == 0)
            #expect(endpoint.statistics.calls == calls + 3)

            harness.gate.open()
            try await harness.load("app://local/index.html")
            #expect(try await harness.buildBridge() == "1")
            let echo = try await harness.call("bridge.test.echo('new process')")
            #expect(echo["value"] as? String == "new process")
            #expect(endpoint.statistics.swallowed == 0)
        }

        // MARK: Web views and names

        @Test func messagesFromAnotherWebViewSharingTheControllerAreRejected() async throws {
            let harness = try await Self.connectedHarness()
            defer { harness.close() }
            let other = WKWebView(frame: .zero, configuration: harness.configuration)
            let delegate = OtherNavigation()
            other.navigationDelegate = delegate
            other.load(URLRequest(url: try #require(URL(string: "app://local/index.html"))))
            try await harness.waitUntil("other web view loaded") { delegate.finished }

            let result: String? = try await withCheckedThrowingContinuation { continuation in
                other.callAsyncJavaScript(
                    """
                    try {
                      await window.webkit.messageHandlers.NativeBridge.postMessage('{}');
                      return 'resolved';
                    } catch (e) { return e.message; }
                    """,
                    arguments: [:],
                    in: nil,
                    in: .page
                ) { result in
                    switch result {
                    case .success(let value): continuation.resume(returning: value as? String)
                    case .failure(let error): continuation.resume(throwing: error)
                    }
                }
            }
            #expect(result == "Unknown web view")
        }

        @Test func twoEndpointNamesWorkIndependently() async throws {
            let harness = try await Self.connectedHarness()
            defer { harness.close() }
            let otherRuntime = BridgeRuntime(bridgeName: "Second")
            try otherRuntime.register(TestBridge(gate: Gate()))
            let second = try WebKitEndpoint(
                name: "Second",
                userContentController: harness.configuration.userContentController,
                origins: [.scheme("app", host: "local")]
            )
            let webView = try #require(harness.webView)
            second.attach(to: webView)
            let transport = BridgeTransport(endpoint: second, runtime: otherRuntime, disposesEndpoint: true)
            defer { transport.dispose() }

            // Registered after the page loaded: the page sees it once it builds that bridge.
            #expect(try await harness.buildBridge(name: "Second") == "1")
            let both = try await harness.evaluate(
                """
                const first = await WebViewBridge.buildNativeBridge('NativeBridge');
                const second = await WebViewBridge.buildNativeBridge('Second');
                return [await first.test.echo('one'), await second.test.echo('two')].join(',');
                """
            )
            #expect(both == "one,two")
            #expect(throws: WebKitEndpointError.nameAlreadyRegistered("Second")) {
                try WebKitEndpoint(
                    name: "Second",
                    userContentController: harness.configuration.userContentController,
                    origins: [.scheme("app", host: "local")]
                )
            }
        }

        @Test func anEventBeforeAnyDocumentConnectedReachesOnlyAnAllowedMainFrame() async throws {
            let harness = try WebHarness()
            defer { harness.close() }
            harness.serve(TestPages.eavesdropperPage())
            harness.serve(TestPages.eavesdropperPage(), host: "evil")

            try await harness.load("app://evil/index.html")
            try harness.transport?.sendEvent("early")
            try await Task.sleep(for: .milliseconds(300))
            #expect(try await harness.evaluate("return String(window.__stolen.length)") == "0")

            try await harness.load("app://local/index.html")
            try harness.transport?.sendEvent("early")
            try await harness.waitUntil("event on the allowed page") {
                (try? await harness.evaluate("return String(window.__stolen.length)")) == "1"
            }
        }
    }
}

@MainActor
private final class OtherNavigation: NSObject, WKNavigationDelegate {
    var finished = false
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finished = true }
}
