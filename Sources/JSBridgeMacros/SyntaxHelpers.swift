import SwiftSyntax

extension AttributeSyntax {
    /// The attribute name without a module qualifier (`JSBridge.JSMethod` → `JSMethod`).
    var simpleName: String {
        let full = attributeName.trimmedDescription
        return full.split(separator: ".").last.map(String.init) ?? full
    }

    /// The unlabelled first argument, if any.
    var firstUnlabeledArgument: LabeledExprSyntax? {
        guard case .argumentList(let list) = arguments, let first = list.first, first.label == nil else { return nil }
        return first
    }

    /// The argument with `label`, if any.
    func argument(labeled label: String) -> LabeledExprSyntax? {
        guard case .argumentList(let list) = arguments else { return nil }
        return list.first { $0.label?.text == label }
    }
}

extension AttributeListSyntax {
    /// The first attribute named `name` (module qualifier ignored).
    func attribute(named name: String) -> AttributeSyntax? {
        for element in self {
            if case .attribute(let attribute) = element, attribute.simpleName == name { return attribute }
        }
        return nil
    }

    func contains(named name: String) -> Bool { attribute(named: name) != nil }

    /// The global actor named by an attribute such as `@MainActor`, if any.
    ///
    /// The macro sees syntax only, so any attribute whose name ends in `Actor` counts as a global actor.
    var globalActorName: String? {
        for element in self {
            guard case .attribute(let attribute) = element, attribute.arguments == nil else { continue }
            let name = attribute.simpleName
            if name.hasSuffix("Actor") { return name }
        }
        return nil
    }

    /// This list without `attribute`, keeping the surrounding layout.
    func removing(_ attribute: AttributeSyntax) -> AttributeListSyntax {
        var elements = Array(self)
        let index = elements.firstIndex { element in
            if case .attribute(let candidate) = element { return candidate.id == attribute.id }
            return false
        }
        guard let index else { return self }
        let removed = elements.remove(at: index)
        if index < elements.count {
            elements[index] = elements[index].with(\.leadingTrivia, removed.leadingTrivia)
        } else if index > 0 {
            elements[index - 1] = elements[index - 1].with(\.trailingTrivia, removed.trailingTrivia)
        }
        return AttributeListSyntax(elements)
    }
}

extension DeclModifierListSyntax {
    func contains(_ keyword: Keyword) -> Bool {
        contains { $0.name.tokenKind == .keyword(keyword) }
    }

    /// `private` or `fileprivate` without a `(set)` detail.
    var isPrivate: Bool {
        contains { modifier in
            (modifier.name.tokenKind == .keyword(.private) || modifier.name.tokenKind == .keyword(.fileprivate))
                && modifier.detail == nil
        }
    }

    /// `private(set)` or `fileprivate(set)`, if present.
    var privateSetter: DeclModifierSyntax? {
        first { modifier in
            (modifier.name.tokenKind == .keyword(.private) || modifier.name.tokenKind == .keyword(.fileprivate))
                && modifier.detail?.detail.text == "set"
        }
    }

    var isStatic: Bool { contains(.static) || contains(.class) }

    /// The access modifier for members that witness a public protocol on a type with these modifiers: the type's own
    /// access level, capped at `public` (`open` → `public`, `package` → `package`, internal → `nil`).
    var generatedAccessModifier: String? {
        for modifier in self where modifier.detail == nil {
            switch modifier.name.tokenKind {
            case .keyword(.open), .keyword(.public): return "public"
            case .keyword(.package): return "package"
            default: continue
            }
        }
        return nil
    }

    /// This list with `nonisolated` added at the end.
    func addingNonisolated() -> DeclModifierListSyntax {
        DeclModifierListSyntax(Array(self) + [DeclModifierSyntax(name: .keyword(.nonisolated), trailingTrivia: .space)])
    }
}

extension FunctionDeclSyntax {
    /// This declaration written `nonisolated`.
    func addingNonisolated() -> FunctionDeclSyntax {
        guard modifiers.isEmpty else { return with(\.modifiers, modifiers.addingNonisolated()) }
        let modifier = DeclModifierSyntax(
            leadingTrivia: funcKeyword.leadingTrivia,
            name: .keyword(.nonisolated),
            trailingTrivia: .space
        )
        return with(\.modifiers, [modifier]).with(\.funcKeyword, funcKeyword.with(\.leadingTrivia, []))
    }
}

extension VariableDeclSyntax {
    /// This declaration written `nonisolated`.
    func addingNonisolated() -> VariableDeclSyntax {
        guard modifiers.isEmpty else { return with(\.modifiers, modifiers.addingNonisolated()) }
        let modifier = DeclModifierSyntax(
            leadingTrivia: bindingSpecifier.leadingTrivia,
            name: .keyword(.nonisolated),
            trailingTrivia: .space
        )
        return with(\.modifiers, [modifier]).with(\.bindingSpecifier, bindingSpecifier.with(\.leadingTrivia, []))
    }
}

extension TypeSyntax {
    /// Whether the type is a function type, possibly parenthesised, optional or attributed.
    var isFunctionType: Bool {
        if self.is(FunctionTypeSyntax.self) { return true }
        if let attributed = self.as(AttributedTypeSyntax.self) { return attributed.baseType.isFunctionType }
        if let optional = self.as(OptionalTypeSyntax.self) { return optional.wrappedType.isFunctionType }
        if let unwrapped = self.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
            return unwrapped.wrappedType.isFunctionType
        }
        if let tuple = self.as(TupleTypeSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first {
            return only.type.isFunctionType
        }
        return false
    }

    /// Whether the type is written as an optional: `T?` or `Optional<T>`.
    var isOptional: Bool {
        if self.is(OptionalTypeSyntax.self) { return true }
        if let identifier = self.as(IdentifierTypeSyntax.self) {
            return identifier.name.text == "Optional" && identifier.genericArgumentClause != nil
        }
        if let member = self.as(MemberTypeSyntax.self) {
            return member.baseType.trimmedDescription == "Swift" && member.name.text == "Optional"
                && member.genericArgumentClause != nil
        }
        return false
    }

    /// The type as written, parenthesised where `.self` could not follow it directly.
    var metatypeBaseText: String {
        let text = trimmedDescription
        if self.is(SomeOrAnyTypeSyntax.self) || self.is(CompositionTypeSyntax.self) { return "(\(text))" }
        return text
    }
}

extension String {
    /// The identifier without surrounding backticks.
    var withoutBackticks: String {
        guard count >= 2, hasPrefix("`"), hasSuffix("`") else { return self }
        return String(dropFirst().dropLast())
    }

    /// `UserBridge` → `userBridge`.
    var lowercasingFirst: String {
        guard let first else { return self }
        return first.lowercased() + dropFirst()
    }

    /// The text as a Swift string literal.
    var swiftLiteral: String {
        var escaped = ""
        for character in self {
            switch character {
            case "\\": escaped += "\\\\"
            case "\"": escaped += "\\\""
            case "\n": escaped += "\\n"
            case "\r": escaped += "\\r"
            case "\t": escaped += "\\t"
            default: escaped.append(character)
            }
        }
        return "\"\(escaped)\""
    }
}
