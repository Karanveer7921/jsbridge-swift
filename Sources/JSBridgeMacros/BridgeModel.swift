/// Where a member is told to run with `@JSRunOn`.
enum Execution: String {
    case main
    case background
    case io
}

/// The isolation written on the bridge type.
enum TypeIsolation: Equatable {
    /// Nothing written: the module's default actor isolation applies, which the macro cannot see.
    case unannotated
    /// A global actor attribute such as `@MainActor`.
    case globalActor(String)
    /// The `nonisolated` modifier.
    case nonisolated
    /// The type is an `actor`.
    case actor

    var isMainActor: Bool { self == .globalActor("MainActor") }
}

/// The isolation written on a member.
enum MemberIsolation: Equatable {
    case unannotated
    case globalActor(String)
    /// `nonisolated` (any form) or `@concurrent`.
    case nonisolated

    var isMainActor: Bool { self == .globalActor("MainActor") }
}

/// How the generated code calls a member.
enum CallShape: Equatable {
    /// A plain call in the entry point's own isolation.
    case direct
    /// Inside `MainActor.run`.
    case mainActor
    /// Inside an immediately invoked `@concurrent` closure, optionally under the I/O executor preference.
    case concurrent(io: Bool)
}

struct ParameterModel {
    /// The argument label, or `nil` for `_`.
    let label: String?
    /// The parameter name used in error messages.
    let name: String
    /// The type as written, ready to be followed by `.self`.
    let typeText: String
    let hasDefault: Bool
    let isOptional: Bool
}

struct MethodModel {
    let jsName: String
    /// The base name as written (may include backticks).
    let swiftName: String
    let parameters: [ParameterModel]
    let isAsync: Bool
    let isThrows: Bool
    let returnsVoid: Bool
    let execution: Execution?
    let shape: CallShape
    let needsAwait: Bool
    let isImplicit: Bool
}

struct PropertyModel {
    let jsName: String
    let swiftName: String
    let typeText: String
    let writable: Bool
    let execution: Execution?
    /// How the getter is read.
    let shape: CallShape
    /// How the setter is assigned (a `@MainActor` property of another type is assigned in `MainActor.run`).
    let setShape: CallShape
    let needsAwait: Bool
    let isImplicit: Bool
}

struct BridgeModel {
    let isRoot: Bool
    /// The namespace; empty for the root bridge.
    let namespace: String
    let isolation: TypeIsolation
    /// The access modifier written on the generated members: `public` for `open` and `public` types, `package` for
    /// `package` types, `nil` for internal types (nothing written). Private types are rejected before this point.
    let accessModifier: String?
    let methods: [MethodModel]
    let properties: [PropertyModel]
}
