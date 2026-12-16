import Foundation
import Synchronization

/// Holds the registered bridges and answers wire messages: decode, route, call, encode.
///
/// Registration is rare and may happen at any time; request handling on any thread reads an immutable snapshot
/// of the registry, so it never sees a half-done registration. Every `init` reply lists the capabilities
/// registered at that moment.
public final class BridgeRuntime: Sendable {
    /// The endpoint name this runtime serves. Informational: `init` requests are not checked against it.
    public let bridgeName: String
    /// The codec handed to bridge entry points, carrying ``configuration``.
    public let codec: BridgeCodec
    public let configuration: BridgeConfiguration
    private let registry = Mutex(BridgeRegistry())

    public init(
        bridgeName: String = BridgeConstants.defaultBridgeName,
        codec: BridgeCodec = .default,
        configuration: BridgeConfiguration = .default
    ) {
        self.bridgeName = bridgeName
        self.codec = codec.configured(with: configuration)
        self.configuration = configuration
    }

    // MARK: Registration

    /// Registers a bridge instance. Registering the same instance again does nothing.
    ///
    /// - Throws: ``BridgeRegistrationError`` for a second instance of the same type, a second root bridge,
    ///   a duplicate namespace or path, a path equal to a namespace, or an invalid or reserved name.
    public func register<Bridge: JSBridgeExportable & Sendable>(_ bridge: Bridge) throws(BridgeRegistrationError) {
        let registration = try BridgeRegistration(
            descriptor: Bridge.bridgeDescriptor,
            target: ExportedTarget(bridge: bridge),
            identity: (ObjectIdentifier(Bridge.self), ObjectIdentifier(bridge), String(describing: Bridge.self))
        )
        try add(registration)
    }

    /// Registers members built imperatively. `namespace` `nil` registers root members.
    ///
    /// - Throws: whatever `build` throws, or ``BridgeRegistrationError`` (same rules as ``register(_:)``).
    public func register(namespace: String?, _ build: (inout BridgeBuilder) throws -> Void) throws {
        var builder = BridgeBuilder(namespace: namespace)
        try build(&builder)
        try add(builder.registration())
    }

    private func add(_ registration: BridgeRegistration) throws(BridgeRegistrationError) {
        try registry.withLock { (registry: inout BridgeRegistry) throws(BridgeRegistrationError) in
            registry = try registry.adding(registration)
        }
    }

    /// The capabilities sent in the `init` reply: bridges in registration order; per bridge its namespace entry,
    /// then functions, then properties.
    public var capabilities: [BridgeCapability] {
        registry.withLock { $0.capabilities }
    }

    private var snapshot: BridgeRegistry {
        registry.withLock { $0 }
    }

    // MARK: Messages

    /// The reply to one wire message, or `nil` when the message is not an answerable request (no reply).
    ///
    /// Runs on ``BridgeExecutors/background`` (off the main thread) whatever the caller's isolation.
    @concurrent
    public func handle(rawMessage: String) async -> String? {
        await withTaskExecutorPreference(configuration.executors.background) {
            await self.reply(to: self.codec.decodeRequest(rawMessage))
        }
    }

    /// The encoded reply for a classified message, or `nil` for ignored input.
    func reply(to decoded: DecodeResult) async -> String? {
        let reply: BridgeReply
        switch decoded {
        case .ignored:
            return nil
        case .invalid(let id, let operation, let message):
            reply = .invalidRequest(id: id, operation: operation, message: message)
        case .valid(let request):
            reply = await self.reply(to: request)
        }
        return encode(reply)
    }

    func encode(_ reply: BridgeReply) -> String? {
        do throws(BridgeError) {
            return try codec.encodeReply(reply)
        } catch {
            // A result holding NaN or infinity (for example a `JSONValue` built by the member).
            let fallback = BridgeReply(
                operation: reply.operation,
                id: reply.id,
                outcome: .error(BridgeErrorPayload(code: error.code, message: error.message))
            )
            return try? codec.encodeReply(fallback)
        }
    }

    /// Routes a valid request and runs it.
    func reply(to request: BridgeRequest) async -> BridgeReply {
        let registry = snapshot
        let outcome: BridgeReply.Outcome
        switch request {
        case .`init`(_, let sessionId, _, _):
            outcome = .success(initResult(sessionId: sessionId, capabilities: registry.capabilities))
        case .invoke(_, let path, let args, _):
            guard let route = registry.functions[path] else {
                outcome = .error(
                    BridgeErrorPayload(
                        code: BridgeErrorCode.methodNotFound,
                        message: "Target method '\(path)' is not registered on native bridge."))
                break
            }
            do {
                switch try await route.target.invoke(route.member, codec.arguments(args), codec) {
                case .void: outcome = .ack
                case .value(let value): outcome = .success(value)
                }
            } catch {
                outcome = .error(Self.errorPayload(for: error))
            }
        case .get(_, let path, _):
            guard let route = registry.properties[path] else {
                outcome = .error(Self.propertyNotFound(path))
                break
            }
            guard route.readable else {
                outcome = .error(Self.errorPayload(for: BridgeError.writeOnly(property: route.member)))
                break
            }
            do {
                outcome = .success(try await route.target.get(route.member, codec))
            } catch {
                outcome = .error(Self.errorPayload(for: error))
            }
        case .set(_, let path, let value, _):
            guard let route = registry.properties[path] else {
                outcome = .error(Self.propertyNotFound(path))
                break
            }
            // Checked before the member runs and before the value is decoded, as on Kotlin.
            guard route.writable else {
                outcome = .error(Self.errorPayload(for: BridgeError.readOnly(property: route.member)))
                break
            }
            do {
                try await route.target.set(route.member, value, codec)
                outcome = .ack
            } catch {
                outcome = .error(Self.errorPayload(for: error))
            }
        }
        return BridgeReply(operation: request.operation, id: request.id, outcome: outcome)
    }

    private static func propertyNotFound(_ path: String) -> BridgeErrorPayload {
        BridgeErrorPayload(
            code: BridgeErrorCode.propertyNotFound, message: "Property '\(path)' is not registered on native bridge.")
    }

    /// Maps a thrown error to the reply's `error` object: a ``BridgeError`` keeps its code and message; anything
    /// else is `NATIVE_ERROR` with the error's `errorDescription` (`LocalizedError`) or its description.
    static func errorPayload(for error: any Error) -> BridgeErrorPayload {
        if let error = error as? BridgeError {
            return BridgeErrorPayload(code: error.code, message: error.message)
        }
        if let localized = error as? any LocalizedError, let description = localized.errorDescription {
            return BridgeErrorPayload(code: BridgeErrorCode.nativeError, message: description)
        }
        return BridgeErrorPayload(code: BridgeErrorCode.nativeError, message: String(describing: error))
    }
}
