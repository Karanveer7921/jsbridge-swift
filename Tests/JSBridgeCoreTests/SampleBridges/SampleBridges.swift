import Foundation
import Synchronization

@testable import JSBridgeCore

// The sample bridges behind the golden vectors, translated from the Kotlin JVM sample. Each class is followed by
// its `JSBridgeExportable` extension written exactly as the `@JSBridge` macro will generate it, so the classes
// cover the isolation rules for generated code: non-isolated classes (implicit-execution check marker), a
// `@MainActor` class, an `actor`, a class written `nonisolated` (`@concurrent nonisolated` entry points), a
// `@JSRunOn(.main)` member of a non-isolated class, and `@JSRunOn(.background)` / `.io` members of a
// `@MainActor` class.
//
// Strings match the JVM sample's output so the captured replies compare exactly. Where the Kotlin sample
// iterates a map (in insertion order), the Swift sample sorts the keys, because Swift dictionaries are unordered.

/// Builds the sample bridges (on the main actor, where the `@MainActor` bridges are created) and registers them
/// in the JVM sample's order.
@MainActor enum SampleBridges {
    static func makeRuntime(configuration: BridgeConfiguration = .default) throws -> BridgeRuntime {
        let runtime = BridgeRuntime(configuration: configuration)
        try register(on: runtime)
        return runtime
    }

    static func register(on runtime: BridgeRuntime) throws {
        try runtime.register(RootBridge(platformDescription: "JVM Sample Engine (NodeJS / Desktop Interop)"))
        try runtime.register(UserBridge(platformName: "Kotlin"))
        try runtime.register(StorageUtils())
        try runtime.register(ObjectBridge())
        try runtime.register(DefaultBridge())
        try runtime.register(CustomApiBridge())
        try runtime.register(DataBridge())
        try runtime.register(ErrorBridge())
        try runtime.register(TypedBridge())
        try runtime.register(SampleContainer.NestedBridge())
    }
}

// MARK: - Root

// @JSRootBridge
final class RootBridge: Sendable {
    let platformDescription: String

    init(platformDescription: String) {
        self.platformDescription = platformDescription
    }

    // @JSMethod
    func platform() -> String { platformDescription }

    // @JSMethod
    func echo(message: String) -> String { "Echo: \(message)" }
}

extension RootBridge: JSBridgeExportable {
    nonisolated static let bridgeDescriptor = BridgeDescriptor(
        namespace: "",
        isRoot: true,
        capabilities: [
            .init(path: "platform", kind: .function, readable: true, writable: false),
            .init(path: "echo", kind: .function, readable: true, writable: false),
        ],
        execution: [:]
    )

    func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
        switch member {
        case "platform":
            codec._checkImplicitExecution(Self.self, "platform", #fileID)
            return try codec.result(platform())
        case "echo":
            codec._checkImplicitExecution(Self.self, "echo", #fileID)
            let a0 = try args.decode(String.self, at: 0, name: "message")
            return try codec.result(echo(message: a0))
        default:
            throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
        }
    }

    func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
        throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
    }

    func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
        throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
    }
}

// MARK: - user (@MainActor class)

// @JSBridge("user")
@MainActor final class UserBridge {
    let platformName: String

    init(platformName: String) {
        self.platformName = platformName
    }

    // @JSMethod
    func greet(name: String) -> String { "Hello, \(name) from \(platformName)!" }

    // @JSProperty
    let userId: String = "user_102938"
}

extension UserBridge: JSBridgeExportable {
    nonisolated static let bridgeDescriptor = BridgeDescriptor(
        namespace: "user",
        isRoot: false,
        capabilities: [
            .init(path: "user", kind: .namespace, readable: true, writable: false),
            .init(path: "user:greet", kind: .function, readable: true, writable: false),
            .init(path: "user:userId", kind: .property, readable: true, writable: false),
        ],
        execution: [:]
    )

    func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
        switch member {
        case "greet":
            let a0 = try args.decode(String.self, at: 0, name: "name")
            return try codec.result(greet(name: a0))
        default:
            throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
        }
    }

    func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
        switch member {
        case "userId":
            return try codec.encode(userId)
        default:
            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
        }
    }

    func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
        switch member {
        case "userId":
            throw BridgeError.readOnly(property: "userId")
        default:
            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
        }
    }
}

// MARK: - storageUtils (actor)

// @JSBridge (namespace from the type name)
actor StorageUtils {
    private var values: [String: String] = [:]

    // @JSMethod
    func getValue(key: String) -> String? { values[key] }

    // @JSMethod
    func setValue(key: String, value: String) { values[key] = value }

    // @JSMethod
    func clear() { values.removeAll() }

    // @JSProperty (mutable, but not writable: read-only on the wire)
    var theme: String = "dark"
}

extension StorageUtils: JSBridgeExportable {
    nonisolated static let bridgeDescriptor = BridgeDescriptor(
        namespace: "storageUtils",
        isRoot: false,
        capabilities: [
            .init(path: "storageUtils", kind: .namespace, readable: true, writable: false),
            .init(path: "storageUtils:getValue", kind: .function, readable: true, writable: false),
            .init(path: "storageUtils:setValue", kind: .function, readable: true, writable: false),
            .init(path: "storageUtils:clear", kind: .function, readable: true, writable: false),
            .init(path: "storageUtils:theme", kind: .property, readable: true, writable: false),
        ],
        execution: [:]
    )

    func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
        switch member {
        case "getValue":
            let a0 = try args.decode(String.self, at: 0, name: "key")
            return try codec.result(getValue(key: a0))
        case "setValue":
            let a0 = try args.decode(String.self, at: 0, name: "key")
            let a1 = try args.decode(String.self, at: 1, name: "value")
            setValue(key: a0, value: a1)
            return .void
        case "clear":
            clear()
            return .void
        default:
            throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
        }
    }

    func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
        switch member {
        case "theme":
            return try codec.encode(theme)
        default:
            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
        }
    }

    func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
        switch member {
        case "theme":
            throw BridgeError.readOnly(property: "theme")
        default:
            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
        }
    }
}

// MARK: - objectBridge (non-isolated class guarding its state with a Mutex)

// @JSBridge
final class ObjectBridge: Sendable {
    private let user = Mutex(User(name: "Karan", age: 25))

    // @JSMethod
    func getUser() -> User { user.withLock { $0 } }

    // @JSMethod
    func setUser(user newValue: User) { user.withLock { $0 = newValue } }
}

extension ObjectBridge: JSBridgeExportable {
    nonisolated static let bridgeDescriptor = BridgeDescriptor(
        namespace: "objectBridge",
        isRoot: false,
        capabilities: [
            .init(path: "objectBridge", kind: .namespace, readable: true, writable: false),
            .init(path: "objectBridge:getUser", kind: .function, readable: true, writable: false),
            .init(path: "objectBridge:setUser", kind: .function, readable: true, writable: false),
        ],
        execution: [:]
    )

    func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
        switch member {
        case "getUser":
            codec._checkImplicitExecution(Self.self, "getUser", #fileID)
            return try codec.result(getUser())
        case "setUser":
            codec._checkImplicitExecution(Self.self, "setUser", #fileID)
            let a0 = try args.decode(User.self, at: 0, name: "user")
            setUser(user: a0)
            return .void
        default:
            throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
        }
    }

    func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
        throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
    }

    func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
        throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
    }
}

// MARK: - defaultBridge (namespace derived from the class name)

// @JSBridge
final class DefaultBridge: Sendable {
    // @JSMethod
    func ping() -> String { "pong" }
}

extension DefaultBridge: JSBridgeExportable {
    nonisolated static let bridgeDescriptor = BridgeDescriptor(
        namespace: "defaultBridge",
        isRoot: false,
        capabilities: [
            .init(path: "defaultBridge", kind: .namespace, readable: true, writable: false),
            .init(path: "defaultBridge:ping", kind: .function, readable: true, writable: false),
        ],
        execution: [:]
    )

    func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
        switch member {
        case "ping":
            codec._checkImplicitExecution(Self.self, "ping", #fileID)
            return try codec.result(ping())
        default:
            throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
        }
    }

    func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
        throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
    }

    func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
        throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
    }
}

// MARK: - customApi (@MainActor class, explicit member name)

// @JSBridge("customApi")
@MainActor final class CustomApiBridge {
    // @JSMethod("doMagic")
    func executeMagic(prefix: String, value: Int32) -> String { "\(prefix)-\(value)" }

    // @JSProperty (mutable, but not writable: read-only on the wire)
    var activeState: Bool = true
}

extension CustomApiBridge: JSBridgeExportable {
    nonisolated static let bridgeDescriptor = BridgeDescriptor(
        namespace: "customApi",
        isRoot: false,
        capabilities: [
            .init(path: "customApi", kind: .namespace, readable: true, writable: false),
            .init(path: "customApi:doMagic", kind: .function, readable: true, writable: false),
            .init(path: "customApi:activeState", kind: .property, readable: true, writable: false),
        ],
        execution: [:]
    )

    func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
        switch member {
        case "doMagic":
            let a0 = try args.decode(String.self, at: 0, name: "prefix")
            let a1 = try args.decode(Int32.self, at: 1, name: "value")
            return try codec.result(executeMagic(prefix: a0, value: a1))
        default:
            throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
        }
    }

    func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
        switch member {
        case "activeState":
            return try codec.encode(activeState)
        default:
            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
        }
    }

    func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
        switch member {
        case "activeState":
            throw BridgeError.readOnly(property: "activeState")
        default:
            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
        }
    }
}

// MARK: - dataBridge (class written `nonisolated`)

// @JSBridge
nonisolated final class DataBridge: Sendable {
    // @JSMethod
    func getProfile(id: String) -> AccountProfile {
        AccountProfile(userId: id, tags: ["admin", "developer"], status: .active, note: nil)
    }

    // @JSMethod
    func processMap(metadata: [String: String]) -> Int32 { Int32(metadata.count) }

    // @JSMethod
    func processProfileMap(map: [String: AccountProfile]) -> [AccountProfile] {
        map.keys.sorted().compactMap { map[$0] }
    }

    // @JSMethod
    func getProfilesList() -> [AccountProfile] {
        [AccountProfile(userId: "1", tags: ["user"], status: .active, note: nil)]
    }

    // @JSMethod
    func getTimestamp() -> Date { Date(timeIntervalSince1970: 1_787_389_200) }  // 2026-08-22T09:00:00Z

    // @JSMethod
    func echoAny(value: JSONValue) -> JSONValue { value }
}

extension DataBridge: JSBridgeExportable {
    nonisolated static let bridgeDescriptor = BridgeDescriptor(
        namespace: "dataBridge",
        isRoot: false,
        capabilities: [
            .init(path: "dataBridge", kind: .namespace, readable: true, writable: false),
            .init(path: "dataBridge:getProfile", kind: .function, readable: true, writable: false),
            .init(path: "dataBridge:processMap", kind: .function, readable: true, writable: false),
            .init(path: "dataBridge:processProfileMap", kind: .function, readable: true, writable: false),
            .init(path: "dataBridge:getProfilesList", kind: .function, readable: true, writable: false),
            .init(path: "dataBridge:getTimestamp", kind: .function, readable: true, writable: false),
            .init(path: "dataBridge:echoAny", kind: .function, readable: true, writable: false),
        ],
        execution: [:]
    )

    // The type is written `nonisolated`: the entry points are `@concurrent nonisolated`.
    @concurrent nonisolated func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec)
        async throws -> BridgeResult
    {
        switch member {
        case "getProfile":
            let a0 = try args.decode(String.self, at: 0, name: "id")
            return try codec.result(getProfile(id: a0))
        case "processMap":
            let a0 = try args.decode([String: String].self, at: 0, name: "metadata")
            return try codec.result(processMap(metadata: a0))
        case "processProfileMap":
            let a0 = try args.decode([String: AccountProfile].self, at: 0, name: "map")
            return try codec.result(processProfileMap(map: a0))
        case "getProfilesList":
            return try codec.result(getProfilesList())
        case "getTimestamp":
            return try codec.result(getTimestamp())
        case "echoAny":
            let a0 = try args.decode(JSONValue.self, at: 0, name: "value")
            return try codec.result(echoAny(value: a0))
        default:
            throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
        }
    }

    @concurrent nonisolated func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
        throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
    }

    @concurrent nonisolated func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
        throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
    }
}

// MARK: - errorBridge (non-isolated class, `@JSRunOn(.main)` member)

struct SampleFailure: LocalizedError {
    let errorDescription: String?
}

// @JSBridge
final class ErrorBridge: Sendable {
    // @JSMethod @JSRunOn(.main)
    func triggerFailure() throws {
        throw SampleFailure(errorDescription: "Intentional native failure triggered")
    }

    // @JSProperty
    let readOnlyConfig: String = "v1.0-secure"
}

extension ErrorBridge: JSBridgeExportable {
    nonisolated static let bridgeDescriptor = BridgeDescriptor(
        namespace: "errorBridge",
        isRoot: false,
        capabilities: [
            .init(path: "errorBridge", kind: .namespace, readable: true, writable: false),
            .init(path: "errorBridge:triggerFailure", kind: .function, readable: true, writable: false),
            .init(path: "errorBridge:readOnlyConfig", kind: .property, readable: true, writable: false),
        ],
        execution: ["triggerFailure": .main]
    )

    func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
        switch member {
        case "triggerFailure":
            try await MainActor.run { try self.triggerFailure() }
            return .void
        default:
            throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
        }
    }

    func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
        switch member {
        case "readOnlyConfig":
            codec._checkImplicitExecution(Self.self, "readOnlyConfig", #fileID)
            return try codec.encode(readOnlyConfig)
        default:
            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
        }
    }

    func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
        switch member {
        case "readOnlyConfig":
            throw BridgeError.readOnly(property: "readOnlyConfig")
        default:
            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
        }
    }
}

// MARK: - nestedBridge (nested type; namespace from the type's own name)

enum SampleContainer {
    // @JSBridge
    final class NestedBridge: Sendable {
        // @JSMethod
        func ping() -> String { "nested-pong" }
    }
}

extension SampleContainer.NestedBridge: JSBridgeExportable {
    nonisolated static let bridgeDescriptor = BridgeDescriptor(
        namespace: "nestedBridge",
        isRoot: false,
        capabilities: [
            .init(path: "nestedBridge", kind: .namespace, readable: true, writable: false),
            .init(path: "nestedBridge:ping", kind: .function, readable: true, writable: false),
        ],
        execution: [:]
    )

    func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
        switch member {
        case "ping":
            codec._checkImplicitExecution(Self.self, "ping", #fileID)
            return try codec.result(ping())
        default:
            throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
        }
    }

    func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
        throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
    }

    func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
        throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
    }
}
