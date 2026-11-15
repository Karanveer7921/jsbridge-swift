import Testing

@testable import JSBridgeCore

/// Request classification edge cases, checked against the Kotlin host.
@Suite struct RequestDecodingTests {
    func classify(_ raw: String) -> DecodeResult {
        BridgeCodec.default.decodeRequest(raw)
    }

    @Test(arguments: [
        "", "   ", "\n\t", "not json", "[]", "42", "\"request\"", "null",
        #"{"type":"reply","id":"x"}"#,
        #"{"type":"request","operation":"frob","id":"r30","payload":{}}"#,
        #"{"type":"request","operation":"GET","id":"r","payload":{"path":"a"}}"#,
        #"{"type":"request","operation":"invoke","payload":{"path":"platform","args":[]}}"#,
        #"{"type":"request","operation":"get","id":"","payload":{"path":"a"}}"#,
        #"{"type":"request","operation":"get","id":5,"payload":{"path":"a"}}"#,
        #"{"type":5,"operation":"get","id":"r","payload":{"path":"a"}}"#,
        #"{"operation":"get","id":"r","payload":{"path":"a"}}"#,
        #"{"type":"request","id":"r","payload":{"path":"a"}}"#,
        #"{"type":"request","operation":"get","id":"r","payload":{"path":"a"}} x"#,
        #"{"type":"request","operation":"get","id":"r","payload":{"path":"a"},}"#,
        #"{type:"request","operation":"get","id":"r","payload":{"path":"a"}}"#,
        #"[{"type":"request","operation":"get","id":"r","payload":{"path":"a"}}]"#,
    ])
    func unanswerableInputIsIgnored(raw: String) {
        #expect(classify(raw) == .ignored)
    }

    @Test(arguments: [
        (#"{"type":"request","operation":"invoke","id":"r28","payload":{"args":[]}}"#, BridgeOperation.invoke),
        (#"{"type":"request","operation":"invoke","id":"r29","payload":"oops"}"#, .invoke),
        (#"{"type":"request","operation":"invoke","id":"b1","payload":{"path":"echo","args":null}}"#, .invoke),
        (#"{"type":"request","operation":"invoke","id":"b2","payload":{"path":"echo","args":"x"}}"#, .invoke),
        (#"{"type":"request","operation":"invoke","id":"b3","payload":{"path":null,"args":[]}}"#, .invoke),
        (#"{"type":"request","operation":"invoke","id":"b4","payload":{"path":[],"args":[]}}"#, .invoke),
        (#"{"type":"request","operation":"invoke","id":"b5","payload":{"path":{},"args":[]}}"#, .invoke),
        (#"{"type":"request","operation":"invoke","id":"b6","payload":{"path":"e","sessionId":[]}}"#, .invoke),
        (#"{"type":"request","operation":"get","id":"b8","payload":{}}"#, .get),
        (#"{"type":"request","operation":"get","id":"b9","payload":[]}"#, .get),
        (#"{"type":"request","operation":"set","id":"s1","payload":{"value":1}}"#, .set),
        (#"{"type":"request","operation":"set","id":"s2"}"#, .set),
        (#"{"type":"request","operation":"init","id":"a2","protocolVersion":1.0,"payload":{}}"#, .`init`),
        (#"{"type":"request","operation":"init","id":"a3","protocolVersion":null,"payload":{}}"#, .`init`),
        (#"{"type":"request","operation":"init","id":"a4","protocolVersion":true,"payload":{}}"#, .`init`),
        (#"{"type":"request","operation":"init","id":"a5","protocolVersion":"x","payload":{}}"#, .`init`),
        (#"{"type":"request","operation":"init","id":"a6","protocolVersion":3000000000,"payload":{}}"#, .`init`),
        (#"{"type":"request","operation":"init","id":"a7","payload":{"bridgeName":null}}"#, .`init`),
        (#"{"type":"request","operation":"init","id":"a8","payload":{"clientVersion":[1]}}"#, .`init`),
        (#"{"type":"request","operation":"init","id":"a10","payload":{"sessionId":{}}}"#, .`init`),
        (#"{"type":"request","operation":"init","id":"a11","payload":null}"#, .`init`),
        (#"{"type":"request","operation":"init","id":"a12","protocolVersion":1}"#, .`init`),
        // Numbers and booleans in string fields: the Kotlin host converts them, this host answers INVALID_REQUEST.
        (#"{"type":"request","operation":"invoke","id":"d1","payload":{"path":5,"args":[]}}"#, .invoke),
        (#"{"type":"request","operation":"get","id":"d2","payload":{"path":true}}"#, .get),
        (#"{"type":"request","operation":"init","id":"d3","payload":{"sessionId":5}}"#, .`init`),
    ])
    func malformedPayloadIsAnsweredWithInvalidRequest(raw: String, operation: BridgeOperation) throws {
        guard case .invalid(let id, let decodedOperation, let message) = classify(raw) else {
            Issue.record("expected an INVALID_REQUEST classification for \(raw)")
            return
        }
        #expect(raw.contains(#""id":""# + id + #"""#))
        #expect(decodedOperation == operation)
        #expect(message.hasPrefix("Invalid '\(operation.rawValue)' request: "))
    }

    @Test func validRequestsAreDecoded() throws {
        let initRequest =
            #"{"type":"request","operation":"init","id":"i1","protocolVersion":1,"#
            + #""payload":{"bridgeName":"NativeBridge","clientVersion":"0.1.1","sessionId":"s1"}}"#
        #expect(
            classify(initRequest)
                == .valid(.`init`(id: "i1", sessionId: "s1", bridgeName: "NativeBridge", clientVersion: "0.1.1")))
        #expect(
            classify(#"{"type":"request","operation":"init","id":"i2","payload":{}}"#)
                == .valid(.`init`(id: "i2", sessionId: nil, bridgeName: "", clientVersion: ""))
        )
        #expect(
            classify(
                #"{"type":"request","operation":"init","id":"i3","protocolVersion":"1","payload":{"sessionId":null}}"#)
                == .valid(.`init`(id: "i3", sessionId: nil, bridgeName: "", clientVersion: ""))
        )
        #expect(
            classify(#"{"type":"request","operation":"init","id":"i4","protocolVersion":2,"payload":{"sessionId":""}}"#)
                == .valid(.`init`(id: "i4", sessionId: "", bridgeName: "", clientVersion: ""))
        )
        #expect(
            classify(
                #"{"type":"request","operation":"invoke","id":"r1","payload":{"path":"user:greet","args":["Ann",null]}}"#
            )
                == .valid(.invoke(id: "r1", path: "user:greet", args: ["Ann", nil], sessionId: nil))
        )
        #expect(
            classify(#"{"type":"request","operation":"invoke","id":"r2","payload":{"path":"p","sessionId":"s"}}"#)
                == .valid(.invoke(id: "r2", path: "p", args: [], sessionId: "s"))
        )
        #expect(
            classify(#"{"type":"request","operation":"get","id":"r5","payload":{"path":"a:b","sessionId":null}}"#)
                == .valid(.get(id: "r5", path: "a:b", sessionId: nil))
        )
        #expect(
            classify(#"{"type":"request","operation":"set","id":"r6","payload":{"path":"t:tags"}}"#)
                == .valid(.set(id: "r6", path: "t:tags", value: nil, sessionId: nil))
        )
        #expect(
            classify(#"{"type":"request","operation":"set","id":"r7","payload":{"path":"t:tags","value":null}}"#)
                == .valid(.set(id: "r7", path: "t:tags", value: .null, sessionId: nil))
        )
    }

    @Test func envelopeQuirksMatchKotlin() {
        // Leading and trailing whitespace, unknown keys, and the last duplicate key winning.
        let raw =
            "  " + #"{"type":"request","operation":"get","id":"a","payload":{"path":"p","x":1},"id":"b","z":[]}"# + "\n"
        #expect(classify(raw) == .valid(.get(id: "b", path: "p", sessionId: nil)))
    }

    @Test func invalidRepliesEchoIdAndOperation() throws {
        let reply = BridgeReply.invalidRequest(id: "r28", operation: .invoke, message: "Invalid 'invoke' request: x")
        let text = try BridgeCodec.default.encodeReply(reply)
        let expected =
            #"{"type":"reply","operation":"invoke","id":"r28","status":"error","#
            + #""error":{"code":"INVALID_REQUEST","message":"Invalid 'invoke' request: x"}}"#
        #expect(text == expected)
    }
}

@Suite struct MessageEncodingTests {
    let codec = BridgeCodec.default

    @Test func successWritesResultEvenWhenNull() throws {
        let reply = BridgeReply(operation: .invoke, id: "r3", outcome: .success(.null))
        #expect(
            try codec.encodeReply(reply)
                == #"{"type":"reply","operation":"invoke","id":"r3","status":"success","result":null}"#)
    }

    @Test func ackWritesNoResult() throws {
        let reply = BridgeReply(operation: .set, id: "r2", outcome: .ack)
        #expect(try codec.encodeReply(reply) == #"{"type":"reply","operation":"set","id":"r2","status":"ack"}"#)
    }

    @Test func errorDetailsAreOptional() throws {
        let payload = BridgeErrorPayload(code: "PAYMENT_DECLINED", message: "no", details: ["retry": false])
        let reply = BridgeReply(operation: .invoke, id: "e", outcome: .error(payload))
        let expected =
            #"{"type":"reply","operation":"invoke","id":"e","status":"error","#
            + #""error":{"code":"PAYMENT_DECLINED","message":"no","details":{"retry":false}}}"#
        #expect(try codec.encodeReply(reply) == expected)
    }

    @Test func nonFiniteResultsCannotBeWritten() {
        let reply = BridgeReply(operation: .invoke, id: "r20", outcome: .success(.double(.nan)))
        #expect(bridgeError { try codec.encodeReply(reply) }?.code == BridgeErrorCode.serializationError)
    }

    @Test func eventsAlwaysCarryAPayload() throws {
        #expect(try codec.encodeEvent(BridgeEvent(name: "ping")) == #"{"type":"event","name":"ping","payload":null}"#)
        let event = BridgeEvent(name: "networkChanged", payload: ["online": true, "type": "wifi"])
        let expected = #"{"type":"event","name":"networkChanged","payload":{"online":true,"type":"wifi"}}"#
        #expect(try codec.encodeEvent(event) == expected)
    }

    @Test func initResultHasTheMetadataShape() throws {
        let capabilities = [
            BridgeCapability(path: "platform", kind: .function),
            BridgeCapability(path: "typed:tags", kind: .property, readable: true, writable: true),
        ]
        let text = try initResult(sessionId: nil, capabilities: capabilities).serialized()
        let expected =
            #"{"protocolVersion":1,"bridgeVersion":"\#(BridgeConstants.libraryVersion)","sessionId":"sess-default","#
            + #""capabilities":[{"path":"platform","kind":"function","readable":true,"writable":false},"#
            + #"{"path":"typed:tags","kind":"property","readable":true,"writable":true}]}"#
        #expect(text == expected)
    }
}
