/// What a bridge function returned: nothing (`ack` reply) or a value (`success` reply with `result`).
public enum BridgeResult: Sendable, Equatable {
    case void
    case value(JSONValue)
}

/// The bridge codec: request classification, value conversion and message encoding.
public struct BridgeCodec: Sendable {
    public static let `default` = BridgeCodec()

    public let valueDecoder: BridgeValueDecoder
    public let valueEncoder: BridgeValueEncoder

    public init() {
        self.init(policy: .lenient)
    }

    init(policy: CoercionPolicy) {
        valueDecoder = BridgeValueDecoder(policy: policy)
        valueEncoder = BridgeValueEncoder()
    }

    // MARK: Values

    /// Decodes a parameter-level value.
    public func decode<T: Decodable>(_ type: T.Type, from value: JSONValue) throws(BridgeError) -> T {
        try valueDecoder.decode(type, from: value)
    }

    /// Encodes a value for the wire.
    public func encode<T: Encodable>(_ value: T) throws(BridgeError) -> JSONValue {
        try valueEncoder.encode(value)
    }

    /// Decodes the value of a `set` request for property `name`. `nil`/`null` is accepted only for optional types.
    public func decodeProperty<T: Decodable>(_ type: T.Type, _ value: JSONValue?, name: String) throws(BridgeError)
        -> T
    {
        try valueDecoder.decodeRequired(type, value, what: "value for property '\(name)'")
    }

    /// Positional arguments decoded with this codec's rules.
    public func arguments(_ values: [JSONValue]) -> BridgeArguments {
        BridgeArguments(values, decoder: valueDecoder)
    }

    /// The result of a function that returns a value (`nil` becomes `null`, which is still sent).
    public func result<T: Encodable>(_ value: T) throws(BridgeError) -> BridgeResult {
        .value(try encode(value))
    }

    /// The result of a function that returns nothing.
    public func result(_ value: Void) -> BridgeResult {
        .void
    }

    // MARK: Messages

    /// Classifies an incoming message (valid, invalid and answered, or ignored).
    package func decodeRequest(_ raw: String) -> DecodeResult {
        RequestDecoding.decode(raw)
    }

    /// Compact JSON text of a reply.
    ///
    /// - Throws: ``BridgeError`` with code `SERIALIZATION_ERROR` if the result contains NaN or infinity.
    package func encodeReply(_ reply: BridgeReply) throws(BridgeError) -> String {
        try reply.jsonValue.serialized()
    }

    /// Compact JSON text of an event.
    ///
    /// - Throws: ``BridgeError`` with code `SERIALIZATION_ERROR` if the payload contains NaN or infinity.
    package func encodeEvent(_ event: BridgeEvent) throws(BridgeError) -> String {
        try event.jsonValue.serialized()
    }
}
