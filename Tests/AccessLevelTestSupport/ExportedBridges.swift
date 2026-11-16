import JSBridge
import Synchronization

// Bridge types declared in a library module and used from another one (`JSBridgeAccessLevelTests`). They only compile
// if the generated adapter members carry the type's access level: a `public` or `package` type conforming to the
// public `JSBridgeExportable` protocol needs witnesses at least as visible as the type.

/// A public bridge with a method, an argument and a writable property.
@JSBridge("greeter")
public final class PublicGreeter: Sendable {
    private let storedSalutation = Mutex("Hello")

    public init() {}

    @JSMethod
    public func greet(name: String = "World") -> String { "\(storedSalutation.withLock { $0 }), \(name)" }

    @JSProperty(writable: true)
    public var salutation: String {
        get { storedSalutation.withLock { $0 } }
        set { storedSalutation.withLock { $0 = newValue } }
    }
}

/// A public `@MainActor` root bridge.
@JSRootBridge
@MainActor public final class PublicRoot {
    public init() {}

    @JSMethod func platform() -> String { "ios" }
}

/// A public actor.
@JSBridge
public actor PublicCounter {
    private var count = 0

    public init() {}

    @JSMethod func increment() -> Int {
        count += 1
        return count
    }
}

/// A public type written `nonisolated` (entry points are `@concurrent`).
@JSBridge
public nonisolated final class PublicWorker: Sendable {
    public init() {}

    @JSMethod func work() -> String { "done" }
}

/// An open class: the generated members are public.
@JSBridge
open class OpenEcho: @unchecked Sendable {
    public init() {}

    @JSMethod open func echo(message: String) -> String { message }
}

/// A package bridge, visible to the other modules of this package only.
@JSBridge
package final class PackageClock: Sendable {
    package init() {}

    @JSMethod func now() -> Int { 42 }

    @JSProperty let zone: String = "UTC"
}
