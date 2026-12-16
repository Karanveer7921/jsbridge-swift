/// An error with a wire error code. Thrown by the codec, and by bridge members to send custom codes.
public struct BridgeError: Error, Sendable, Equatable, CustomStringConvertible {
    public let code: String
    public let message: String

    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }

    public var description: String { "\(code): \(message)" }

    /// `INVALID_REQUEST`: an argument or `set` value is missing or has the wrong type.
    public static func invalidArgument(_ message: String) -> BridgeError {
        BridgeError(code: BridgeErrorCode.invalidRequest, message: message)
    }

    /// `SERIALIZATION_ERROR`: a value cannot be encoded for the wire.
    public static func serialization(_ message: String) -> BridgeError {
        BridgeError(code: BridgeErrorCode.serializationError, message: message)
    }

    /// `READ_ONLY_PROPERTY` with the Kotlin host's message.
    public static func readOnly(property: String) -> BridgeError {
        BridgeError(code: BridgeErrorCode.readOnlyProperty, message: "Property '\(property)' is read-only.")
    }

    /// `WRITE_ONLY_PROPERTY` with the Kotlin host's message.
    public static func writeOnly(property: String) -> BridgeError {
        BridgeError(code: BridgeErrorCode.writeOnlyProperty, message: "Property '\(property)' is write-only.")
    }

    static func nonFinite(_ value: Double) -> BridgeError {
        let name = value.isNaN ? "NaN" : (value < 0 ? "-Infinity" : "Infinity")
        return .serialization("\(name) cannot be sent over the bridge: NaN and Infinity are not valid JSON.")
    }
}
