/// A bridge type: the `@JSBridge` / `@JSRootBridge` macros add this conformance.
///
/// The protocol refines only `AnyObject`. `Sendable` is required where bridges are registered
/// (``BridgeRuntime/register(_:)``), so a bridge must be a `@MainActor` class, an `actor`, a `final class` with
/// immutable `Sendable` state, or a class that guards its state itself (`@unchecked Sendable` with a lock).
///
/// The `_bridge` entry points are implementation details of generated code and are not meant to be called or
/// written by hand. They take the isolation of the conforming type.
public protocol JSBridgeExportable: AnyObject {
    /// Namespace, root flag and capabilities (namespace entry, then functions, then properties, each in
    /// declaration order).
    static var bridgeDescriptor: BridgeDescriptor { get }

    /// Calls function `member` (its JS name) with positional arguments.
    func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult

    /// Reads property `member` (its JS name).
    func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue

    /// Writes property `member` (its JS name). `value` is `nil` when the request had no `value` key.
    func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws
}

/// Static description of a bridge type.
public struct BridgeDescriptor: Sendable {
    /// The JS namespace (`user` for `bridge.user.*`). Ignored for the root bridge.
    public let namespace: String
    /// `true` for the root bridge, whose members have single-segment paths (`platform`).
    public let isRoot: Bool
    /// Full paths (`user:greet`) in the order they are listed in the `init` reply.
    public let capabilities: [BridgeCapability]
    /// The explicit `@JSRunOn` choice per member JS name. Informational: generated code applies it.
    public let execution: [String: BridgeExecution]

    public init(
        namespace: String,
        isRoot: Bool,
        capabilities: [BridgeCapability],
        execution: [String: BridgeExecution] = [:]
    ) {
        self.namespace = namespace
        self.isRoot = isRoot
        self.capabilities = capabilities
        self.execution = execution
    }
}

/// A registration that breaks the registry rules. It is a programming error, raised at registration time.
public struct BridgeRegistrationError: Error, Sendable, Equatable, CustomStringConvertible {
    public enum Kind: String, Sendable, Equatable {
        /// Two functions or properties with the same path.
        case duplicatePath
        /// A function or property path equals a namespace, or a namespace equals a function or property path.
        case pathCollidesWithNamespace
        /// Two registrations with the same namespace.
        case duplicateNamespace
        /// A second, different instance of an already registered bridge type.
        case duplicateInstance
        /// A second root bridge.
        case secondRoot
        /// A namespace or member name that is not an identifier (`[A-Za-z_][A-Za-z0-9_]*`).
        case invalidName
        /// A reserved name (`then`, `__proto__`; at the root and as a namespace also `toString`, `toJSON`,
        /// `onEvent`, `dispose`).
        case reservedName
        /// A descriptor whose capabilities do not match its namespace or root flag.
        case invalidDescriptor
    }

    public let kind: Kind
    public let message: String

    public init(_ kind: Kind, _ message: String) {
        self.kind = kind
        self.message = message
    }

    public var description: String { "BridgeRegistrationError(\(kind.rawValue)): \(message)" }
}
