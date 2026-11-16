import Foundation
import JSBridge
import Testing
import WebKit

@testable import JSBridgeWebKit

/// Subframes: requests are checked per frame, and events reach a connected frame by its frame id, guarded by the
/// origin it had when it connected.
extension WebViewSuites {
    @MainActor @Suite struct Frames {
        /// The messages the iframe posted to the main page.
        static func frameMessages(_ harness: WebHarness) async throws -> [[String: Any]] {
            let text = try await harness.evaluate("return JSON.stringify(window.__frameMessages)")
            return (text.flatMap(JSONText.array) as? [[String: Any]]) ?? []
        }

        static func waitForFrameMessage(
            _ harness: WebHarness,
            where predicate: @escaping ([String: Any]) -> Bool
        ) async throws -> [String: Any] {
            var found: [String: Any]?
            try await harness.waitUntil("frame message") {
                found = (try? await frameMessages(harness))?.first(where: predicate)
                return found != nil
            }
            return found ?? [:]
        }

        static func isBuilt(_ message: [String: Any]) -> Bool { message["kind"] as? String == "built" }

        @Test func anAllowedSubframeConnectsAndReceivesEvents() async throws {
            let harness = try WebHarness()
            defer { harness.close() }
            harness.serve(TestPages.framePage(src: "app://local/frame.html"))
            harness.serve(TestPages.framedClientPage, path: "frame.html")
            try await harness.load("app://local/index.html")

            let built = try await Self.waitForFrameMessage(harness, where: Self.isBuilt)
            #expect(built["ok"] as? Bool == true)
            #expect(built["echo"] as? String == "from frame")
            #expect(harness.endpoint?.targetCount == 1)

            try harness.transport?.sendEvent("ping", payload: "to the frame")
            let event = try await Self.waitForFrameMessage(harness) { $0["kind"] as? String == "event" }
            #expect(event["payload"] as? String == "to the frame")
        }

        @Test func aSubframeThatConnectsAgainIsOneTarget() async throws {
            let harness = try WebHarness()
            defer { harness.close() }
            harness.serve(TestPages.framePage(src: "app://local/frame.html"))
            harness.serve(TestPages.framedClientPage, path: "frame.html")
            try await harness.load("app://local/index.html")
            _ = try await Self.waitForFrameMessage(harness, where: Self.isBuilt)

            // The frame loads its page again: a new document, the same frame.
            try await harness.evaluate(
                "document.querySelector('iframe').contentWindow.postMessage({ go: 'app://local/frame.html' }, '*')"
            )
            try await harness.waitUntil("second connection") {
                ((try? await Self.frameMessages(harness)) ?? []).filter(Self.isBuilt).count == 2
            }
            // WebKit offers no frame identity to compare, so the frame is recorded twice until the first delivery
            // finds the duplicate.
            #expect(harness.endpoint?.targetCount == 2)

            try harness.transport?.sendEvent("ping", payload: "once")
            _ = try await Self.waitForFrameMessage(harness) { $0["kind"] as? String == "event" }
            try await Task.sleep(for: .milliseconds(300))
            let events = try await Self.frameMessages(harness).filter { $0["kind"] as? String == "event" }
            #expect(events.count == 1)
            #expect(harness.endpoint?.targetCount == 1)
        }

        @Test func subframesAreRejectedWhenNotAllowed() async throws {
            let harness = try WebHarness(allowsSubframes: false)
            defer { harness.close() }
            harness.serve(TestPages.framePage(src: "app://local/frame.html"))
            harness.serve(TestPages.framedClientPage, path: "frame.html")
            try await harness.load("app://local/index.html")

            let built = try await Self.waitForFrameMessage(harness, where: Self.isBuilt)
            #expect(built["ok"] as? Bool == false)
            let error = try #require(built["error"] as? String)
            #expect(error.hasPrefix("iOS WebKit reply handler rejected:"))
            #expect(error.contains("Origin not allowed"))
            // The main frame itself still may use the bridge.
            #expect(try await harness.buildBridge() == "1")
        }

        @Test func aSubframeFromADisallowedOriginIsRejected() async throws {
            let harness = try WebHarness()
            defer { harness.close() }
            harness.serve(TestPages.framePage(src: "app://evil/frame.html"))
            harness.serve(TestPages.framedClientPage, host: "evil", path: "frame.html")
            try await harness.load("app://local/index.html")

            let built = try await Self.waitForFrameMessage(harness, where: Self.isBuilt)
            #expect(built["ok"] as? Bool == false)
            let error = try #require(built["error"] as? String)
            #expect(error.hasPrefix("iOS WebKit reply handler rejected:"))
            #expect(harness.inbound.count == 0)
        }

        @Test func aSubframeThatNavigatedToADisallowedOriginReceivesNoEvents() async throws {
            let harness = try WebHarness()
            defer { harness.close() }
            harness.serve(TestPages.framePage(src: "app://local/frame.html"))
            harness.serve(TestPages.framedClientPage, path: "frame.html")
            harness.serve(TestPages.eavesdropperPage(), host: "evil", path: "frame.html")
            try await harness.load("app://local/index.html")
            _ = try await Self.waitForFrameMessage(harness, where: Self.isBuilt)
            #expect(harness.endpoint?.targetCount == 1)

            try await harness.evaluate(
                "document.querySelector('iframe').contentWindow.postMessage({ go: 'app://evil/frame.html' }, '*')"
            )
            try await harness.waitUntil("frame navigated") {
                (try? await harness.evaluate("return String(window.__frameLoads)")) == "2"
            }
            try harness.transport?.sendEvent("ping", payload: "secret")
            try await Task.sleep(for: .milliseconds(500))
            try await harness.evaluate("document.querySelector('iframe').contentWindow.postMessage('stolen?', '*')")
            let answer = try await Self.waitForFrameMessage(harness) { $0["stolen"] != nil }
            #expect(answer["stolen"] as? Int == 0)
        }

        @Test func aRemovedSubframeIsDroppedFromTheTargets() async throws {
            let harness = try WebHarness()
            defer { harness.close() }
            harness.serve(TestPages.framePage(src: "app://local/frame.html"))
            harness.serve(TestPages.framedClientPage, path: "frame.html")
            try await harness.load("app://local/index.html")
            _ = try await Self.waitForFrameMessage(harness, where: Self.isBuilt)
            #expect(try await harness.buildBridge() == "1")
            #expect(harness.endpoint?.targetCount == 2)

            try await harness.evaluate("document.querySelector('iframe').remove()")
            try harness.transport?.sendEvent("ping")
            try await harness.waitUntil("removed frame dropped") { harness.endpoint?.targetCount == 1 }
        }
    }
}
