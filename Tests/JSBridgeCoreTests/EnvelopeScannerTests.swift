import Testing

@testable import JSBridgeCore

/// The Kotlin host's envelope scanner cases, ported.
@Suite struct EnvelopeScannerTests {
    @Test func readsTypeIdAndOperationOfANormalRequest() throws {
        let envelope = try #require(
            EnvelopeScanner.scan(
                """
                 {"type":"request","operation":"invoke","id":"550e8400-e29b","protocolVersion":1,
                   "payload":{"path":"a:b","args":[1,"x",{"id":"nested"},[null,true]]}}
                """
            )
        )
        #expect(envelope == .init(type: "request", id: "550e8400-e29b", operation: "invoke"))
    }

    @Test func missingIdReadsAsNil() throws {
        let envelope = try #require(
            EnvelopeScanner.scan(#"{"type":"request","operation":"init","payload":{"id":"inner"}}"#))
        #expect(envelope.id == nil)
        #expect(envelope.operation == "init")
        #expect(try #require(EnvelopeScanner.scan("{}")).id == nil)
    }

    @Test(arguments: ["42", "null", "true", #"{"x":"y"}"#, #"["a"]"#])
    func nonStringIdReadsAsNil(value: String) throws {
        #expect(try #require(EnvelopeScanner.scan(#"{"type":"request","id":"# + value + "}")).id == nil)
    }

    @Test func escapesAndDuplicateKeysFollowTheCodec() throws {
        #expect(EnvelopeScanner.scan(#"{"id":"a\"b\\c\/\u00e9\n"}"#)?.id == "a\"b\\c/é\n")
        #expect(EnvelopeScanner.scan(#"{"\u0069d":"id"}"#)?.id == "id")
        #expect(EnvelopeScanner.scan(#"{"id":"first","id":"second"}"#)?.id == "second")
        #expect(try #require(EnvelopeScanner.scan(#"{"id":"first","id":7}"#)).id == nil)
        #expect(EnvelopeScanner.scan(#"{"a":"}]{[\"","id":"x"}"#)?.id == "x")
        #expect(EnvelopeScanner.scan(#"{"id":"\ud83d\ude00é"}"#)?.id == "😀é")
    }

    @Test func deeplyNestedPayloadIsSkippedWithoutRecursion() throws {
        let n = 100_000
        // The input from the Kotlin crash report.
        let crash = #"{"a":"#.repeated(n) + "1" + "}".repeated(n)
        let crashEnvelope = try #require(onSmallStack(bytes: 128 * 1024) { EnvelopeScanner.scan(crash) } ?? nil)
        #expect(crashEnvelope.id == nil)

        let deep =
            #"{"type":"request","payload":"# + #"[{"a":"#.repeated(n) + "1" + "}]".repeated(n) + #","id":"after"}"#
        let id = onSmallStack(bytes: 128 * 1024) { EnvelopeScanner.scan(deep)?.id }
        #expect(id == "after")
    }

    @Test(arguments: [
        "", "   ", "not json", "[]", "\"id\"", "42", "null",
        "{", "{\"id\"", "{\"id\":", "{\"id\":\"x\"", "{\"id\":\"x\",}", "{\"id\" \"x\"}", "{id:\"x\"}",
        "{\"id\":\"x\"} trailing", "{\"a\":[}", "{\"a\":{]}", "{\"a\":" + "[".repeated(1000) + "}",
        "{\"id\":\"\\u12\"}", "{\"id\":\"\\q\"}", "{\"id\":\"unterminated}",
    ])
    func malformedInputReturnsNil(input: String) {
        #expect(EnvelopeScanner.scan(input) == nil)
    }

    @Test func depthCountsContainersOutsideStrings() {
        #expect(!EnvelopeScanner.exceedsNestingDepth("[".repeated(256) + "]".repeated(256), maxDepth: 256))
        #expect(EnvelopeScanner.exceedsNestingDepth("[".repeated(257) + "]".repeated(257), maxDepth: 256))
        #expect(EnvelopeScanner.exceedsNestingDepth("{\"a\":".repeated(257) + "1" + "}".repeated(257), maxDepth: 256))
        #expect(!EnvelopeScanner.exceedsNestingDepth("[\"" + "[{".repeated(1000) + "\"]", maxDepth: 256))
        #expect(!EnvelopeScanner.exceedsNestingDepth("[\"\\\"" + "[".repeated(1000) + "\"]", maxDepth: 256))
        // Closers without openers never go below zero; sibling containers do not add up.
        #expect(!EnvelopeScanner.exceedsNestingDepth("]]]]" + "[]".repeated(1000), maxDepth: 2))
        // An unterminated string ends the scan; the parser rejects the text anyway.
        #expect(!EnvelopeScanner.exceedsNestingDepth("[\"" + "[".repeated(1000), maxDepth: 256))
    }
}

/// The Kotlin host's deep-nesting cases, ported: requests nested 100 000 levels deep must be classified, not
/// crash, on a small (256 KB) stack.
@Suite struct NestingDepthTests {
    let n = 100_000

    func invoke(_ id: String, args: String) -> String {
        #"{"type":"request","id":""# + id + #"","operation":"invoke","payload":{"path":"storage:getValue","args":["#
            + args + "]}}"
    }

    func classify(_ raw: String) -> DecodeResult? {
        onSmallStack { BridgeCodec.default.decodeRequest(raw) }
    }

    @Test func deeplyNestedArraysInArgsGetInvalidRequest() throws {
        let result = classify(invoke("deep-1", args: "[".repeated(n) + "]".repeated(n)))
        guard case .invalid(let id, let operation, let message)? = result else {
            Issue.record("expected invalid, got \(String(describing: result))")
            return
        }
        #expect(id == "deep-1")
        #expect(operation == .invoke)
        #expect(message == "Invalid 'invoke' request: nesting depth exceeds the limit of 256")
    }

    @Test func deeplyNestedSetValueAndPayloadGetInvalidRequest() {
        let set =
            #"{"type":"request","id":"s","operation":"set","payload":{"path":"storage:theme","value":"#
            + "[".repeated(n) + "]".repeated(n) + "}}"
        guard case .invalid(let id, .set, _)? = classify(set) else {
            Issue.record("deep set value was not answered")
            return
        }
        #expect(id == "s")
        let payload =
            #"{"type":"request","id":"p","operation":"invoke","payload":"# + "[".repeated(n) + "]".repeated(n)
            + "}"
        guard case .invalid("p", .invoke, _)? = classify(payload) else {
            Issue.record("deep payload was not answered")
            return
        }
    }

    @Test func deeplyNestedNonRequestIsIgnored() {
        let deepArray = "[".repeated(n) + "]".repeated(n)
        #expect(classify(#"{"a":"#.repeated(n) + "1" + "}".repeated(n)) == .ignored)
        #expect(classify(deepArray) == .ignored)
        #expect(classify(#"{"id":"x","a":"# + deepArray + "}") == .ignored)
        #expect(classify(#"{"type":"request","id":"x","operation":"then","a":"# + deepArray + "}") == .ignored)
        #expect(classify(#"{"type":"request","id":"","operation":"invoke","a":"# + deepArray + "}") == .ignored)
        #expect(classify(#"{"type":"reply","id":"x","operation":"invoke","a":"# + deepArray + "}") == .ignored)
        // Deep, and the envelope itself is malformed (trailing garbage).
        #expect(classify(invoke("x", args: deepArray) + "x") == .ignored)
    }

    @Test func nestingUpToTheLimitIsStillDecoded() throws {
        // Envelope (1) + payload (2) + args (3): an argument may nest 253 more levels.
        let atLimit = invoke("ok", args: "[".repeated(253) + "]".repeated(253))
        guard case .valid(.invoke("ok", "storage:getValue", let args, nil))? = classify(atLimit) else {
            Issue.record("request at the nesting limit was not decoded")
            return
        }
        #expect(args.count == 1)
        let overLimit = invoke("over", args: "[".repeated(254) + "]".repeated(254))
        guard case .invalid("over", .invoke, _)? = classify(overLimit) else {
            Issue.record("request over the nesting limit was not rejected")
            return
        }

        // At the limit, decoding the arguments and encoding a reply must fit a small stack too.
        let reply = onSmallStack { () -> String? in
            guard case .valid(.invoke(let id, _, let args, _)) = BridgeCodec.default.decodeRequest(atLimit) else {
                return nil
            }
            let value = try? BridgeCodec.default.arguments(args).decode(JSONValue.self, at: 0, name: "value")
            let outcome = BridgeReply.Outcome.success(value ?? .null)
            return try? BridgeCodec.default.encodeReply(BridgeReply(operation: .invoke, id: id, outcome: outcome))
        }
        let text = try #require(reply ?? nil)
        #expect(text.contains(#""id":"ok""#))
        #expect(text.contains("[".repeated(253) + "]".repeated(253)))
    }

    @Test func bracketsInsideStringsDoNotCountTowardDepth() {
        let result = classify(invoke("str", args: "\"" + "[{".repeated(n) + "\\\"" + "\""))
        guard case .valid(.invoke("str", _, let args, _))? = result else {
            Issue.record("expected valid, got \(String(describing: result))")
            return
        }
        #expect(args == [.string("[{".repeated(n) + "\"")])
    }
}
