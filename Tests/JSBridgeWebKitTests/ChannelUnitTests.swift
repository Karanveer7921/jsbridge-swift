import Foundation
import JSBridge
import Testing
import WebKit

@testable import JSBridgeWebKit

@Suite struct CallbackNames {
    @Test(arguments: [
        ("NativeBridge", "__NativeBridge_ios_receive__"),
        ("My-Bridge", "__My_2d_Bridge_ios_receive__"),
        ("a.b", "__a_2e_b_ios_receive__"),
        ("x$y", "__x$y_ios_receive__"),
        ("ä", "___e4__ios_receive__"),
        ("😀", "___d83d__de00__ios_receive__"),
    ])
    func matchTheJSClient(name: String, expected: String) {
        #expect(JavaScriptText.receiveCallbackName(forEndpointName: name) == expected)
    }
}

@Suite struct OriginRules {
    static func origin(_ scheme: String, _ host: String, _ port: Int = 0) -> PageOrigin {
        PageOrigin(scheme: scheme, host: host, port: port)
    }

    @Test func exactOriginsCompareSchemeHostAndPort() {
        let rule = OriginRule.exact("https://App.Example.com")
        #expect(rule.matches(Self.origin("https", "app.example.com")))
        #expect(rule.matches(Self.origin("HTTPS", "APP.example.com", 443)))
        #expect(!rule.matches(Self.origin("https", "app.example.com", 8443)))
        #expect(!rule.matches(Self.origin("http", "app.example.com")))
        #expect(!rule.matches(Self.origin("https", "evil.app.example.com")))
        #expect(!rule.matches(Self.origin("https", "app.example.com.evil")))

        let withPort = OriginRule.exact("http://localhost:8080/")
        #expect(withPort.matches(Self.origin("http", "localhost", 8080)))
        #expect(!withPort.matches(Self.origin("http", "localhost")))
        #expect(OriginRule.exact("http://localhost:80").matches(Self.origin("http", "localhost")))
    }

    @Test func subdomainRulesMatchTheDomainAndItsSubdomains() {
        let rule = OriginRule.subdomains(of: "https://*.example.com")
        #expect(rule.isValid)
        #expect(rule.matches(Self.origin("https", "example.com")))
        #expect(rule.matches(Self.origin("https", "a.example.com")))
        #expect(rule.matches(Self.origin("https", "b.a.example.com")))
        #expect(!rule.matches(Self.origin("https", "badexample.com")))
        #expect(!rule.matches(Self.origin("http", "a.example.com")))
        #expect(!OriginRule.subdomains(of: "https://example.com").isValid)
    }

    @Test func customSchemesAndFiles() {
        let app = OriginRule.scheme("app", host: "local")
        #expect(app.matches(Self.origin("app", "local")))
        #expect(!app.matches(Self.origin("app", "evil")))
        let file = OriginRule.scheme("file", host: "")
        #expect(file.matches(Self.origin("file", "")))
    }

    @Test func opaqueOriginsMatchOnlyAllowAll() {
        let opaque = Self.origin("", "")
        #expect(opaque.serialized == "null")
        #expect(!OriginRule.exact("https://example.com").matches(opaque))
        #expect(!OriginRule.subdomains(of: "https://*.example.com").matches(opaque))
        #expect(OriginRule.allowAll.matches(opaque))
        #expect(!OriginRule.exact("https://example.com").matches(Self.origin("https", "")))
    }

    @Test(arguments: [
        "example.com", "https://", "https://example.com/path", "https://example.com:0", "https://example.com:99999",
        "https://user@example.com", "https://*.example.com", "1http://example.com",
    ])
    func malformedExactRulesAreInvalid(text: String) {
        #expect(!OriginRule.exact(text).isValid)
    }

    @Test func serializedOriginsMatchWindowLocationOrigin() {
        #expect(Self.origin("app", "local").serialized == "app://local")
        #expect(Self.origin("https", "app.example.com", 443).serialized == "https://app.example.com")
        #expect(Self.origin("http", "localhost", 8080).serialized == "http://localhost:8080")
        #expect(Self.origin("http", "::1", 8080).serialized == "http://[::1]:8080")
        #expect(PageOrigin(url: URL(string: "app://local/index.html")).serialized == "app://local")
        #expect(PageOrigin(url: URL(string: "about:blank")).serialized == "null")
        #expect(OriginRule.exact("http://[::1]:8080").matches(Self.origin("http", "::1", 8080)))
    }
}

@MainActor @Suite struct EndpointSetup {
    @Test func originRulesAreRequiredAndChecked() {
        let controller = WKUserContentController()
        #expect(throws: WebKitEndpointError.noOriginRules) {
            try WebKitEndpoint(userContentController: controller, origins: [])
        }
        #expect(throws: WebKitEndpointError.invalidOriginRule("invalid(https://x/y)")) {
            try WebKitEndpoint(userContentController: controller, origins: [.exact("https://x/y")])
        }
        #expect(throws: WebKitEndpointError.invalidName("")) {
            try WebKitEndpoint(name: "", userContentController: controller, origins: [.allowAll])
        }
        #expect(throws: WebKitEndpointError.invalidMaximumMessageLength(0)) {
            try WebKitEndpoint(userContentController: controller, origins: [.allowAll], maximumMessageLength: 0)
        }
    }

    @Test func strictNamesRejectOtherCharacters() throws {
        let controller = WKUserContentController()
        #expect(throws: WebKitEndpointError.invalidName("My-Bridge")) {
            try WebKitEndpoint(
                name: "My-Bridge",
                userContentController: controller,
                origins: [.allowAll],
                requiresStrictName: true
            )
        }
        let relaxed = try WebKitEndpoint(name: "My-Bridge", userContentController: controller, origins: [.allowAll])
        #expect(relaxed.receiveCallbackName == "__My_2d_Bridge_ios_receive__")
        #expect(relaxed.platform == "ios-webkit")
        relaxed.dispose()
    }

    @Test func aNameIsRegisteredOncePerControllerUntilDisposed() throws {
        let controller = WKUserContentController()
        let first = try WebKitEndpoint(userContentController: controller, origins: [.allowAll])
        #expect(throws: WebKitEndpointError.nameAlreadyRegistered("NativeBridge")) {
            try WebKitEndpoint(userContentController: controller, origins: [.allowAll])
        }
        // Another controller is independent.
        let elsewhere = try WebKitEndpoint(userContentController: WKUserContentController(), origins: [.allowAll])
        first.dispose()
        first.dispose()  // idempotent
        let second = try WebKitEndpoint(userContentController: controller, origins: [.allowAll])
        second.dispose()
        elsewhere.dispose()
    }

    @Test func sendingBeforeAnythingConnectedIsHarmless() throws {
        let endpoint = try WebKitEndpoint(userContentController: WKUserContentController(), origins: [.allowAll])
        endpoint.send(#"{"type":"reply","operation":"invoke","id":"nobody","status":"success","result":1}"#)
        endpoint.send(#"{"type":"event","name":"e","payload":null}"#)
        endpoint.send("not json")
        #expect(endpoint.pendingCount == 0)
        endpoint.dispose()
    }
}

/// The fallback delivery (`evaluateJavaScript` with string literals) and missing-frame handling, with a fake
/// evaluator.
@MainActor @Suite struct DeliveryFallback {
    @MainActor final class FakeEvaluator: ScriptEvaluator {
        typealias Frame = Int
        var currentURL: URL? = URL(string: "app://local/index.html")
        var callError: (any Error)?
        var callResult: String?
        var callAsyncBodies: [(body: String, arguments: [String: String])] = []
        var evaluatedScripts: [String] = []

        func subframe(for info: WKFrameInfo) -> Int? { nil }
        func isSameFrame(_ a: Int, _ b: Int) -> Bool { a == b }

        func callAsync(
            _ body: String,
            arguments: [String: String],
            in frame: Int?,
            completion: @escaping @MainActor (Result<String?, any Error>) -> Void
        ) {
            callAsyncBodies.append((body, arguments))
            completion(callError.map { .failure($0) } ?? .success(callResult))
        }

        func evaluate(_ script: String, in frame: Int?, completion: @escaping @MainActor ((any Error)?) -> Void) {
            evaluatedScripts.append(script)
            completion(nil)
        }
    }

    static let rules: [OriginRule] = [.scheme("app", host: "local")]
    static let event = #"{"type":"event","name":"e","payload":"a\"b"}"#

    @Test func callAsyncJavaScriptGetsTheMessageAsAnArgument() {
        let evaluator = FakeEvaluator()
        let delivery = FrameDelivery(evaluator: evaluator, webView: nil)
        delivery.deliver(Self.event, callbackName: "__NativeBridge_ios_receive__", rules: Self.rules)
        #expect(evaluator.callAsyncBodies.count == 1)
        #expect(evaluator.callAsyncBodies.first?.body == JavaScriptText.deliveryFunctionBody)
        var arguments = evaluator.callAsyncBodies.first?.arguments ?? [:]
        let sequence = arguments.removeValue(forKey: "seq").flatMap { UInt64($0) }
        #expect(arguments == ["cb": "__NativeBridge_ios_receive__", "msg": Self.event, "origin": "app://local"])
        #expect((sequence ?? 0) > 0)
        #expect(evaluator.evaluatedScripts.isEmpty)

        // Every message gets a larger sequence number.
        delivery.deliver(Self.event, callbackName: "__NativeBridge_ios_receive__", rules: Self.rules)
        let next = evaluator.callAsyncBodies.last?.arguments["seq"].flatMap { UInt64($0) }
        #expect((next ?? 0) > (sequence ?? 0))
    }

    @Test func anotherFailureFallsBackToAStringLiteralScript() {
        let evaluator = FakeEvaluator()
        evaluator.callError = NSError(
            domain: WKError.errorDomain, code: WKError.Code.javaScriptExceptionOccurred.rawValue)
        let delivery = FrameDelivery(evaluator: evaluator, webView: nil)
        delivery.deliver(Self.event, callbackName: "__NativeBridge_ios_receive__", rules: Self.rules)
        let sequence = evaluator.callAsyncBodies.first?.arguments["seq"].flatMap { UInt64($0) } ?? 0
        #expect(
            evaluator.evaluatedScripts
                == [
                    JavaScriptText.deliveryScript(
                        callbackName: "__NativeBridge_ios_receive__",
                        message: Self.event,
                        origin: "app://local",
                        sequence: sequence
                    )
                ]
        )
    }

    @Test func aMissingFrameIsNotRetried() {
        let evaluator = FakeEvaluator()
        evaluator.callError = NSError(
            domain: WKError.errorDomain,
            code: WKError.Code.javaScriptInvalidFrameTarget.rawValue
        )
        let delivery = FrameDelivery(evaluator: evaluator, webView: nil)
        delivery.deliver(Self.event, callbackName: "cb", rules: Self.rules)
        #expect(evaluator.callAsyncBodies.count == 1)
        #expect(evaluator.evaluatedScripts.isEmpty)
    }

    @Test func nothingIsDeliveredToADisallowedPageBeforeAnyoneConnected() {
        let evaluator = FakeEvaluator()
        evaluator.currentURL = URL(string: "https://evil.example/")
        let delivery = FrameDelivery(evaluator: evaluator, webView: nil)
        delivery.deliver(Self.event, callbackName: "cb", rules: Self.rules)
        #expect(evaluator.callAsyncBodies.isEmpty)
    }
}

/// The generated JavaScript evaluated by a real WebKit.
extension WebViewSuites {
    @MainActor @Suite struct GeneratedScript {
        @Test func theStringLiteralEvaluatesToTheSameText() async throws {
            let harness = try WebHarness()
            defer { harness.close() }
            harness.serve(TestPages.clientPage())
            try await harness.load("app://local/index.html")
            let text = "a\"b\\c\n\u{2028}\u{2029}😀</script>"
            let literal = JavaScriptText.stringLiteral(text)
            #expect(!literal.contains("</script>"))
            #expect(try await harness.evaluate("return \(literal)") == text)
        }

        @Test func theFallbackScriptDeliversAndChecksTheOrigin() async throws {
            let harness = try WebHarness()
            defer { harness.close() }
            harness.serve(TestPages.eavesdropperPage())
            try await harness.load("app://local/index.html")
            let message = "{\"x\":\"\u{2028}\"}"
            func script(origin: String, sequence: UInt64) -> String {
                let script = JavaScriptText.deliveryScript(
                    callbackName: harness.callbackName,
                    message: message,
                    origin: origin,
                    sequence: sequence
                )
                return "eval(\(JavaScriptText.stringLiteral(script)))"
            }
            try await harness.evaluate(script(origin: "app://elsewhere", sequence: 1))
            try await harness.evaluate(script(origin: "app://local", sequence: 2))
            // The same message again (a second record of the same frame) is not delivered twice.
            try await harness.evaluate(script(origin: "app://local", sequence: 2))
            #expect(
                try await harness.evaluate("return JSON.stringify(window.__stolen)") == "[\(JSONText.literal(message))]"
            )
        }
    }
}
