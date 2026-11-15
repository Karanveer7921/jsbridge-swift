/// Two-phase request decoding, reproducing the Kotlin host's classification.
///
/// 1. Blank text, text that is not a JSON object, a `type` other than `"request"`, a missing or empty `id`, or an
///    unknown `operation` are ignored (no reply).
/// 2. Otherwise the payload is validated per operation; any problem is an `INVALID_REQUEST` reply that echoes `id`
///    and `operation`.
///
/// Messages nested deeper than the limit are never parsed. If the linear envelope scan can still read `type`,
/// `id` and `operation`, they are answered `INVALID_REQUEST`; otherwise ignored.
///
/// String fields of the payload (`path`, `sessionId`, `bridgeName`, `clientVersion`) must be JSON strings. The
/// Kotlin host also accepts numbers and booleans there and converts them to text; this host answers
/// `INVALID_REQUEST` instead, which the protocol allows (the JS client always sends strings).
///
/// A number literal beyond the `Double` range (`1e400`) is not a syntax error: it is kept as infinity, and
/// decoding the argument or `set` value that contains it fails with `INVALID_REQUEST`, as on Kotlin. Such a
/// value in `id`, `type` or `operation` is not a string, so the message is ignored.
enum RequestDecoding {
    static func decode(_ raw: String, maxDepth: Int = BridgeConstants.maxNestingDepth) -> DecodeResult {
        if raw.allSatisfy(\.isWhitespace) { return .ignored }

        if EnvelopeScanner.exceedsNestingDepth(raw, maxDepth: maxDepth) {
            guard let envelope = EnvelopeScanner.scan(raw),
                envelope.type == BridgeConstants.MessageType.request,
                let id = envelope.id, !id.isEmpty,
                let name = envelope.operation, let operation = BridgeOperation(rawValue: name)
            else { return .ignored }
            return .invalid(
                id: id,
                operation: operation,
                message: "Invalid '\(name)' request: nesting depth exceeds the limit of \(maxDepth)"
            )
        }

        guard let root = try? JSONParser.parse(raw, maxDepth: maxDepth, keepsOutOfRangeNumbers: true),
            case .object(let envelope) = root
        else {
            return .ignored
        }
        guard case .string(BridgeConstants.MessageType.request)? = envelope["type"],
            case .string(let id)? = envelope["id"], !id.isEmpty,
            case .string(let name)? = envelope["operation"], let operation = BridgeOperation(rawValue: name)
        else { return .ignored }

        do throws(EnvelopeError) {
            return .valid(try request(operation, id: id, envelope: envelope))
        } catch {
            return .invalid(id: id, operation: operation, message: "Invalid '\(name)' request: \(error.message)")
        }
    }

    struct EnvelopeError: Error {
        let message: String
    }

    private static func request(_ operation: BridgeOperation, id: String, envelope: JSONObject) throws(EnvelopeError)
        -> BridgeRequest
    {
        let payload = try payloadObject(envelope)
        switch operation {
        case .`init`:
            if let version = envelope["protocolVersion"] { try checkProtocolVersion(version) }
            return .`init`(
                id: id,
                sessionId: try optionalString(payload, "sessionId"),
                bridgeName: try stringWithDefault(payload, "bridgeName"),
                clientVersion: try stringWithDefault(payload, "clientVersion")
            )
        case .invoke:
            let args: [JSONValue]
            switch payload["args"] {
            case nil: args = []
            case .array(let elements)?: args = elements
            case let other?:
                throw EnvelopeError(message: "Field 'args' must be an array but was \(other.kindDescription)")
            }
            return .invoke(
                id: id,
                path: try requiredString(payload, "path"),
                args: args,
                sessionId: try optionalString(payload, "sessionId")
            )
        case .get:
            return .get(
                id: id, path: try requiredString(payload, "path"), sessionId: try optionalString(payload, "sessionId"))
        case .set:
            return .set(
                id: id,
                path: try requiredString(payload, "path"),
                value: payload["value"],
                sessionId: try optionalString(payload, "sessionId")
            )
        }
    }

    private static func payloadObject(_ envelope: JSONObject) throws(EnvelopeError) -> JSONObject {
        switch envelope["payload"] {
        case .object(let payload)?: return payload
        case nil: throw EnvelopeError(message: "Field 'payload' is required, but it was missing")
        case let other?:
            throw EnvelopeError(message: "Field 'payload' must be an object but was \(other.kindDescription)")
        }
    }

    /// `protocolVersion` is not compared (any integer is accepted), but it must be a 32-bit integer or a string
    /// holding one, as on Kotlin.
    private static func checkProtocolVersion(_ value: JSONValue) throws(EnvelopeError) {
        let coercion = Coercion(policy: .lenient)
        switch value {
        case .int, .string:
            if (try? coercion.integer(value, as: Int32.self, site: .field)) != nil { return }
        default:
            break
        }
        throw EnvelopeError(message: "Field 'protocolVersion' must be an integer but was \(value.kindDescription)")
    }

    private static func requiredString(_ payload: JSONObject, _ key: String) throws(EnvelopeError) -> String {
        switch payload[key] {
        case .string(let s)?: return s
        case nil: throw EnvelopeError(message: "Field '\(key)' is required, but it was missing")
        case let other?: throw notAString(key, other)
        }
    }

    private static func optionalString(_ payload: JSONObject, _ key: String) throws(EnvelopeError) -> String? {
        switch payload[key] {
        case .string(let s)?: return s
        case nil, .null?: return nil
        case let other?: throw notAString(key, other)
        }
    }

    private static func stringWithDefault(_ payload: JSONObject, _ key: String) throws(EnvelopeError) -> String {
        switch payload[key] {
        case .string(let s)?: return s
        case nil: return ""
        case let other?: throw notAString(key, other)
        }
    }

    private static func notAString(_ key: String, _ value: JSONValue) -> EnvelopeError {
        EnvelopeError(message: "Field '\(key)' must be a string but was \(value.kindDescription)")
    }
}
