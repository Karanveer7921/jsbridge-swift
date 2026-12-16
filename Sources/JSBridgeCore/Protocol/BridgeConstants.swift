/// Wire protocol constants shared with the JavaScript client and the Kotlin host.
public enum BridgeConstants {
    /// The wire protocol version this host speaks. The client compares it by strict equality.
    public static let protocolVersion = 1
    /// Endpoint name used by both sides by default.
    public static let defaultBridgeName = "NativeBridge"
    /// Joins namespace and member: `user:greet`.
    public static let pathSeparator = ":"
    /// This library's version, sent as `bridgeVersion` in the `init` reply. Informational only, and separate from
    /// `protocolVersion`: it follows the release tag and equals the Kotlin libraries' version while both hosts are
    /// kept in step. Update it (and `BridgeContracts.version`) with every release.
    public static let libraryVersion = "0.2.1"
    /// Session id answered when an `init` request carries none.
    public static let defaultSessionId = "sess-default"
    /// Maximum `{`/`[` nesting of an incoming message, counting the envelope object as level 1
    /// (a request's `args` array is at level 3).
    public static let maxNestingDepth = 256

    /// Message `type` values.
    public enum MessageType {
        public static let request = "request"
        public static let reply = "reply"
        public static let ack = "ack"
        public static let event = "event"
    }
}

/// Error codes sent in `reply.error.code`.
public enum BridgeErrorCode {
    public static let nativeError = "NATIVE_ERROR"
    public static let invalidRequest = "INVALID_REQUEST"
    public static let methodNotFound = "METHOD_NOT_FOUND"
    public static let propertyNotFound = "PROPERTY_NOT_FOUND"
    public static let readOnlyProperty = "READ_ONLY_PROPERTY"
    public static let writeOnlyProperty = "WRITE_ONLY_PROPERTY"
    public static let serializationError = "SERIALIZATION_ERROR"
    public static let internalError = "INTERNAL_ERROR"
}
