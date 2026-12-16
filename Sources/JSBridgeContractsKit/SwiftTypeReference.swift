import SwiftSyntax

/// A Swift type as written in a declaration, with the standard library's collection spellings normalised.
///
/// The contracts tool works on syntax only, so a reference holds names, not resolved declarations.
indirect enum SwiftTypeReference: Hashable, Sendable {
    /// A named type, e.g. `["Foundation", "Date"]` or `["Page"]` with the arguments `[User]`.
    case named([String], arguments: [SwiftTypeReference])
    /// `T?`, `T!` or `Optional<T>`.
    case optional(SwiftTypeReference)
    /// `[T]`, `Array<T>`, `ContiguousArray<T>`, `ArraySlice<T>` or `Set<T>`.
    case array(SwiftTypeReference)
    /// `[K: V]` or `Dictionary<K, V>`.
    case dictionary(key: SwiftTypeReference, value: SwiftTypeReference)
    /// A tuple of zero (`()`, `Void`) or several elements.
    case tuple([SwiftTypeReference])
    /// A function type.
    case function
    /// `any P`, `some P` or `P & Q`.
    case existential(String)
    /// Anything else (metatypes, packs, ...), with its text.
    case unsupported(String)

    static let void = SwiftTypeReference.tuple([])

    init(_ syntax: TypeSyntax) {
        if let identifier = syntax.as(IdentifierTypeSyntax.self) {
            self = Self.named(
                [identifier.name.text.withoutBackticks],
                arguments: identifier.genericArgumentClause.map(Self.arguments) ?? []
            )
        } else if let member = syntax.as(MemberTypeSyntax.self) {
            var components = [member.name.text.withoutBackticks]
            var base = member.baseType
            while let inner = base.as(MemberTypeSyntax.self) {
                components.insert(inner.name.text.withoutBackticks, at: 0)
                base = inner.baseType
            }
            if let root = base.as(IdentifierTypeSyntax.self) {
                components.insert(root.name.text.withoutBackticks, at: 0)
            }
            self = Self.named(components, arguments: member.genericArgumentClause.map(Self.arguments) ?? [])
        } else if let array = syntax.as(ArrayTypeSyntax.self) {
            self = .array(Self(array.element))
        } else if let dictionary = syntax.as(DictionaryTypeSyntax.self) {
            self = .dictionary(key: Self(dictionary.key), value: Self(dictionary.value))
        } else if let optional = syntax.as(OptionalTypeSyntax.self) {
            self = .optional(Self(optional.wrappedType))
        } else if let unwrapped = syntax.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
            self = .optional(Self(unwrapped.wrappedType))
        } else if let tuple = syntax.as(TupleTypeSyntax.self) {
            let elements = Array(tuple.elements)
            if elements.count == 1, let only = elements.first, only.firstName == nil, only.ellipsis == nil {
                self = Self(only.type)  // parentheses
            } else {
                self = .tuple(elements.map { Self($0.type) })
            }
        } else if let attributed = syntax.as(AttributedTypeSyntax.self) {
            self = Self(attributed.baseType)
        } else if syntax.is(FunctionTypeSyntax.self) {
            self = .function
        } else if syntax.is(SomeOrAnyTypeSyntax.self) || syntax.is(CompositionTypeSyntax.self) {
            self = .existential(syntax.trimmedDescription)
        } else {
            self = .unsupported(syntax.trimmedDescription)
        }
        self = normalized
    }

    private static func arguments(_ clause: GenericArgumentClauseSyntax) -> [SwiftTypeReference] {
        clause.arguments.compactMap { argument in
            // `argument` is a type, or (with value generics) an expression, depending on the swift-syntax version.
            Syntax(argument.argument).as(TypeSyntax.self).map(SwiftTypeReference.init)
        }
    }

    /// The standard library's spellings of optionals, collections and `Void` as structural cases, and the bridge
    /// library's insertion-ordered dictionary as a dictionary (its JSON is an object, like `[K: V]`).
    private var normalized: SwiftTypeReference {
        guard case .named(let components, let arguments) = self else { return self }
        if components.last == "BridgeOrderedDictionary", arguments.count == 2,
            components.count == 1 || (components.count == 2 && ["JSBridge", "JSBridgeCore"].contains(components[0]))
        {
            return .dictionary(key: arguments[0], value: arguments[1])
        }
        let isStandard = components.count == 1 || (components.count == 2 && components[0] == "Swift")
        guard isStandard, let name = components.last else { return self }
        switch (name, arguments.count) {
        case ("Optional", 1): return .optional(arguments[0])
        case ("Array", 1), ("ContiguousArray", 1), ("ArraySlice", 1), ("Set", 1): return .array(arguments[0])
        case ("Dictionary", 2): return .dictionary(key: arguments[0], value: arguments[1])
        case ("Void", 0): return .void
        default: return self
        }
    }

    /// The type as Swift text, for messages.
    var text: String {
        switch self {
        case .named(let components, let arguments):
            let name = components.joined(separator: ".")
            return arguments.isEmpty ? name : "\(name)<\(arguments.map(\.text).joined(separator: ", "))>"
        case .optional(let wrapped): return "\(wrapped.text)?"
        case .array(let element): return "[\(element.text)]"
        case .dictionary(let key, let value): return "[\(key.text): \(value.text)]"
        case .tuple(let elements): return "(\(elements.map(\.text).joined(separator: ", ")))"
        case .function: return "function"
        case .existential(let text), .unsupported(let text): return text
        }
    }

    /// Whether the type is `Optional` at the outermost level.
    var isOptional: Bool {
        if case .optional = self { return true }
        return false
    }

    /// Replaces the named single-component references in `substitutions` (generic parameters).
    func substituting(_ substitutions: [String: SwiftTypeReference]) -> SwiftTypeReference {
        guard !substitutions.isEmpty else { return self }
        switch self {
        case .named(let components, let arguments):
            if components.count == 1, arguments.isEmpty, let replacement = substitutions[components[0]] {
                return replacement
            }
            return .named(components, arguments: arguments.map { $0.substituting(substitutions) })
        case .optional(let wrapped): return .optional(wrapped.substituting(substitutions))
        case .array(let element): return .array(element.substituting(substitutions))
        case .dictionary(let key, let value):
            return .dictionary(key: key.substituting(substitutions), value: value.substituting(substitutions))
        case .tuple(let elements): return .tuple(elements.map { $0.substituting(substitutions) })
        case .function, .existential, .unsupported: return self
        }
    }
}

extension String {
    /// The identifier without surrounding backticks.
    var withoutBackticks: String {
        guard count >= 2, hasPrefix("`"), hasSuffix("`") else { return self }
        return String(dropFirst().dropLast())
    }
}
