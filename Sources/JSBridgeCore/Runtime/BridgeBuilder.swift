/// Imperative registration, for dynamic or third-party types:
///
/// ```swift
/// try runtime.register(namespace: "legacy") { b in
///     b.method("ping") { _ in "pong" }
///     b.method("add") { args in
///         try args.decode(Int32.self, at: 0, name: "a") + args.decode(Int32.self, at: 1, name: "b")
///     }
///     b.voidMethod("reset") { _ in store.reset() }
///     b.property("count", get: { store.count })
///     b.property("mode", get: { store.mode }, set: { store.mode = try $0.decode(Mode.self) })
/// }
/// ```
///
/// Same validation and wire behaviour as macro-generated adapters. Closures are `@Sendable` and run off the main
/// thread, on the runtime's background executor; hop to the main actor inside them where needed. In the `init`
/// reply, functions are listed before properties, each in the order they were added.
public struct BridgeBuilder {
    typealias Function = @Sendable (BridgeArguments, BridgeCodec) async throws -> BridgeResult
    typealias Getter = @Sendable (BridgeCodec) async throws -> JSONValue
    typealias Setter = @Sendable (JSONValue?, BridgeCodec) async throws -> Void

    struct Property {
        let name: String
        let get: Getter?
        let set: Setter?
    }

    /// `nil` for root members.
    public let namespace: String?
    private(set) var functions: [(name: String, body: Function)] = []
    private(set) var properties: [Property] = []

    init(namespace: String?) {
        self.namespace = namespace
    }

    /// A function that returns a value (`success` reply; `nil` is sent as `null`).
    public mutating func method<Result: Encodable & SendableMetatype>(
        _ name: String,
        _ body: @escaping @Sendable (BridgeArguments) async throws -> Result
    ) {
        functions.append((name, { args, codec in try codec.result(try await body(args)) }))
    }

    /// A function that returns nothing (`ack` reply).
    public mutating func voidMethod(_ name: String, _ body: @escaping @Sendable (BridgeArguments) async throws -> Void)
    {
        functions.append(
            (
                name,
                { args, _ in
                    try await body(args)
                    return .void
                }
            ))
    }

    /// A read-only property.
    public mutating func property<Value: Encodable & SendableMetatype>(
        _ name: String,
        get: @escaping @Sendable () async throws -> Value
    ) {
        properties.append(Property(name: name, get: Self.getter(get), set: nil))
    }

    /// A readable and writable property.
    public mutating func property<Value: Encodable & SendableMetatype>(
        _ name: String,
        get: @escaping @Sendable () async throws -> Value,
        set: @escaping @Sendable (BridgePropertyValue) async throws -> Void
    ) {
        properties.append(Property(name: name, get: Self.getter(get), set: Self.setter(name, set)))
    }

    /// A write-only property: `get` answers `WRITE_ONLY_PROPERTY`.
    public mutating func property(_ name: String, set: @escaping @Sendable (BridgePropertyValue) async throws -> Void) {
        properties.append(Property(name: name, get: nil, set: Self.setter(name, set)))
    }

    private static func getter<Value: Encodable & SendableMetatype>(_ get: @escaping @Sendable () async throws -> Value)
        -> Getter
    {
        { codec in try codec.encode(try await get()) }
    }

    private static func setter(_ name: String, _ set: @escaping @Sendable (BridgePropertyValue) async throws -> Void)
        -> Setter
    {
        { value, codec in try await set(BridgePropertyValue(name: name, value: value, codec: codec)) }
    }

    /// The registration for the runtime. Paths are validated there.
    func registration() -> BridgeRegistration {
        let prefix = namespace.map { $0 + BridgeConstants.pathSeparator } ?? ""
        let functionCapabilities = functions.map { BridgeCapability(path: prefix + $0.name, kind: .function) }
        let propertyCapabilities = properties.map {
            BridgeCapability(path: prefix + $0.name, kind: .property, readable: $0.get != nil, writable: $0.set != nil)
        }
        return BridgeRegistration(
            namespace: namespace,
            functions: functionCapabilities,
            properties: propertyCapabilities,
            target: BuiltTarget(builder: self)
        )
    }
}

/// The value of a `set` request handed to a builder property's setter.
public struct BridgePropertyValue: Sendable {
    /// The property's JS name, used in error messages.
    public let name: String
    /// The raw value; `nil` when the request had no `value` key. May hold numbers outside the `Double` range as
    /// infinity: decode it rather than forwarding it.
    public let value: JSONValue?
    let codec: BridgeCodec

    /// Decodes the value with the bridge's coercion rules. `null` or a missing value is accepted only for optional
    /// types.
    ///
    /// - Throws: ``BridgeError`` with code `INVALID_REQUEST`.
    public func decode<T: Decodable>(_ type: T.Type) throws(BridgeError) -> T {
        try codec.decodeProperty(type, value, name: name)
    }

    /// Like ``decode(_:)``, naming the property `name` in error messages.
    public func decode<T: Decodable>(_ type: T.Type, name: String) throws(BridgeError) -> T {
        try codec.decodeProperty(type, value, name: name)
    }
}

/// A builder registration's members.
struct BuiltTarget: BridgeTarget {
    private let functions: [String: BridgeBuilder.Function]
    private let getters: [String: BridgeBuilder.Getter]
    private let setters: [String: BridgeBuilder.Setter]

    init(builder: BridgeBuilder) {
        // Duplicate names are rejected by the registry before these tables are used; keep the first.
        functions = Dictionary(builder.functions.map { ($0.name, $0.body) }, uniquingKeysWith: { first, _ in first })
        getters = Dictionary(
            builder.properties.compactMap { property in property.get.map { (property.name, $0) } },
            uniquingKeysWith: { first, _ in first })
        setters = Dictionary(
            builder.properties.compactMap { property in property.set.map { (property.name, $0) } },
            uniquingKeysWith: { first, _ in first })
    }

    func invoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
        guard let function = functions[member] else {
            throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
        }
        return try await function(args, codec)
    }

    func get(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
        guard let getter = getters[member] else { throw BridgeError.writeOnly(property: member) }
        return try await getter(codec)
    }

    func set(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
        guard let setter = setters[member] else { throw BridgeError.readOnly(property: member) }
        try await setter(value, codec)
    }
}
