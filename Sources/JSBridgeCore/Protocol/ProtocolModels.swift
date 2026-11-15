/// Request operations.
public enum BridgeOperation: String, Sendable, CaseIterable {
    case `init` = "init"
    case invoke
    case get
    case set
}

/// Reply statuses.
public enum ReplyStatus: String, Sendable {
    case success
    case ack
    case error
}

/// Capability kinds listed in the `init` reply.
public enum CapabilityKind: String, Sendable {
    case function
    case property
    case namespace
}

/// One entry of the `init` reply's `capabilities` array. `readable` and `writable` are always encoded.
public struct BridgeCapability: Sendable, Hashable {
    public let path: String
    public let kind: CapabilityKind
    public let readable: Bool
    public let writable: Bool

    public init(path: String, kind: CapabilityKind, readable: Bool = true, writable: Bool = false) {
        self.path = path
        self.kind = kind
        self.readable = readable
        self.writable = writable
    }

    var jsonValue: JSONValue {
        [
            "path": .string(path),
            "kind": .string(kind.rawValue),
            "readable": .bool(readable),
            "writable": .bool(writable),
        ]
    }
}

/// The `error` object of an error reply.
public struct BridgeErrorPayload: Sendable, Equatable {
    public let code: String
    public let message: String
    public let details: JSONValue?

    public init(code: String, message: String, details: JSONValue? = nil) {
        self.code = code
        self.message = message
        self.details = details
    }
}

/// A request that passed envelope validation.
package enum BridgeRequest: Sendable, Equatable {
    case `init`(id: String, sessionId: String?, bridgeName: String, clientVersion: String)
    case invoke(id: String, path: String, args: [JSONValue], sessionId: String?)
    case get(id: String, path: String, sessionId: String?)
    /// `value` is `nil` when the key is absent; an explicit `null` is `.null`. Both mean "no value".
    case set(id: String, path: String, value: JSONValue?, sessionId: String?)

    package var id: String {
        switch self {
        case .`init`(let id, _, _, _), .invoke(let id, _, _, _), .get(let id, _, _), .set(let id, _, _, _):
            return id
        }
    }

    package var operation: BridgeOperation {
        switch self {
        case .`init`: return .`init`
        case .invoke: return .invoke
        case .get: return .get
        case .set: return .set
        }
    }
}

/// How an incoming message is classified.
package enum DecodeResult: Sendable, Equatable {
    /// A well-formed request: exactly one reply is due.
    case valid(BridgeRequest)
    /// `type`, `id` and `operation` are readable but the rest is malformed: answer `INVALID_REQUEST`.
    case invalid(id: String, operation: BridgeOperation, message: String)
    /// Not an answerable request: no reply.
    case ignored
}

/// A reply envelope.
package struct BridgeReply: Sendable, Equatable {
    package enum Outcome: Sendable, Equatable {
        /// Writes `"result"`, also when the value is `.null`.
        case success(JSONValue)
        /// Writes no `"result"` key.
        case ack
        case error(BridgeErrorPayload)
    }

    package let operation: BridgeOperation
    package let id: String
    package let outcome: Outcome

    package init(operation: BridgeOperation, id: String, outcome: Outcome) {
        self.operation = operation
        self.id = id
        self.outcome = outcome
    }

    /// The `INVALID_REQUEST` reply for an ``DecodeResult/invalid(id:operation:message:)`` classification.
    package static func invalidRequest(id: String, operation: BridgeOperation, message: String) -> BridgeReply {
        BridgeReply(
            operation: operation,
            id: id,
            outcome: .error(BridgeErrorPayload(code: BridgeErrorCode.invalidRequest, message: message))
        )
    }

    /// The envelope as JSON, keys in the order the Kotlin host writes them.
    package var jsonValue: JSONValue {
        var object: JSONObject = [
            "type": .string(BridgeConstants.MessageType.reply),
            "operation": .string(operation.rawValue),
            "id": .string(id),
        ]
        switch outcome {
        case .success(let result):
            object["status"] = .string(ReplyStatus.success.rawValue)
            object["result"] = result
        case .ack:
            object["status"] = .string(ReplyStatus.ack.rawValue)
        case .error(let error):
            object["status"] = .string(ReplyStatus.error.rawValue)
            var payload: JSONObject = ["code": .string(error.code), "message": .string(error.message)]
            if let details = error.details { payload["details"] = details }
            object["error"] = .object(payload)
        }
        return .object(object)
    }
}

/// An event envelope. The payload is always written (`null` when empty).
package struct BridgeEvent: Sendable, Equatable {
    package let name: String
    package let payload: JSONValue

    package init(name: String, payload: JSONValue = .null) {
        self.name = name
        self.payload = payload
    }

    package var jsonValue: JSONValue {
        [
            "type": .string(BridgeConstants.MessageType.event),
            "name": .string(name),
            "payload": payload,
        ]
    }
}

/// The `result` of a successful `init` reply.
package func initResult(sessionId: String?, capabilities: [BridgeCapability]) -> JSONValue {
    [
        "protocolVersion": .int(Int64(BridgeConstants.protocolVersion)),
        "bridgeVersion": .string(BridgeConstants.libraryVersion),
        "sessionId": .string(sessionId ?? BridgeConstants.defaultSessionId),
        "capabilities": .array(capabilities.map(\.jsonValue)),
    ]
}
