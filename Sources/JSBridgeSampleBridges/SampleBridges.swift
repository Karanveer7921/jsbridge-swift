import Foundation
import JSBridge
import Synchronization

// The sample bridges of the Kotlin JVM conformance server, translated to Swift and exported with the bridge
// macros. The core tests replay the captured Kotlin replies against them, and the Swift conformance server
// registers them so both hosts can be compared request by request.
//
// Together they cover the isolation rules of the generated adapters: non-isolated classes (implicit-execution
// check), a `@MainActor` class, an `actor`, a class written `nonisolated` (`@concurrent nonisolated` entry points), a
// `@JSRunOn(.main)` member of a non-isolated class, and `@JSRunOn(.background)` / `.io` members of a `@MainActor`
// class. The expansion tests of the macro target compare the generated code of these shapes with the expected
// adapters.
//
// Strings match the JVM sample's output so replies compare exactly. Where the Kotlin sample iterates a map, the
// Swift member takes the map as a `JSONObject` and keeps the page's key order, as the Kotlin `LinkedHashMap` does.
//
// The bridge classes stay internal: the generated adapter members are internal, so a `package` or `public` bridge
// type could not conform. Other modules reach them through `SampleBridges`.

/// Builds the sample bridges (on the main actor, where the `@MainActor` bridges are created) and registers them
/// in the JVM sample's order.
@MainActor package enum SampleBridges {
    /// The platform text of the JVM sample, returned by `platform()`.
    package static let jvmPlatformDescription = "JVM Sample Engine (NodeJS / Desktop Interop)"

    package static func makeRuntime(configuration: BridgeConfiguration = .default) throws -> BridgeRuntime {
        let runtime = BridgeRuntime(configuration: configuration)
        try register(on: runtime)
        return runtime
    }

    package static func register(on runtime: BridgeRuntime) throws {
        try runtime.register(RootBridge(platformDescription: jvmPlatformDescription))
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

    /// A new root bridge (`platform`, `echo`), for registration tests.
    package nonisolated static func rootBridge(platformDescription: String) -> any JSBridgeExportable & Sendable {
        RootBridge(platformDescription: platformDescription)
    }

    /// A new `user` bridge (a `@MainActor` class), for registration tests.
    package static func userBridge(platformName: String) -> any JSBridgeExportable & Sendable {
        UserBridge(platformName: platformName)
    }
}

// MARK: - Root

@JSRootBridge
final class RootBridge: Sendable {
    let platformDescription: String

    init(platformDescription: String) {
        self.platformDescription = platformDescription
    }

    @JSMethod
    func platform() -> String { platformDescription }

    @JSMethod
    func echo(message: String) -> String { "Echo: \(message)" }
}

// MARK: - user (@MainActor class)

@JSBridge("user")
@MainActor final class UserBridge {
    let platformName: String

    init(platformName: String) {
        self.platformName = platformName
    }

    @JSMethod
    func greet(name: String) -> String { "Hello, \(name) from \(platformName)!" }

    @JSProperty
    let userId: String = "user_102938"
}

// MARK: - storageUtils (actor)

@JSBridge  // namespace from the type name
actor StorageUtils {
    private var values: [String: String] = [:]

    @JSMethod
    func getValue(key: String) -> String? { values[key] }

    @JSMethod
    func setValue(key: String, value: String) { values[key] = value }

    @JSMethod
    func clear() { values.removeAll() }

    @JSProperty  // mutable, but not writable: read-only on the wire
    var theme: String = "dark"
}

// MARK: - objectBridge (non-isolated class guarding its state with a Mutex)

@JSBridge
final class ObjectBridge: Sendable {
    private let storedUser = Mutex(User(name: "Karan", age: 25))

    @JSMethod
    func getUser() -> User { storedUser.withLock { $0 } }

    @JSMethod
    func setUser(user: User) { storedUser.withLock { $0 = user } }
}

// MARK: - defaultBridge (namespace derived from the class name)

@JSBridge
final class DefaultBridge: Sendable {
    @JSMethod
    func ping() -> String { "pong" }
}

// MARK: - customApi (@MainActor class, explicit member name)

@JSBridge("customApi")
@MainActor final class CustomApiBridge {
    @JSMethod("doMagic")
    func executeMagic(prefix: String, value: Int32) -> String { "\(prefix)-\(value)" }

    @JSProperty  // mutable, but not writable: read-only on the wire
    var activeState: Bool = true
}

// MARK: - dataBridge (class written `nonisolated`)

@JSBridge
nonisolated final class DataBridge: Sendable {
    @JSMethod
    func getProfile(id: String) -> AccountProfile {
        AccountProfile(userId: id, tags: ["admin", "developer"], status: .ACTIVE)
    }

    @JSMethod
    func processMap(metadata: [String: String]) -> Int32 { Int32(metadata.count) }

    /// The profiles in the order of the page's object (Kotlin: `map.values.toList()`).
    @JSMethod
    func processProfileMap(map: JSONObject) throws -> [AccountProfile] {
        try OrderedMapArgument.decode(map, as: [String: AccountProfile].self, name: "map", index: 0).map(\.value)
    }

    @JSMethod
    func getProfilesList() -> [AccountProfile] {
        [AccountProfile(userId: "1", tags: ["user"], status: .ACTIVE)]
    }

    @JSMethod
    func getTimestamp() -> Date { Date(timeIntervalSince1970: 1_787_389_200) }  // 2026-08-22T09:00:00Z

    @JSMethod
    func echoAny(value: JSONValue) -> JSONValue { value }
}

// MARK: - errorBridge (non-isolated class, `@JSRunOn(.main)` member)

struct SampleFailure: LocalizedError {
    let errorDescription: String?
}

@JSBridge
final class ErrorBridge: Sendable {
    @JSMethod @JSRunOn(.main)
    func triggerFailure() throws {
        throw SampleFailure(errorDescription: "Intentional native failure triggered")
    }

    @JSProperty
    let readOnlyConfig: String = "v1.0-secure"
}

// MARK: - nestedBridge (nested type; namespace from the type's own name)

enum SampleContainer {
    @JSBridge
    final class NestedBridge: Sendable {
        @JSMethod
        func ping() -> String { "nested-pong" }
    }
}
