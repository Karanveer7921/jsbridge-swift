import Foundation
import JSBridge
import Synchronization

@testable import JSBridgeCore

// The sample bridges behind the golden vectors, translated from the Kotlin JVM sample and exported with the bridge
// macros. Together they cover the isolation rules of the generated adapters: non-isolated classes (implicit-execution
// check), a `@MainActor` class, an `actor`, a class written `nonisolated` (`@concurrent nonisolated` entry points), a
// `@JSRunOn(.main)` member of a non-isolated class, and `@JSRunOn(.background)` / `.io` members of a `@MainActor`
// class. The expansion tests of the macro target compare the generated code of these classes with the expected
// adapters.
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
        AccountProfile(userId: id, tags: ["admin", "developer"], status: .active, note: nil)
    }

    @JSMethod
    func processMap(metadata: [String: String]) -> Int32 { Int32(metadata.count) }

    @JSMethod
    func processProfileMap(map: [String: AccountProfile]) -> [AccountProfile] {
        map.keys.sorted().compactMap { map[$0] }
    }

    @JSMethod
    func getProfilesList() -> [AccountProfile] {
        [AccountProfile(userId: "1", tags: ["user"], status: .active, note: nil)]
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
