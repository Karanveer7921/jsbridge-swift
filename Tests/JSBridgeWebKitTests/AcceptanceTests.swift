import Foundation
import JSBridge
import Testing
import WebKit

@testable import JSBridgeWebKit

/// All suites that drive a real `WKWebView` run one test at a time: they share the main thread, and some measure
/// its responsiveness. The time limit only catches hangs: a test of seconds has taken two minutes on a CI simulator.
@MainActor @Suite(.serialized, .timeLimit(.minutes(5))) struct WebViewSuites {}

/// End-to-end behaviour of the channel, with the real JS client in a real `WKWebView`.
extension WebViewSuites {
    @MainActor @Suite struct Acceptance {
        let harness: WebHarness

        init() throws {
            harness = try WebHarness()
            harness.serve(TestPages.clientPage())
        }

        func openAllowedPage() async throws {
            try await harness.load("app://local/index.html")
            #expect(try await harness.buildBridge() == "1")
        }

        @Test func buildingTheBridgeResolvesWithProtocolVersionOne() async throws {
            defer { harness.close() }
            try await harness.load("app://local/index.html")
            // The client bundle under test must speak protocol 1.
            #expect(try await harness.evaluate("return String(WebViewBridge.PROTOCOL_VERSION)") == "1")
            #expect(try await harness.buildBridge() == "1")
            #expect(try await harness.evaluate("return typeof window.bridge") == "function")
            #expect(harness.endpoint?.targetCount == 1)
        }

        @Test func valueVoidNullAndErrorRepliesReachThePage() async throws {
            defer { harness.close() }
            try await openAllowedPage()

            let value = try await harness.call("bridge.test.echo('hello')")
            #expect(value["ok"] as? Bool == true)
            #expect(value["value"] as? String == "hello")

            let void = try await harness.call("bridge.test.nothing()")
            #expect(void["value"] as? String == "__undefined__")

            let null = try await harness.call("bridge.test.nothingThere()")
            #expect(null["ok"] as? Bool == true)
            #expect(null["value"] is NSNull)

            let error = try await harness.call("bridge.test.fail()")
            #expect(error["ok"] as? Bool == false)
            #expect(error["code"] as? String == "NATIVE_ERROR")
            #expect(error["message"] as? String == "Deliberate failure")
        }

        @Test func eventsArriveWithNullAndWithAwkwardText() async throws {
            defer { harness.close() }
            try await openAllowedPage()
            try await harness.listen(to: "ping")
            try await harness.listen(to: "text")
            let awkward = "quote \" backslash \\ newline \n separator \u{2028} emoji 😀 </script>"

            try harness.transport?.sendEvent("ping")
            try harness.transport?.sendEvent("text", payload: awkward)

            try await harness.waitUntil("two events") { (try? await harness.receivedEvents().count) == 2 }
            let events = try await harness.receivedEvents()
            #expect(events[0]["name"] as? String == "ping")
            #expect(events[0]["payload"] is NSNull)
            #expect(events[1]["name"] as? String == "text")
            #expect(events[1]["payload"] as? String == awkward)
        }

        @Test func eventsDoNotReachAPageThatNavigatedToADisallowedOrigin() async throws {
            defer { harness.close() }
            harness.serve(TestPages.eavesdropperPage(), host: "evil")
            harness.serve(TestPages.eavesdropperPage(), path: "receiver.html")
            try await openAllowedPage()
            try await harness.listen(to: "ping")
            try harness.transport?.sendEvent("ping")
            try await harness.waitUntil("event on the allowed page") {
                (try? await harness.receivedEvents().count) == 1
            }

            // The page itself navigates away; the new document defines the receive callback.
            _ = try? await harness.evaluate("location.href = 'app://evil/index.html'")
            try await harness.waitForDocument("app://evil/index.html")
            #expect(try await harness.evaluate("return typeof window.\(harness.callbackName)") == "function")
            try harness.transport?.sendEvent("ping", payload: "secret")
            try await Task.sleep(for: .milliseconds(500))
            #expect(try await harness.evaluate("return String(window.__stolen.length)") == "0")

            // Control: the same eavesdropper at the allowed origin does receive events, so the delivery reached the
            // disallowed page and was stopped there by the origin check.
            _ = try? await harness.evaluate("location.href = 'app://local/receiver.html'")
            try await harness.waitForDocument("app://local/receiver.html")
            try harness.transport?.sendEvent("ping", payload: "public")
            try await harness.waitUntil("event on the allowed eavesdropper") {
                (try? await harness.evaluate("return String(window.__stolen.length)")) == "1"
            }
        }

        @Test func requestsFromADisallowedOriginAreRejected() async throws {
            defer { harness.close() }
            harness.serve(TestPages.clientPage(), host: "evil")
            try await harness.load("app://evil/index.html")

            let build = try await harness.buildBridgeReportingError()
            #expect(build["built"] as? Bool == false)
            let message = try #require(build["error"] as? String)
            #expect(message.hasPrefix("iOS WebKit reply handler rejected:"))
            #expect(message.contains("Origin not allowed"))

            let raw = try await harness.postRaw(
                #"'{"type":"request","operation":"invoke","id":"x1","payload":{"path":"test:echo","args":["a"]}}'"#
            )
            #expect(raw["settled"] as? String == "rejected")
            #expect(raw["message"] as? String == "Origin not allowed")
            #expect(harness.inbound.count == 0)
        }

        @Test func repliesMayArriveOutOfOrder() async throws {
            defer { harness.close() }
            try await openAllowedPage()
            let result = try await harness.evaluate(
                """
                const order = [];
                const all = [bridge.test.slow('slow', 2000).then((v) => order.push(v))];
                for (let i = 0; i < 5; i++) all.push(bridge.test.slow('fast' + i, 10).then((v) => order.push(v)));
                await Promise.all(all);
                return JSON.stringify({ order });
                """
            )
            let object = try #require(result.flatMap(JSONText.object))
            let order = try #require(object["order"] as? [String])
            #expect(order.count == 6)
            #expect(order.last == "slow")
            #expect(Set(order.prefix(5)) == Set((0..<5).map { "fast\($0)" }))
        }

        @Test func assignmentsToOnePropertyApplyInOrder() async throws {
            defer { harness.close() }
            try await openAllowedPage()
            for round in 0..<100 {
                let calls = harness.endpoint?.statistics.calls ?? 0
                try await harness.evaluate("bridge.ns.x = \(2 * round + 1); bridge.ns.x = \(2 * round + 2);")
                try await harness.waitUntil("both assignments answered") {
                    (harness.endpoint?.statistics.calls ?? 0) >= calls + 2
                }
                #expect(harness.namespace.x == 2 * round + 2)
                let read = try await harness.call("bridge.ns.x")
                #expect(read["value"] as? Int == 2 * round + 2)
            }
        }

        @Test func reloadingConnectsAgainAndStaleRepliesAreHarmless() async throws {
            defer { harness.close() }
            try await openAllowedPage()
            try await harness.evaluate("window.__held = bridge.test.held('stale'); window.__marker = 1;")
            try await harness.waitUntil("held request arrived") { harness.gate.arrived == 1 }

            harness.webView?.reload()
            try await harness.waitUntil("new document") {
                let state = try? await harness.evaluate("return String(window.__marker) + document.readyState")
                return state == "undefinedcomplete"
            }
            #expect(try await harness.buildBridge() == "1")
            // The reply to the request of the old document goes to its reply handler, once.
            harness.gate.open()
            try await harness.waitUntil("no pending replies") { harness.endpoint?.pendingCount == 0 }
            let echo = try await harness.call("bridge.test.echo('after reload')")
            #expect(echo["value"] as? String == "after reload")
            #expect(harness.endpoint?.statistics.swallowed == 0)
            #expect(harness.endpoint?.targetCount == 1)
        }

        @Test func anEndpointNameWithADashWorksEndToEnd() async throws {
            harness.close()
            let named = try WebHarness(name: "My-Bridge")
            defer { named.close() }
            named.serve(TestPages.clientPage())
            try await named.load("app://local/index.html")
            #expect(named.callbackName == "__My_2d_Bridge_ios_receive__")
            #expect(try await named.buildBridge(name: "My-Bridge") == "1")
            #expect(try await named.evaluate("return typeof window.__My_2d_Bridge_ios_receive__") == "function")
            let echo = try await named.call("bridge.test.echo('dash')")
            #expect(echo["value"] as? String == "dash")
            try await named.listen(to: "ping")
            try named.transport?.sendEvent("ping", payload: 7)
            try await named.waitUntil("event") { (try? await named.receivedEvents().count) == 1 }
            #expect(try await named.receivedEvents().first?["payload"] as? Int == 7)
        }
    }
}
