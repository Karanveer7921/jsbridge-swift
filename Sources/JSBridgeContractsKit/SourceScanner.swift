import SwiftParser
import SwiftSyntax

/// A Swift source file handed to the contracts tool.
public struct ContractSource: Sendable, Hashable {
    /// The path shown in diagnostics; bridges are ordered by it.
    public var path: String
    public var text: String

    public init(path: String, text: String) {
        self.path = path
        self.text = text
    }
}

// MARK: - Scanned declarations

struct ScannedParameter {
    /// The internal parameter name (the name error messages use).
    let name: String
    let type: SwiftTypeReference
    let hasDefault: Bool
}

struct ScannedMethod {
    let jsName: String
    let swiftName: String
    let parameters: [ScannedParameter]
    /// `.void` when the method returns nothing.
    let result: SwiftTypeReference
    let position: SourcePosition
}

struct ScannedProperty {
    let jsName: String
    let swiftName: String
    /// `nil` without a type annotation.
    let type: SwiftTypeReference?
    let writable: Bool
    let position: SourcePosition
}

struct ScannedBridge {
    /// The type's own name.
    let typeName: String
    /// The names of the enclosing types and the type, e.g. `["SampleContainer", "NestedBridge"]`.
    let path: [String]
    /// `class` or `actor`.
    let kind: String
    let isRoot: Bool
    /// The namespace; `nil` for the root bridge or when the name argument is not a literal.
    let namespace: String?
    let methods: [ScannedMethod]
    let properties: [ScannedProperty]
    let position: SourcePosition
    let namespacePosition: SourcePosition

    var qualifiedName: String { path.joined(separator: ".") }
}

struct ScannedField {
    let name: String
    let type: SwiftTypeReference?
    let position: SourcePosition
}

struct ScannedEnumCase {
    let name: String
    /// The raw value literal, if written.
    let rawValue: String?
    let hasAssociatedValues: Bool
}

enum ScannedTypeKind {
    case structure(fields: [ScannedField])
    case classType(fields: [ScannedField])
    case enumeration(rawType: String?, cases: [ScannedEnumCase])
    case alias(SwiftTypeReference)
    case actor
    case protocolType
}

/// A type declared in the scanned sources.
final class ScannedType {
    let path: [String]
    let genericParameters: [String]
    let kind: ScannedTypeKind
    let position: SourcePosition
    /// Inherited type names (last component), including those added by extensions.
    var inherited: [String]
    /// The cases of a nested `CodingKeys` enum: property name → JSON key, in case order.
    var codingKeys: [(name: String, key: String)]?
    var hasCustomEncode = false

    init(
        path: [String],
        genericParameters: [String],
        kind: ScannedTypeKind,
        inherited: [String],
        position: SourcePosition
    ) {
        self.path = path
        self.genericParameters = genericParameters
        self.kind = kind
        self.inherited = inherited
        self.position = position
    }

    var name: String { path.last ?? "" }
    var qualifiedName: String { path.joined(separator: ".") }
}

/// Everything the tool read from the sources.
struct ScannedModule {
    var bridges: [ScannedBridge] = []
    var types: [ScannedType] = []
    var diagnostics: [ContractDiagnostic] = []
}

// MARK: - Scanner

/// Reads bridge types, value types, enums and typealiases from source files.
///
/// Only syntax is available: names are matched textually, and `#if` blocks contribute their first clause.
struct SourceScanner {
    private var module = ScannedModule()
    private var extensions: [(path: [String], inherited: [String], members: MemberBlockItemListSyntax)] = []
    private var converter: SourceLocationConverter
    private var path: String

    private init(path: String, tree: SourceFileSyntax) {
        self.path = path
        self.converter = SourceLocationConverter(fileName: path, tree: tree)
    }

    /// Scans `sources` in path order, so bridges come out ordered by (file path, declaration order).
    static func scan(_ sources: [ContractSource]) -> ScannedModule {
        var module = ScannedModule()
        var extensions: [(path: [String], inherited: [String], members: MemberBlockItemListSyntax)] = []
        for source in sources.sorted(by: { $0.path < $1.path }) {
            let tree = Parser.parse(source: source.text)
            var scanner = SourceScanner(path: source.path, tree: tree)
            scanner.scanStatements(tree.statements, enclosing: [])
            module.bridges += scanner.module.bridges
            module.types += scanner.module.types
            module.diagnostics += scanner.module.diagnostics
            extensions += scanner.extensions
        }
        applyExtensions(extensions, to: module.types)
        return module
    }

    /// Adds the conformances, `CodingKeys` and `encode(to:)` declared in extensions to the extended types.
    private static func applyExtensions(
        _ extensions: [(path: [String], inherited: [String], members: MemberBlockItemListSyntax)],
        to types: [ScannedType]
    ) {
        for (path, inherited, members) in extensions {
            let matches = types.filter { $0.path.count >= path.count && Array($0.path.suffix(path.count)) == path }
            guard matches.count == 1, let type = matches.first else { continue }
            type.inherited += inherited
            for member in members {
                if isEncodeFunction(member.decl) { type.hasCustomEncode = true }
                if let keys = codingKeys(in: member.decl) { type.codingKeys = keys }
            }
        }
    }

    private func position(of node: some SyntaxProtocol) -> SourcePosition {
        let location = node.startLocation(converter: converter)
        return SourcePosition(path: path, line: location.line, column: location.column)
    }

    // MARK: Declarations

    private mutating func scanStatements(_ statements: CodeBlockItemListSyntax, enclosing: [String]) {
        for statement in statements {
            if case .decl(let decl) = statement.item { scanDeclaration(decl, enclosing: enclosing) }
        }
    }

    private mutating func scanMembers(_ members: MemberBlockItemListSyntax, enclosing: [String]) {
        for member in members { scanDeclaration(member.decl, enclosing: enclosing) }
    }

    private mutating func scanDeclaration(_ decl: DeclSyntax, enclosing: [String]) {
        if let ifConfig = decl.as(IfConfigDeclSyntax.self) {
            // Without build settings, only the first clause is read.
            guard let first = ifConfig.clauses.first, let elements = first.elements else { return }
            switch elements {
            case .statements(let statements): scanStatements(statements, enclosing: enclosing)
            case .decls(let members): scanMembers(members, enclosing: enclosing)
            default: break
            }
        } else if let classDecl = decl.as(ClassDeclSyntax.self) {
            let path = enclosing + [classDecl.name.text.withoutBackticks]
            if !scanBridge(classDecl, name: classDecl.name, kind: "class", path: path) {
                addType(
                    path: path,
                    generics: classDecl.genericParameterClause,
                    inheritance: classDecl.inheritanceClause,
                    members: classDecl.memberBlock.members,
                    kind: .classType(fields: storedFields(classDecl.memberBlock.members)),
                    at: classDecl.name
                )
            }
            scanMembers(classDecl.memberBlock.members, enclosing: path)
        } else if let actorDecl = decl.as(ActorDeclSyntax.self) {
            let path = enclosing + [actorDecl.name.text.withoutBackticks]
            if !scanBridge(actorDecl, name: actorDecl.name, kind: "actor", path: path) {
                addType(
                    path: path,
                    generics: actorDecl.genericParameterClause,
                    inheritance: actorDecl.inheritanceClause,
                    members: actorDecl.memberBlock.members,
                    kind: .actor,
                    at: actorDecl.name
                )
            }
            scanMembers(actorDecl.memberBlock.members, enclosing: path)
        } else if let structDecl = decl.as(StructDeclSyntax.self) {
            let path = enclosing + [structDecl.name.text.withoutBackticks]
            addType(
                path: path,
                generics: structDecl.genericParameterClause,
                inheritance: structDecl.inheritanceClause,
                members: structDecl.memberBlock.members,
                kind: .structure(fields: storedFields(structDecl.memberBlock.members)),
                at: structDecl.name
            )
            scanMembers(structDecl.memberBlock.members, enclosing: path)
        } else if let enumDecl = decl.as(EnumDeclSyntax.self) {
            let path = enclosing + [enumDecl.name.text.withoutBackticks]
            let inherited = inheritedNames(enumDecl.inheritanceClause)
            let rawType = inherited.first.flatMap { Self.rawValueTypes.contains($0) ? $0 : nil }
            addType(
                path: path,
                generics: enumDecl.genericParameterClause,
                inheritance: enumDecl.inheritanceClause,
                members: enumDecl.memberBlock.members,
                kind: .enumeration(rawType: rawType, cases: Self.enumCases(enumDecl.memberBlock.members)),
                at: enumDecl.name
            )
            scanMembers(enumDecl.memberBlock.members, enclosing: path)
        } else if let protocolDecl = decl.as(ProtocolDeclSyntax.self) {
            addType(
                path: enclosing + [protocolDecl.name.text.withoutBackticks],
                generics: nil,
                inheritance: protocolDecl.inheritanceClause,
                members: protocolDecl.memberBlock.members,
                kind: .protocolType,
                at: protocolDecl.name
            )
        } else if let alias = decl.as(TypeAliasDeclSyntax.self) {
            addType(
                path: enclosing + [alias.name.text.withoutBackticks],
                generics: alias.genericParameterClause,
                inheritance: nil,
                members: nil,
                kind: .alias(SwiftTypeReference(alias.initializer.value)),
                at: alias.name
            )
        } else if let extensionDecl = decl.as(ExtensionDeclSyntax.self) {
            guard case .named(let components, _) = SwiftTypeReference(extensionDecl.extendedType) else { return }
            extensions.append(
                (components, inheritedNames(extensionDecl.inheritanceClause), extensionDecl.memberBlock.members))
            scanMembers(extensionDecl.memberBlock.members, enclosing: components)
        }
    }

    private static let rawValueTypes: Set<String> = [
        "String", "Character", "Int", "Int8", "Int16", "Int32", "Int64", "UInt", "UInt8", "UInt16", "UInt32", "UInt64",
        "Double", "Float",
    ]

    private mutating func addType(
        path: [String],
        generics: GenericParameterClauseSyntax?,
        inheritance: InheritanceClauseSyntax?,
        members: MemberBlockItemListSyntax?,
        kind: ScannedTypeKind,
        at name: TokenSyntax
    ) {
        let type = ScannedType(
            path: path,
            genericParameters: generics?.parameters.map { $0.name.text.withoutBackticks } ?? [],
            kind: kind,
            inherited: inheritedNames(inheritance),
            position: position(of: name)
        )
        for member in members ?? [] {
            if Self.isEncodeFunction(member.decl) { type.hasCustomEncode = true }
            if let keys = Self.codingKeys(in: member.decl) { type.codingKeys = keys }
        }
        module.types.append(type)
    }

    private func inheritedNames(_ clause: InheritanceClauseSyntax?) -> [String] {
        clause?.inheritedTypes.compactMap { inherited in
            if case .named(let components, _) = SwiftTypeReference(inherited.type) { return components.last }
            if let composition = inherited.type.as(CompositionTypeSyntax.self) {
                return composition.elements.map { $0.type.trimmedDescription }.joined(separator: "&")
            }
            return nil
        } ?? []
    }

    private static func isEncodeFunction(_ decl: DeclSyntax) -> Bool {
        guard let function = decl.as(FunctionDeclSyntax.self), function.name.text == "encode",
            !function.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) })
        else { return false }
        let parameters = Array(function.signature.parameterClause.parameters)
        return parameters.count == 1 && parameters[0].firstName.text == "to"
    }

    private static func codingKeys(in decl: DeclSyntax) -> [(name: String, key: String)]? {
        guard let enumDecl = decl.as(EnumDeclSyntax.self), enumDecl.name.text == "CodingKeys" else { return nil }
        return enumCases(enumDecl.memberBlock.members).map { ($0.name, $0.rawValue ?? $0.name) }
    }

    private static func enumCases(_ members: MemberBlockItemListSyntax) -> [ScannedEnumCase] {
        members.flatMap { member -> [ScannedEnumCase] in
            guard let caseDecl = member.decl.as(EnumCaseDeclSyntax.self) else { return [] }
            return caseDecl.elements.map { element in
                let raw = element.rawValue?.value
                let rawText =
                    raw?.as(StringLiteralExprSyntax.self)?.representedLiteralValue ?? raw.map { $0.trimmedDescription }
                return ScannedEnumCase(
                    name: element.name.text.withoutBackticks,
                    rawValue: rawText,
                    hasAssociatedValues: element.parameterClause != nil
                )
            }
        }
    }

    /// The stored instance properties, in declaration order.
    private func storedFields(_ members: MemberBlockItemListSyntax) -> [ScannedField] {
        var fields: [ScannedField] = []
        for member in members {
            guard let variable = member.decl.as(VariableDeclSyntax.self) else { continue }
            let excluded: Set<Keyword> = [.static, .class, .lazy]
            if variable.modifiers.contains(where: {
                if case .keyword(let keyword) = $0.name.tokenKind { return excluded.contains(keyword) }
                return false
            }) {
                continue
            }
            let bindings = Array(variable.bindings)
            for (index, binding) in bindings.enumerated() {
                guard let pattern = binding.pattern.as(IdentifierPatternSyntax.self), !Self.isComputed(binding) else {
                    continue
                }
                // `let a, b: Int` writes the type once, on the last binding.
                var type = binding.typeAnnotation?.type
                if type == nil, binding.initializer == nil {
                    type = bindings[(index + 1)...].lazy.compactMap { $0.typeAnnotation?.type }.first
                }
                fields.append(
                    ScannedField(
                        name: pattern.identifier.text.withoutBackticks,
                        type: type.map(SwiftTypeReference.init),
                        position: position(of: pattern.identifier)
                    )
                )
            }
        }
        return fields
    }

    private static func isComputed(_ binding: PatternBindingSyntax) -> Bool {
        switch binding.accessorBlock?.accessors {
        case .getter: return true
        case .accessors(let accessors):
            let observers: Set<TokenKind> = [.keyword(.willSet), .keyword(.didSet)]
            return accessors.contains { !observers.contains($0.accessorSpecifier.tokenKind) }
        case nil: return false
        }
    }

    // MARK: Bridges

    /// Reads a `@JSBridge` / `@JSRootBridge` type; returns `false` when `decl` is not one.
    private mutating func scanBridge(
        _ decl: some DeclGroupSyntax,
        name: TokenSyntax,
        kind: String,
        path: [String]
    ) -> Bool {
        let bridgeAttribute = decl.attributes.attribute(named: "JSBridge")
        let rootAttribute = decl.attributes.attribute(named: "JSRootBridge")
        guard let attribute = bridgeAttribute ?? rootAttribute else { return false }
        // Both attributes: the macro reports it and generates nothing.
        guard bridgeAttribute == nil || rootAttribute == nil else { return true }
        let typeName = name.text.withoutBackticks
        let isRoot = rootAttribute != nil

        var namespace: String?
        var namespacePosition = position(of: name)
        if !isRoot {
            switch literalName(of: attribute, attributeName: "@JSBridge") {
            case .absent: namespace = BridgeNameRules.derivedNamespace(typeName: typeName)
            case .literal(let value, let node):
                namespace = value
                namespacePosition = position(of: node)
            case .invalid: break
            }
        }

        var methods: [ScannedMethod] = []
        var properties: [ScannedProperty] = []
        for member in decl.memberBlock.members {
            guard let attributes = member.decl.asProtocol(WithAttributesSyntax.self)?.attributes else { continue }
            if let marker = attributes.attribute(named: "JSMethod"),
                let function = member.decl.as(FunctionDeclSyntax.self)
            {
                if let method = scanMethod(function, attribute: marker) { methods.append(method) }
            } else if let marker = attributes.attribute(named: "JSProperty"),
                let variable = member.decl.as(VariableDeclSyntax.self)
            {
                if let property = scanProperty(variable, attribute: marker) { properties.append(property) }
            }
        }
        module.bridges.append(
            ScannedBridge(
                typeName: typeName,
                path: path,
                kind: kind,
                isRoot: isRoot,
                namespace: namespace,
                methods: methods,
                properties: properties,
                position: position(of: name),
                namespacePosition: namespacePosition
            )
        )
        return true
    }

    private mutating func scanMethod(_ function: FunctionDeclSyntax, attribute: AttributeSyntax) -> ScannedMethod? {
        let swiftName = function.name.text.withoutBackticks
        let jsName: String
        var namePosition = position(of: function.name)
        switch literalName(of: attribute, attributeName: "@JSMethod") {
        case .absent: jsName = swiftName
        case .literal(let value, let node):
            jsName = value
            namePosition = position(of: node)
        case .invalid: return nil
        }
        let parameters = function.signature.parameterClause.parameters.map { parameter in
            ScannedParameter(
                name: (parameter.secondName ?? parameter.firstName).text.withoutBackticks,
                type: SwiftTypeReference(parameter.type),
                hasDefault: parameter.defaultValue != nil
            )
        }
        return ScannedMethod(
            jsName: jsName,
            swiftName: swiftName,
            parameters: parameters,
            result: function.signature.returnClause.map { SwiftTypeReference($0.type) } ?? .void,
            position: namePosition
        )
    }

    private mutating func scanProperty(_ variable: VariableDeclSyntax, attribute: AttributeSyntax) -> ScannedProperty? {
        guard variable.bindings.count == 1, let binding = variable.bindings.first,
            let pattern = binding.pattern.as(IdentifierPatternSyntax.self)
        else { return nil }
        let swiftName = pattern.identifier.text.withoutBackticks
        let jsName: String
        var namePosition = position(of: pattern.identifier)
        switch literalName(of: attribute, attributeName: "@JSProperty") {
        case .absent: jsName = swiftName
        case .literal(let value, let node):
            jsName = value
            namePosition = position(of: node)
        case .invalid: return nil
        }
        var writable = false
        if case .argumentList(let list) = attribute.arguments,
            let argument = list.first(where: { $0.label?.text == "writable" }),
            let literal = argument.expression.as(BooleanLiteralExprSyntax.self)
        {
            writable = literal.literal.tokenKind == .keyword(.true)
        }
        return ScannedProperty(
            jsName: jsName,
            swiftName: swiftName,
            type: binding.typeAnnotation.map { SwiftTypeReference($0.type) },
            writable: writable,
            position: namePosition
        )
    }

    private enum LiteralName {
        case absent
        case literal(String, Syntax)
        case invalid
    }

    /// The explicit name argument of a bridge attribute; reports a name that is not a string literal.
    private mutating func literalName(of attribute: AttributeSyntax, attributeName: String) -> LiteralName {
        guard case .argumentList(let list) = attribute.arguments, let first = list.first, first.label == nil else {
            return .absent
        }
        if first.expression.is(NilLiteralExprSyntax.self) { return .absent }
        if let literal = first.expression.as(StringLiteralExprSyntax.self), let value = literal.representedLiteralValue
        {
            return .literal(value, Syntax(literal))
        }
        module.diagnostics.append(
            ContractDiagnostic(
                .error,
                BridgeNameRules.nonLiteralNameMessage(attribute: attributeName),
                at: position(of: first.expression)
            )
        )
        return .invalid
    }
}

extension AttributeListSyntax {
    /// The first attribute named `name`, ignoring a module qualifier (`JSBridge.JSMethod`).
    fileprivate func attribute(named name: String) -> AttributeSyntax? {
        for element in self {
            guard case .attribute(let attribute) = element else { continue }
            let full = attribute.attributeName.trimmedDescription
            if (full.split(separator: ".").last.map(String.init) ?? full) == name { return attribute }
        }
        return nil
    }
}
