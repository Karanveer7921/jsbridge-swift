/// The object a route calls: a registered bridge instance or a builder registration.
protocol BridgeTarget: Sendable {
    func invoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult
    func get(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue
    func set(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws
}

/// A registered ``JSBridgeExportable`` instance.
struct ExportedTarget<Bridge: JSBridgeExportable & Sendable>: BridgeTarget {
    let bridge: Bridge

    func invoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
        try await bridge._bridgeInvoke(member, args, codec)
    }

    func get(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
        try await bridge._bridgeGet(member, codec)
    }

    func set(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
        try await bridge._bridgeSet(member, value, codec)
    }
}

struct FunctionRoute: Sendable {
    let member: String
    let target: any BridgeTarget
}

struct PropertyRoute: Sendable {
    let member: String
    let readable: Bool
    let writable: Bool
    let target: any BridgeTarget
}

/// One bridge about to be added to the registry.
struct BridgeRegistration: Sendable {
    /// `nil` for the root bridge.
    let namespace: String?
    /// Function and property capabilities with full paths, in listing order (functions first).
    let functions: [BridgeCapability]
    let properties: [BridgeCapability]
    let target: any BridgeTarget
    /// Identity of the bridge type and instance, for exportable bridges (builder registrations have none).
    let identity: (type: ObjectIdentifier, instance: ObjectIdentifier, typeName: String)?

    /// Splits a macro-generated descriptor into namespace, functions and properties, checking that every path
    /// belongs to the descriptor's namespace (or is a single segment for the root).
    init(
        descriptor: BridgeDescriptor,
        target: any BridgeTarget,
        identity: (type: ObjectIdentifier, instance: ObjectIdentifier, typeName: String)
    ) throws(BridgeRegistrationError) {
        let namespace = descriptor.isRoot ? nil : descriptor.namespace
        var functions: [BridgeCapability] = []
        var properties: [BridgeCapability] = []
        for capability in descriptor.capabilities {
            switch capability.kind {
            case .namespace:
                guard let namespace, capability.path == namespace else {
                    throw BridgeRegistrationError(
                        .invalidDescriptor,
                        "\(identity.typeName): namespace capability '\(capability.path)' does not match the bridge's "
                            + (namespace.map { "namespace '\($0)'." } ?? "root flag.")
                    )
                }
            case .function:
                functions.append(capability)
            case .property:
                properties.append(capability)
            }
        }
        self.namespace = namespace
        self.functions = functions
        self.properties = properties
        self.target = target
        self.identity = identity
    }

    init(namespace: String?, functions: [BridgeCapability], properties: [BridgeCapability], target: any BridgeTarget) {
        self.namespace = namespace
        self.functions = functions
        self.properties = properties
        self.target = target
        self.identity = nil
    }

    var label: String { identity?.typeName ?? (namespace.map { "namespace '\($0)'" } ?? "root registration") }

    /// The capabilities as listed in the `init` reply: the namespace entry, then functions, then properties.
    var capabilities: [BridgeCapability] {
        let namespaceEntry = namespace.map { [BridgeCapability(path: $0, kind: .namespace)] } ?? []
        return namespaceEntry + functions + properties
    }

    /// The member name of `path`, after checking it is `namespace:member` (or `member` at the root) with a
    /// valid, non-reserved member name.
    func member(of path: String) throws(BridgeRegistrationError) -> String {
        let member: Substring
        if let namespace {
            let prefix = namespace + BridgeConstants.pathSeparator
            guard path.hasPrefix(prefix) else {
                throw BridgeRegistrationError(
                    .invalidDescriptor, "\(label): path '\(path)' is not in namespace '\(namespace)'.")
            }
            member = path.dropFirst(prefix.count)
        } else {
            member = Substring(path)
        }
        let name = String(member)
        try NameRules.checkIdentifier(name, what: "member name", in: path)
        if NameRules.reservedEverywhere.contains(name)
            || (namespace == nil && NameRules.reservedAtRoot.contains(name))
        {
            throw BridgeRegistrationError(.reservedName, "\(label): '\(name)' is a reserved name (path '\(path)').")
        }
        return name
    }
}

enum NameRules {
    static let reservedEverywhere: Set<String> = ["then", "__proto__"]
    /// Intercepted by the JS root proxy: not allowed as root members or namespace names.
    static let reservedAtRoot: Set<String> = ["toString", "toJSON", "onEvent", "dispose"]

    static func isIdentifier(_ name: String) -> Bool {
        guard let first = name.utf8.first, isIdentifierStart(first) else { return false }
        return name.utf8.dropFirst().allSatisfy {
            isIdentifierStart($0) || (UInt8(ascii: "0")...UInt8(ascii: "9")) ~= $0
        }
    }

    private static func isIdentifierStart(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")) ~= byte || (UInt8(ascii: "A")...UInt8(ascii: "Z")) ~= byte
            || byte == UInt8(ascii: "_")
    }

    static func checkIdentifier(_ name: String, what: String, in context: String) throws(BridgeRegistrationError) {
        guard isIdentifier(name) else {
            throw BridgeRegistrationError(
                .invalidName, "'\(name)' (\(context)) is not a valid \(what): use [A-Za-z_][A-Za-z0-9_]*.")
        }
    }

    static func checkNamespace(_ namespace: String) throws(BridgeRegistrationError) {
        try checkIdentifier(namespace, what: "namespace", in: "namespace")
        if reservedEverywhere.contains(namespace) || reservedAtRoot.contains(namespace) {
            throw BridgeRegistrationError(.reservedName, "'\(namespace)' is a reserved name and cannot be a namespace.")
        }
    }
}

/// An immutable snapshot of everything registered. Request handling reads a snapshot; registration builds a new
/// one and swaps it in.
struct BridgeRegistry: Sendable {
    private(set) var functions: [String: FunctionRoute] = [:]
    private(set) var properties: [String: PropertyRoute] = [:]
    private(set) var namespaces: Set<String> = []
    private(set) var capabilities: [BridgeCapability] = []
    private(set) var hasRoot = false
    /// Registered instance per bridge type.
    private var instances: [ObjectIdentifier: ObjectIdentifier] = [:]

    /// `self` plus `registration`, or an error if it breaks a registry rule. Re-registering the same instance
    /// returns `self` unchanged.
    func adding(_ registration: BridgeRegistration) throws(BridgeRegistrationError) -> BridgeRegistry {
        if let identity = registration.identity, let existing = instances[identity.type] {
            if existing == identity.instance { return self }
            throw BridgeRegistrationError(
                .duplicateInstance, "Another instance of \(identity.typeName) is already registered.")
        }
        var next = self
        if let namespace = registration.namespace {
            try NameRules.checkNamespace(namespace)
            if namespaces.contains(namespace) {
                throw BridgeRegistrationError(
                    .duplicateNamespace, "\(registration.label): namespace '\(namespace)' is already registered.")
            }
            if functions[namespace] != nil || properties[namespace] != nil {
                throw BridgeRegistrationError(
                    .pathCollidesWithNamespace,
                    "\(registration.label): namespace '\(namespace)' equals a registered function or property path.")
            }
            next.namespaces.insert(namespace)
        } else {
            if hasRoot {
                throw BridgeRegistrationError(
                    .secondRoot, "\(registration.label): only one root bridge can be registered.")
            }
            next.hasRoot = true
        }

        for (capabilities, isFunction) in [(registration.functions, true), (registration.properties, false)] {
            for capability in capabilities {
                let path = capability.path
                let member = try registration.member(of: path)
                if next.functions[path] != nil || next.properties[path] != nil {
                    throw BridgeRegistrationError(
                        .duplicatePath, "\(registration.label): path '\(path)' is already registered.")
                }
                if next.namespaces.contains(path) {
                    throw BridgeRegistrationError(
                        .pathCollidesWithNamespace, "\(registration.label): path '\(path)' equals a namespace.")
                }
                if isFunction {
                    next.functions[path] = FunctionRoute(member: member, target: registration.target)
                } else {
                    next.properties[path] = PropertyRoute(
                        member: member,
                        readable: capability.readable,
                        writable: capability.writable,
                        target: registration.target
                    )
                }
            }
        }

        if let identity = registration.identity {
            next.instances[identity.type] = identity.instance
        }
        next.capabilities += registration.capabilities
        return next
    }
}
