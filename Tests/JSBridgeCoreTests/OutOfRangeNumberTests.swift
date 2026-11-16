import JSBridgeSampleBridges
import Testing

@testable import JSBridgeCore

/// A number literal beyond the `Double` range (`1e400`) is an invalid value, not a JSON syntax error: the request
/// stays answerable and decoding the value that holds it fails with `INVALID_REQUEST`, as on the Kotlin host.
@Suite struct OutOfRangeNumberTests {
    let codec = BridgeCodec.default
    let infinityMessage = "Infinity cannot be sent over the bridge: NaN and Infinity are not valid JSON."

    func request(_ raw: String) throws -> BridgeRequest {
        guard case .valid(let request) = codec.decodeRequest(raw) else {
            Issue.record("expected a valid request: \(raw)")
            throw BridgeError.invalidArgument("not valid")
        }
        return request
    }

    @Test func inArgumentsTheArgumentIsRejected() throws {
        let raw = #"{"type":"request","operation":"invoke","id":"n5","payload":{"path":"echo","args":[1e400]}}"#
        guard case .invoke("n5", "echo", let args, _) = try request(raw) else {
            Issue.record("not an invoke request")
            return
        }
        let error = bridgeError { try codec.arguments(args).decode(String.self, at: 0, name: "message") }
        #expect(error?.code == BridgeErrorCode.invalidRequest)
        #expect(error?.message == "Invalid argument 'message' (#0): " + infinityMessage)
    }

    @Test func negativeOverflowIsRejectedToo() throws {
        let raw = #"{"type":"request","operation":"invoke","id":"n6","payload":{"path":"echo","args":[-1e400]}}"#
        guard case .invoke(_, _, let args, _) = try request(raw) else { return }
        let error = bridgeError { try codec.arguments(args).decode(Double.self, at: 0, name: "value") }
        #expect(error?.message == "Invalid argument 'value' (#0): -" + infinityMessage)
    }

    @Test func inASetValueThePropertyValueIsRejected() throws {
        let raw =
            #"{"type":"request","operation":"set","id":"s1","payload":{"path":"typed:limits","value":{"a":1e400}}}"#
        guard case .set("s1", "typed:limits", let value, _) = try request(raw) else {
            Issue.record("not a set request")
            return
        }
        let error = bridgeError { try codec.decodeProperty([String: Int32].self, value, name: "limits") }
        #expect(error?.code == BridgeErrorCode.invalidRequest)
        #expect(error?.message == "Invalid value for property 'limits': " + infinityMessage)
    }

    @Test func inADTOFieldTheArgumentIsRejected() throws {
        let raw =
            #"{"type":"request","operation":"invoke","id":"d1","#
            + #""payload":{"path":"objectBridge:setUser","args":[{"name":"n","age":1e400}]}}"#
        guard case .invoke(_, _, let args, _) = try request(raw) else { return }
        let error = bridgeError { try codec.arguments(args).decode(User.self, at: 0, name: "user") }
        #expect(error?.code == BridgeErrorCode.invalidRequest)
        #expect(error?.message == "Invalid argument 'user' (#0): " + infinityMessage)
        // Even in a member the DTO does not declare: the whole argument is checked, as on Kotlin.
        let unknownKey = codec.arguments([["name": "n", "age": 1, "extra": [.double(.infinity)]]])
        #expect(
            bridgeError { try unknownKey.decode(User.self, at: 0, name: "user") }?.code
                == BridgeErrorCode.invalidRequest)
    }

    @Test func inArbitraryJSONTheArgumentIsRejected() {
        let args = codec.arguments([["a": [1, .double(.infinity)]]])
        let error = bridgeError { try args.decode(JSONValue.self, at: 0, name: "value") }
        #expect(error?.code == BridgeErrorCode.invalidRequest)
    }

    @Test func anUnusedExtraArgumentDoesNotFail() throws {
        let raw = #"{"type":"request","operation":"invoke","id":"e1","payload":{"path":"echo","args":["x",1e400]}}"#
        guard case .invoke(_, _, let args, _) = try request(raw) else { return }
        #expect(try codec.arguments(args).decode(String.self, at: 0, name: "message") == "x")
    }

    @Test func inProtocolVersionTheInitRequestIsInvalid() {
        let raw = #"{"type":"request","operation":"init","id":"p1","protocolVersion":1e400,"payload":{}}"#
        guard case .invalid("p1", .`init`, let message) = codec.decodeRequest(raw) else {
            Issue.record("expected INVALID_REQUEST")
            return
        }
        #expect(message.hasPrefix("Invalid 'init' request: "))
    }

    @Test(arguments: [
        // The id is the out-of-range number, so it is not a string: nothing to correlate a reply with.
        #"{"type":"request","operation":"invoke","id":1e400,"payload":{"path":"echo","args":["x"]}}"#,
        #"{"type":"request","operation":1e400,"id":"x","payload":{"path":"echo","args":["x"]}}"#,
        // Still malformed JSON elsewhere.
        #"{"type":"request","operation":"invoke","id":"x","payload":{"path":"echo","args":[1e400,]}}"#,
    ])
    func withoutAReadableEnvelopeTheMessageIsIgnored(raw: String) {
        #expect(codec.decodeRequest(raw) == .ignored)
    }

    @Test func tinyLiteralsUnderflowToZeroAndAreAccepted() throws {
        let raw = #"{"type":"request","operation":"invoke","id":"z","payload":{"path":"echo","args":[1e-400]}}"#
        guard case .invoke(_, _, let args, _) = try request(raw) else { return }
        #expect(try codec.arguments(args).decode(String.self, at: 0, name: "message") == "0")
    }

    @Test func thePublicParserStillRejectsThem() {
        #expect(throws: JSONParseError.self) { try JSONValue.parse("1e400") }
    }
}
