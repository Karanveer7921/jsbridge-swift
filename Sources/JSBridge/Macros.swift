/// Exports a class or actor to JavaScript as `bridge.<namespace>.*`.
///
/// The macro adds `extension T: JSBridgeExportable` with the dispatch code for the members marked
/// ``JSMethod(_:)`` and ``JSProperty(_:writable:)``. The namespace is `name`, or the type name with its first
/// letter lower-cased.
///
/// ```swift
/// @JSBridge("user")
/// @MainActor final class UserBridge {
///     @JSMethod func greet(name: String = "World") -> String { "Hello, \(name)" }
///     @JSProperty(writable: true) var theme: String = "light"
/// }
/// ```
///
/// Members run where Swift isolation puts them: on the main thread for a `@MainActor` type (including an
/// unannotated class in a module whose default actor isolation is `MainActor`), off the main thread for a
/// non-isolated type, and on the actor itself for an `actor`. ``JSRunOn(_:)`` changes this per member.
///
/// - Parameter name: The JavaScript namespace, as a string literal.
@attached(
    extension,
    conformances: JSBridgeExportable,
    names: named(bridgeDescriptor), named(_bridgeInvoke), named(_bridgeGet), named(_bridgeSet)
)
public macro JSBridge(_ name: String? = nil) = #externalMacro(module: "JSBridgeMacros", type: "JSBridgeMacro")

/// Exports the members of a class or actor at the root of the JavaScript bridge object (`bridge.platform()`).
///
/// One root bridge may be registered per runtime. Root member names must not be `toString`, `toJSON`,
/// `onEvent` or `dispose`, which the JavaScript client uses itself.
@attached(
    extension,
    conformances: JSBridgeExportable,
    names: named(bridgeDescriptor), named(_bridgeInvoke), named(_bridgeGet), named(_bridgeSet)
)
public macro JSRootBridge() = #externalMacro(module: "JSBridgeMacros", type: "JSRootBridgeMacro")

/// Exports an instance method of a ``JSBridge(_:)`` or ``JSRootBridge()`` type as a JavaScript function.
///
/// The JavaScript name is `name`, or the method's base name (`greet(name:)` is `greet`). Parameters decode
/// from the positional arguments in order; trailing parameters with default values may be omitted.
///
/// - Parameter name: The JavaScript name, as a string literal.
@attached(peer)
public macro JSMethod(_ name: String? = nil) = #externalMacro(module: "JSBridgeMacros", type: "MarkerMacro")

/// Exports an instance property of a ``JSBridge(_:)`` or ``JSRootBridge()`` type as a JavaScript property.
///
/// The property needs an explicit type annotation. With `writable: true` it must be a `var` with a setter that
/// is not `private` or `fileprivate`.
///
/// - Parameters:
///   - name: The JavaScript name, as a string literal.
///   - writable: Whether JavaScript may assign the property.
@attached(peer)
public macro JSProperty(_ name: String? = nil, writable: Bool = false) =
    #externalMacro(module: "JSBridgeMacros", type: "MarkerMacro")

/// Chooses where an exported member runs, overriding the isolation it would otherwise run with.
///
/// - `.main` runs a synchronous member on the main thread. For an `async` member, write `@MainActor` instead.
/// - `.background` and `.io` run the member off the main thread, on ``BridgeExecutors/background`` or
///   ``BridgeExecutors/io``. The member must be written `nonisolated` (unless its type is).
///
/// - Parameter execution: Where the member runs: `.main`, `.background` or `.io`.
@attached(peer)
public macro JSRunOn(_ execution: BridgeExecution) = #externalMacro(module: "JSBridgeMacros", type: "MarkerMacro")
