import Foundation
import JSBridge
import Testing
import WebKit

@testable import JSBridgeWebKit

/// Hostile page input: nothing crashes or hangs, and the main thread stays responsive (gaps under
/// ``responsiveLimit``).
extension WebViewSuites {
    @MainActor @Suite struct HostileInput {
        /// Far below a noticeable hang, with room for shared CI machines (gaps of about 160 ms were seen there).
        static let responsiveLimit: Duration = .milliseconds(500)

        let harness: WebHarness
        let watch = MainThreadWatch()

        init() throws {
            harness = try WebHarness()
            harness.serve(TestPages.clientPage())
        }

        func connect() async throws {
            try await harness.load("app://local/index.html")
            #expect(try await harness.buildBridge() == "1")
        }

        /// Runs `body` while measuring the main thread, then checks the endpoint still answers.
        func measured(_ what: String, _ body: () async throws -> Void) async throws {
            watch.start()
            try await body()
            let gap = watch.stop()
            #expect(gap < Self.responsiveLimit, "\(what): main thread blocked for \(gap)")
            let echo = try await harness.call("bridge.test.echo('alive')")
            #expect(echo["value"] as? String == "alive", "\(what): bridge no longer answers")
        }

        @Test(arguments: ["new ArrayBuffer(8)", "({ a: 1 })", "42", "[1, 2]", "true", "null"])
        func nonStringBodiesAreRejected(body: String) async throws {
            defer { harness.close() }
            try await connect()
            let before = harness.inbound.count
            try await measured(body) {
                let result = try await harness.postRaw(body)
                #expect(result["settled"] as? String == "rejected")
                #expect(result["message"] as? String == "Invalid message body")
            }
            #expect(harness.inbound.count == before + 1)  // only the liveness check got through
        }

        @Test func aFunctionBodyNeverReachesNative() async throws {
            defer { harness.close() }
            try await connect()
            let before = harness.inbound.count
            let result = try await harness.evaluate(
                """
                const settled = window.webkit.messageHandlers.NativeBridge.postMessage(() => 1)
                  .then(() => 'resolved', (e) => 'rejected: ' + e.name);
                const timeout = new Promise((r) => setTimeout(() => r('unsettled'), 1000));
                try { return await Promise.race([settled, timeout]); } catch (e) { return 'threw: ' + e.name; }
                """
            )
            // iOS 18 rejects with DataCloneError; newer WebKit may never settle. Either way nothing reached native.
            #expect(result?.hasPrefix("resolved") == false)
            #expect(harness.inbound.count == before)
            #expect(harness.endpoint?.pendingCount == 0)
        }

        @Test func deeplyNestedObjectsAroundTheEnvelopeAreRejected() async throws {
            defer { harness.close() }
            try await connect()
            try await measured("100 000 nested objects") {
                let result = try await harness.postRaw("'{\"a\":'.repeat(100000) + '1' + '}'.repeat(100000)")
                #expect(result["settled"] as? String == "rejected")
                #expect(result["message"] as? String == "Invalid bridge request")
            }
            try await measured("100 000 nested objects inside the envelope") {
                let result = try await harness.postRaw("'{'.repeat(100000) + '}'.repeat(100000)")
                #expect(result["settled"] as? String == "rejected")
            }
        }

        @Test func deeplyNestedArgumentsAreAnInvalidRequest() async throws {
            defer { harness.close() }
            try await connect()
            try await measured("100 000 nested arrays in args") {
                let result = try await harness.postRaw(
                    #"'{"type":"request","operation":"invoke","id":"deep","payload":{"path":"test:echo","args":' + '['.repeat(100000) + ']'.repeat(100000) + '}}'"#
                )
                #expect(result["settled"] as? String == "resolved")
                let reply = try #require((result["reply"] as? String).flatMap(JSONText.object))
                #expect(reply["id"] as? String == "deep")
                #expect((reply["error"] as? [String: Any])?["code"] as? String == "INVALID_REQUEST")
            }
            // The same through the client: a NaN-free but too-deep argument.
            let viaClient = try await harness.call(
                "bridge.test.echo(JSON.parse('['.repeat(300) + ']'.repeat(300)))"
            )
            #expect(viaClient["code"] as? String == "INVALID_REQUEST")
        }

        @Test func aMessageOverTheLengthLimitIsRejected() async throws {
            defer { harness.close() }
            try await connect()
            try await measured("20 MB string") {
                let result = try await harness.call("bridge.test.length('x'.repeat(20 * 1000 * 1000))")
                #expect(result["ok"] as? Bool == false)
                #expect(result["message"] as? String == "iOS WebKit reply handler rejected: Message too large")
            }
        }

        @Test func aLargeMessageUnderTheLimitIsHandled() async throws {
            defer { harness.close() }
            try await connect()
            try await measured("10 MB string") {
                let result = try await harness.call("bridge.test.length('é'.repeat(10 * 1000 * 1000))")
                #expect(result["value"] as? Int == 10_000_000)
            }
        }

        @Test func loneSurrogatesDoNotCrash() async throws {
            defer { harness.close() }
            try await connect()
            // Escaped by JSON.stringify in the client.
            let escaped = try await harness.call("bridge.test.echo('a\\uD800b')")
            #expect(escaped["value"] as? String == "a\u{FFFD}b")
            // Raw lone surrogates in the message text itself.
            let raw = try await harness.postRaw(
                #"'{"type":"request","operation":"invoke","id":"s1","payload":{"path":"test:echo","args":["x\uDC00y"]}}'"#
            )
            #expect(raw["settled"] as? String == "resolved")
            let reply = try #require((raw["reply"] as? String).flatMap(JSONText.object))
            #expect(reply["status"] as? String == "success")
        }

        @Test func theLastDuplicateKeyWins() async throws {
            defer { harness.close() }
            try await connect()
            let raw = try await harness.postRaw(
                #"'{"type":"request","operation":"invoke","id":"k1","id":"k2","payload":{"path":"test:echo","args":["first"],"args":["last"]}}'"#
            )
            let reply = try #require((raw["reply"] as? String).flatMap(JSONText.object))
            #expect(reply["id"] as? String == "k2")
            #expect(reply["result"] as? String == "last")
        }

        @Test(arguments: [
            "''", "'   '", "'not json'", "'[1,2]'", #"'{\"type\":\"reply\",\"id\":\"r\"}'"#,
            #"'{\"type\":\"request\",\"operation\":\"invoke\",\"payload\":{}}'"#,
            #"'{\"type\":\"request\",\"operation\":\"teleport\",\"id\":\"t\",\"payload\":{}}'"#,
            #"'{\"type\":\"request\",\"operation\":\"invoke\",\"id\":\"m\",\"payload\":{\"path\":\"test:echo\",\"args\":[tru]}}'"#,
        ])
        func unanswerableInputIsRejectedRightAway(body: String) async throws {
            defer { harness.close() }
            try await connect()
            let result = try await harness.postRaw(body)
            #expect(result["settled"] as? String == "rejected")
            #expect(result["message"] as? String == "Invalid bridge request")
            #expect(harness.endpoint?.pendingCount == 0)
        }

        @Test func tenThousandConcurrentCallsAllSettle() async throws {
            defer { harness.close() }
            try await connect()
            let endpoint = try #require(harness.endpoint)
            let summary = try await harness.evaluateJSON(
                """
                const calls = [];
                for (let i = 0; i < 10000; i++) calls.push(bridge.test.echo('c' + i).then(
                  (v) => (v === 'c' + i ? 'ok' : 'wrong'),
                  (e) => (e.message.endsWith('Too many pending bridge requests') ? 'evicted' : 'error: ' + e.message)));
                const results = await Promise.all(calls);
                const counts = {};
                for (const r of results) counts[r] = (counts[r] || 0) + 1;
                return JSON.stringify(counts);
                """
            )
            let ok = summary["ok"] as? Int ?? 0
            let evicted = summary["evicted"] as? Int ?? 0
            #expect(ok + evicted == 10_000, "unexpected outcomes: \(summary)")
            #expect(ok > 0)
            try await harness.waitUntil("drained") { endpoint.pendingCount == 0 }
            #expect(endpoint.statistics.swallowed == 0)
        }
    }
}
