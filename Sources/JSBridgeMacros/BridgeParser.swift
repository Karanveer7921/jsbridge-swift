import SwiftDiagnostics
import SwiftSyntax

/// Reads a bridge declaration into a ``BridgeModel`` and checks every per-type rule.
///
/// All problems are reported, not only the first. The model is `nil` when there is an error, so no adapter is
/// generated for an invalid declaration.
struct BridgeParser {
    private var log = DiagnosticLog()
    private let isRoot: Bool
    private var typeName = ""
    private var kindWord = "class"
    private var namespace = ""
    private var isolation = TypeIsolation.unannotated
    private var methods: [(model: MethodModel, node: TokenSyntax, swiftName: String)] = []
    private var properties: [(model: PropertyModel, node: TokenSyntax, swiftName: String)] = []

    private init(isRoot: Bool) {
        self.isRoot = isRoot
    }

    static func parse(
        attribute: AttributeSyntax,
        declaration: some DeclGroupSyntax,
        isRoot: Bool,
        lexicalContext: [Syntax]
    ) -> (model: BridgeModel?, diagnostics: [Diagnostic]) {
        var parser = BridgeParser(isRoot: isRoot)
        let parsed = parser.parseType(attribute: attribute, declaration: declaration, lexicalContext: lexicalContext)
        guard parsed, !parser.log.hasErrors else { return (nil, parser.log.diagnostics) }
        let model = BridgeModel(
            isRoot: isRoot,
            namespace: parser.namespace,
            isolation: parser.isolation,
            accessModifier: declaration.modifiers.generatedAccessModifier,
            methods: parser.methods.map(\.model),
            properties: parser.properties.map(\.model)
        )
        return (model, parser.log.diagnostics)
    }

    // MARK: - Type

    /// Returns `false` when the declaration cannot be read at all (wrong kind, or both bridge attributes).
    private mutating func parseType(
        attribute: AttributeSyntax,
        declaration: some DeclGroupSyntax,
        lexicalContext: [Syntax]
    ) -> Bool {
        let name: TokenSyntax
        let generics: GenericParameterClauseSyntax?
        if let classDecl = declaration.as(ClassDeclSyntax.self) {
            name = classDecl.name
            generics = classDecl.genericParameterClause
        } else if let actorDecl = declaration.as(ActorDeclSyntax.self) {
            name = actorDecl.name
            generics = actorDecl.genericParameterClause
            kindWord = "actor"
        } else {
            log.error(
                attribute,
                "bridgeOnNonClass",
                "@JSBridge / @JSRootBridge can only be applied to classes or actors. Found on \(describe(declaration))."
            )
            return false
        }
        typeName = name.text.withoutBackticks

        let attributes = declaration.attributes
        if attributes.contains(named: "JSBridge") && attributes.contains(named: "JSRootBridge") {
            // Reported once, by @JSBridge; neither macro generates anything.
            if !isRoot {
                log.error(
                    attribute,
                    "bothBridgeAttributes",
                    "\(kindWord.capitalizingFirst) \(typeName) cannot have both @JSBridge and @JSRootBridge."
                )
            }
            return false
        }

        if let generics {
            log.error(generics, "genericBridge", "Bridge \(kindWord) \(typeName) must not declare type parameters.")
        }
        if declaration.modifiers.isPrivate {
            log.error(
                name,
                "inaccessibleBridge",
                "Bridge \(kindWord) \(typeName) must be internal, package or public so the generated adapter can "
                    + "access it."
            )
        }
        for context in lexicalContext {
            guard let group = context.asProtocol(DeclGroupSyntax.self), group.modifiers.isPrivate else { continue }
            log.error(
                name,
                "inaccessibleEnclosingType",
                "\(describe(group).capitalizingFirst) enclosing bridge \(kindWord) \(typeName) must be internal, "
                    + "package or public so the generated adapter can access it."
            )
        }

        if declaration.is(ActorDeclSyntax.self) {
            isolation = .actor
        } else if declaration.modifiers.contains(.nonisolated) {
            isolation = .nonisolated
        } else if let actorName = attributes.globalActorName {
            isolation = .globalActor(actorName)
        }

        if !isRoot { parseNamespace(attribute: attribute, nameToken: name) }

        for member in declaration.memberBlock.members {
            parseMember(member.decl, inConditionalBlock: false)
        }
        checkDuplicates()
        return true
    }

    private mutating func parseNamespace(attribute: AttributeSyntax, nameToken: TokenSyntax) {
        guard let explicit = stringArgument(of: attribute, macroName: "@JSBridge") else { return }
        namespace = explicit.value ?? typeName.lowercasingFirst
        let node = Syntax(explicit.node ?? Syntax(nameToken))
        let target = "bridge namespace in \(typeName)"
        if !Identifiers.isValid(namespace) {
            log.error(node, "invalidName", Identifiers.invalidMessage(namespace, for: target))
        } else if let place = Identifiers.reservedPlace(namespace, atRoot: true) {
            let suggestion = "\(namespace)Native"
            log.error(
                node,
                "reservedName",
                Identifiers.reservedMessage(
                    namespace,
                    for: target,
                    place: place,
                    suggestion: "@JSBridge(\(suggestion.swiftLiteral))"
                ),
                fixIts: [renameFixIt(attribute, to: suggestion)]
            )
        }
    }

    // MARK: - Members

    private mutating func parseMember(_ decl: DeclSyntax, inConditionalBlock: Bool) {
        if let ifConfig = decl.as(IfConfigDeclSyntax.self) {
            for clause in ifConfig.clauses {
                guard case .decls(let items) = clause.elements else { continue }
                for item in items { parseMember(item.decl, inConditionalBlock: true) }
            }
            return
        }
        guard let attributes = decl.asProtocol(WithAttributesSyntax.self)?.attributes else { return }
        let methodAttribute = attributes.attribute(named: "JSMethod")
        let propertyAttribute = attributes.attribute(named: "JSProperty")
        let runOnAttribute = attributes.attribute(named: "JSRunOn")
        guard let marker = methodAttribute ?? propertyAttribute ?? runOnAttribute else { return }

        if inConditionalBlock {
            log.error(
                marker,
                "memberInConditionalBlock",
                "Bridge members cannot be declared inside '#if'; move the condition into the member's body."
            )
            return
        }
        if methodAttribute != nil, let propertyAttribute {
            log.error(propertyAttribute, "methodAndProperty", "A member cannot have both @JSMethod and @JSProperty.")
            return
        }
        if let methodAttribute {
            parseMethod(decl, attribute: methodAttribute, runOn: runOnAttribute)
        } else if let propertyAttribute {
            parseProperty(decl, attribute: propertyAttribute, runOn: runOnAttribute)
        } else if let runOnAttribute {
            log.warning(
                runOnAttribute,
                "runOnWithoutExport",
                "@JSRunOn has no effect on a member without @JSMethod or @JSProperty."
            )
        }
    }

    private mutating func parseMethod(_ decl: DeclSyntax, attribute: AttributeSyntax, runOn: AttributeSyntax?) {
        guard let function = decl.as(FunctionDeclSyntax.self) else {
            log.error(
                attribute, "methodOnNonFunction", "@JSMethod can only be applied to instance methods\(found(decl)).")
            return
        }
        let swiftName = function.name.text
        let display = swiftName.withoutBackticks
        let subject = "@JSMethod '\(display)' in \(typeName)"

        if function.modifiers.isStatic {
            log.error(
                function.name,
                "staticMember",
                "\(subject) must be an instance method; static and class methods are unsupported."
            )
        }
        if function.modifiers.isPrivate {
            log.error(
                function.name,
                "inaccessibleMember",
                "\(subject) must be internal, package or public so the generated adapter can access it."
            )
        }
        if let generics = function.genericParameterClause {
            log.error(
                generics,
                "genericMethod",
                "\(subject) must not declare type parameters (generic methods are unsupported)."
            )
        }

        var parameters: [ParameterModel] = []
        for parameter in function.signature.parameterClause.parameters {
            if let model = parseParameter(parameter, subject: subject) { parameters.append(model) }
        }

        let returnType = function.signature.returnClause?.type
        if let returnType, returnType.isFunctionType {
            log.error(
                returnType, "functionResult", "\(subject) must not return a function type; callbacks are unsupported.")
        }
        let returnsVoid = returnType.map { ["Void", "()", "Swift.Void"].contains($0.trimmedDescription) } ?? true
        let effects = function.signature.effectSpecifiers
        let isAsync = effects?.asyncSpecifier != nil
        let isThrows = effects?.throwsClause != nil

        let explicitName = stringArgument(of: attribute, macroName: "@JSMethod")
        let jsName = explicitName?.value ?? display
        checkMemberName(
            jsName,
            node: explicitName?.node ?? Syntax(function.name),
            target: "method '\(display)' in \(typeName)",
            attribute: attribute,
            macroName: "@JSMethod"
        )

        let memberIsolation = memberIsolation(function.modifiers, function.attributes)
        let execution = parseExecution(runOn)
        let shape = resolveShape(
            execution: execution,
            runOn: runOn,
            member: memberIsolation,
            isAsync: isAsync,
            display: display,
            attributes: function.attributes,
            nonisolatedFix: .replace(oldNode: Syntax(function), newNode: Syntax(function.addingNonisolated()))
        )
        let model = MethodModel(
            jsName: jsName,
            swiftName: swiftName,
            parameters: parameters,
            isAsync: isAsync,
            isThrows: isThrows,
            returnsVoid: returnsVoid,
            execution: execution,
            shape: shape,
            needsAwait: isAsync || crossesActor(memberIsolation),
            isImplicit: execution == nil && memberIsolation == .unannotated && isolation == .unannotated
        )
        methods.append((model, function.name, display))
    }

    private mutating func parseParameter(_ parameter: FunctionParameterSyntax, subject: String) -> ParameterModel? {
        let name = (parameter.secondName ?? parameter.firstName).text.withoutBackticks
        // Keywords need no backticks as argument labels in a call, except `inout`, `var` and `let`.
        let labelText = parameter.firstName.text.withoutBackticks
        let label =
            parameter.firstName.tokenKind == .wildcard
            ? nil : (["inout", "var", "let"].contains(labelText) ? parameter.firstName.text : labelText)
        var valid = true
        if parameter.ellipsis != nil {
            log.error(
                parameter,
                "variadicParameter",
                "\(subject): variadic parameter '\(name)' is unsupported; use an array parameter instead."
            )
            valid = false
        }
        var type = parameter.type
        if let attributed = type.as(AttributedTypeSyntax.self) {
            if attributed.specifiers.tokens(viewMode: .sourceAccurate).contains(where: {
                $0.tokenKind == .keyword(.inout)
            }) {
                log.error(parameter, "inoutParameter", "\(subject): inout parameter '\(name)' is unsupported.")
                valid = false
            }
            type = attributed.baseType
        }
        if type.isFunctionType {
            log.error(
                parameter,
                "functionParameter",
                "\(subject): parameter '\(name)' has a function type; callbacks are unsupported."
            )
            valid = false
        } else if let opaque = type.as(SomeOrAnyTypeSyntax.self), opaque.someOrAnySpecifier.tokenKind == .keyword(.some)
        {
            log.error(
                parameter,
                "genericMethod",
                "\(subject) must not declare type parameters (generic methods are unsupported)."
            )
            valid = false
        } else if let unwrapped = type.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
            let replacement = OptionalTypeSyntax(
                leadingTrivia: unwrapped.leadingTrivia,
                wrappedType: unwrapped.wrappedType.trimmed,
                trailingTrivia: unwrapped.trailingTrivia
            )
            log.error(
                unwrapped,
                "implicitlyUnwrappedParameter",
                "\(subject): parameter '\(name)' is an implicitly unwrapped optional; declare it "
                    + "'\(unwrapped.wrappedType.trimmedDescription)?' instead.",
                fixIts: [
                    FixIt(
                        message: BridgeFixIt("useOptional", "Use '\(unwrapped.wrappedType.trimmedDescription)?'"),
                        changes: [.replace(oldNode: Syntax(unwrapped), newNode: Syntax(replacement))]
                    )
                ]
            )
            valid = false
        }
        guard valid else { return nil }
        return ParameterModel(
            label: label,
            name: name,
            typeText: type.metatypeBaseText,
            hasDefault: parameter.defaultValue != nil,
            isOptional: type.isOptional
        )
    }

    private mutating func parseProperty(_ decl: DeclSyntax, attribute: AttributeSyntax, runOn: AttributeSyntax?) {
        guard let variable = decl.as(VariableDeclSyntax.self) else {
            log.error(
                attribute,
                "propertyOnNonProperty",
                "@JSProperty can only be applied to instance properties\(found(decl))."
            )
            return
        }
        guard variable.bindings.count == 1, let binding = variable.bindings.first,
            let pattern = binding.pattern.as(IdentifierPatternSyntax.self)
        else {
            log.error(attribute, "multipleBindings", "@JSProperty must be applied to a single named property.")
            return
        }
        let swiftName = pattern.identifier.text
        let display = swiftName.withoutBackticks
        let subject = "@JSProperty '\(display)' in \(typeName)"

        if variable.modifiers.isStatic {
            log.error(
                pattern.identifier,
                "staticMember",
                "\(subject) must be an instance property; static and class properties are unsupported."
            )
        }
        if variable.modifiers.isPrivate {
            log.error(
                pattern.identifier,
                "inaccessibleMember",
                "\(subject) must be internal, package or public so the generated adapter can access it."
            )
        }
        let type = binding.typeAnnotation?.type
        if type == nil {
            log.error(pattern.identifier, "missingTypeAnnotation", "\(subject) needs an explicit type annotation.")
        }

        let writable = parseWritable(attribute)
        var hasSetter = true
        var getterIsAsync = false
        switch binding.accessorBlock?.accessors {
        case .getter:
            hasSetter = false
        case .accessors(let accessors):
            let kinds = accessors.map(\.accessorSpecifier.tokenKind)
            let isComputed = kinds.contains(.keyword(.get)) || kinds.contains(.keyword(._read))
            hasSetter = !isComputed || kinds.contains(.keyword(.set)) || kinds.contains(.keyword(._modify))
            let getter = accessors.first { $0.accessorSpecifier.tokenKind == .keyword(.get) }
            getterIsAsync = getter?.effectSpecifiers?.asyncSpecifier != nil
        case nil:
            break
        }
        let isLet = variable.bindingSpecifier.tokenKind == .keyword(.let)
        if writable {
            if isLet {
                log.error(
                    variable.bindingSpecifier,
                    "writableLet",
                    "@JSProperty on '\(display)' in \(typeName) requests writable access, but the property is "
                        + "declared as 'let'. A writable JavaScript property must be declared as 'var'.",
                    fixIts: [
                        FixIt(
                            message: BridgeFixIt("useVar", "Replace 'let' with 'var'"),
                            changes: [
                                .replace(
                                    oldNode: Syntax(variable.bindingSpecifier),
                                    newNode: Syntax(variable.bindingSpecifier.with(\.tokenKind, .keyword(.var)))
                                )
                            ]
                        )
                    ]
                )
            } else if !hasSetter {
                log.error(
                    pattern.identifier,
                    "writableWithoutSetter",
                    "@JSProperty on '\(display)' in \(typeName) requests writable access, but the property has no "
                        + "setter."
                )
            } else if let setter = variable.modifiers.privateSetter {
                log.error(
                    setter,
                    "privateSetter",
                    "@JSProperty(writable: true) on '\(display)' in \(typeName) requires a setter that is not "
                        + "private or fileprivate."
                )
            }
        }

        let explicitName = stringArgument(of: attribute, macroName: "@JSProperty")
        let jsName = explicitName?.value ?? display
        checkMemberName(
            jsName,
            node: explicitName?.node ?? Syntax(pattern.identifier),
            target: "property '\(display)' in \(typeName)",
            attribute: attribute,
            macroName: "@JSProperty"
        )

        let memberIsolation = memberIsolation(variable.modifiers, variable.attributes)
        let execution = parseExecution(runOn)
        let shape = resolveShape(
            execution: execution,
            runOn: runOn,
            member: memberIsolation,
            isAsync: getterIsAsync,
            display: display,
            attributes: variable.attributes,
            nonisolatedFix: .replace(oldNode: Syntax(variable), newNode: Syntax(variable.addingNonisolated()))
        )
        let model = PropertyModel(
            jsName: jsName,
            swiftName: swiftName,
            typeText: type?.metatypeBaseText ?? "",
            writable: writable,
            execution: execution,
            shape: shape,
            setShape: shape == .direct && memberIsolation.isMainActor && !isolation.isMainActor ? .mainActor : shape,
            needsAwait: getterIsAsync || crossesActor(memberIsolation),
            isImplicit: execution == nil && memberIsolation == .unannotated && isolation == .unannotated
        )
        properties.append((model, pattern.identifier, display))
    }

    private mutating func parseWritable(_ attribute: AttributeSyntax) -> Bool {
        guard let argument = attribute.argument(labeled: "writable") else { return false }
        guard let literal = argument.expression.as(BooleanLiteralExprSyntax.self) else {
            log.error(
                argument.expression,
                "writableNotLiteral",
                "The writable argument of @JSProperty must be written as true or false."
            )
            return false
        }
        return literal.literal.tokenKind == .keyword(.true)
    }

    // MARK: - Names

    /// The explicit name of a bridge attribute: `nil` without a name argument, a `nil` value for `nil`.
    /// Reports a non-literal name.
    private mutating func stringArgument(
        of attribute: AttributeSyntax,
        macroName: String
    ) -> (value: String?, node: Syntax?)? {
        guard let argument = attribute.firstUnlabeledArgument else { return (nil, nil) }
        if argument.expression.is(NilLiteralExprSyntax.self) { return (nil, nil) }
        if let literal = argument.expression.as(StringLiteralExprSyntax.self),
            let value = literal.representedLiteralValue
        {
            return (value, Syntax(literal))
        }
        log.error(argument.expression, "nameNotLiteral", "The name passed to \(macroName) must be a string literal.")
        return nil
    }

    private mutating func checkMemberName(
        _ jsName: String,
        node: Syntax,
        target: String,
        attribute: AttributeSyntax,
        macroName: String
    ) {
        if !Identifiers.isValid(jsName) {
            log.error(node, "invalidName", Identifiers.invalidMessage(jsName, for: target))
        } else if let place = Identifiers.reservedPlace(jsName, atRoot: isRoot) {
            let suggestion = "\(jsName)Native"
            log.error(
                node,
                "reservedName",
                Identifiers.reservedMessage(
                    jsName,
                    for: target,
                    place: place,
                    suggestion: "\(macroName)(\(suggestion.swiftLiteral))"
                ),
                fixIts: [renameFixIt(attribute, to: suggestion)]
            )
        }
    }

    private func renameFixIt(_ attribute: AttributeSyntax, to name: String) -> FixIt {
        let literal = ExprSyntax(StringLiteralExprSyntax(content: name))
        var renamed = attribute
        if case .argumentList(let list) = attribute.arguments, let first = list.first {
            var elements = Array(list)
            if first.label == nil {
                elements[0] = first.with(\.expression, literal)
            } else {
                elements.insert(
                    LabeledExprSyntax(expression: literal, trailingComma: .commaToken(trailingTrivia: .space)), at: 0)
            }
            renamed.arguments = .argumentList(LabeledExprListSyntax(elements))
        } else {
            renamed.attributeName = attribute.attributeName.with(\.trailingTrivia, [])
            renamed.leftParen = .leftParenToken()
            renamed.arguments = .argumentList([LabeledExprSyntax(expression: literal)])
            renamed.rightParen = .rightParenToken(trailingTrivia: attribute.attributeName.trailingTrivia)
        }
        return FixIt(
            message: BridgeFixIt("rename", "Rename to '\(name)'"),
            changes: [.replace(oldNode: Syntax(attribute), newNode: Syntax(renamed))]
        )
    }

    private mutating func checkDuplicates() {
        var methodNames: [String: String] = [:]
        for method in methods {
            if methodNames[method.model.jsName] != nil {
                log.error(
                    method.node,
                    "duplicateMethod",
                    "Duplicate method name or overload '\(method.model.jsName)' found in \(kindWord) \(typeName). "
                        + "Overloads are not supported."
                )
            } else {
                methodNames[method.model.jsName] = method.swiftName
            }
        }
        var propertyNames: Set<String> = []
        for property in properties {
            let jsName = property.model.jsName
            if !propertyNames.insert(jsName).inserted {
                log.error(
                    property.node,
                    "duplicateProperty",
                    "Duplicate property name '\(jsName)' found in \(kindWord) \(typeName)."
                )
            } else if let method = methodNames[jsName] {
                let path = isRoot ? jsName : "\(namespace):\(jsName)"
                log.error(
                    property.node,
                    "duplicatePath",
                    "Duplicate protocol path '\(path)' found in property '\(property.swiftName)' of \(typeName). "
                        + "Collides with method '\(method)' in \(typeName)."
                )
            }
        }
    }

    // MARK: - Execution

    private func memberIsolation(_ modifiers: DeclModifierListSyntax, _ attributes: AttributeListSyntax)
        -> MemberIsolation
    {
        if modifiers.contains(.nonisolated) || attributes.contains(named: "concurrent") { return .nonisolated }
        if let actorName = attributes.globalActorName { return .globalActor(actorName) }
        return .unannotated
    }

    /// Whether calling a member with `member` isolation from the entry point needs `await`.
    private func crossesActor(_ member: MemberIsolation) -> Bool {
        guard case .globalActor(let name) = member else { return false }
        return isolation != .globalActor(name)
    }

    private mutating func parseExecution(_ attribute: AttributeSyntax?) -> Execution? {
        guard let attribute else { return nil }
        if let argument = attribute.firstUnlabeledArgument,
            let access = argument.expression.as(MemberAccessExprSyntax.self),
            access.base == nil || access.base?.trimmedDescription.hasSuffix("BridgeExecution") == true,
            let execution = Execution(rawValue: access.declName.baseName.text)
        {
            return execution
        }
        log.error(attribute, "executionNotLiteral", "@JSRunOn takes .main, .background or .io, written directly.")
        return nil
    }

    private mutating func resolveShape(
        execution: Execution?,
        runOn: AttributeSyntax?,
        member: MemberIsolation,
        isAsync: Bool,
        display: String,
        attributes: AttributeListSyntax,
        nonisolatedFix: FixIt.Change
    ) -> CallShape {
        guard let execution, let runOn else { return .direct }
        let removeFix = FixIt(
            message: BridgeFixIt("removeRunOn", "Remove @JSRunOn(.\(execution.rawValue))"),
            changes: [.replace(oldNode: Syntax(attributes), newNode: Syntax(attributes.removing(runOn)))]
        )
        let addNonisolated = FixIt(
            message: BridgeFixIt("addNonisolated", "Add 'nonisolated'"), changes: [nonisolatedFix])
        switch execution {
        case .main:
            if isAsync {
                let mainActor = AttributeSyntax(
                    leadingTrivia: runOn.leadingTrivia,
                    attributeName: IdentifierTypeSyntax(name: .identifier("MainActor")),
                    trailingTrivia: runOn.trailingTrivia
                )
                log.error(
                    runOn,
                    "mainOnAsync",
                    "@JSRunOn(.main) cannot be applied to async member '\(display)'; declare it @MainActor instead.",
                    fixIts: [
                        FixIt(
                            message: BridgeFixIt("useMainActor", "Replace with @MainActor"),
                            changes: [.replace(oldNode: Syntax(runOn), newNode: Syntax(mainActor))]
                        )
                    ]
                )
                return .direct
            }
            if member.isMainActor {
                log.warning(
                    runOn,
                    "redundantMain",
                    "@JSRunOn(.main) on '\(display)' is redundant: it is already @MainActor.",
                    fixIts: [removeFix]
                )
                return .direct
            }
            if isolation.isMainActor {
                log.warning(
                    runOn,
                    "redundantMain",
                    "@JSRunOn(.main) on '\(display)' is redundant: \(typeName) is @MainActor.",
                    fixIts: [removeFix]
                )
                return .direct
            }
            if case .globalActor(let name) = member {
                log.error(
                    runOn,
                    "mainOnIsolatedMember",
                    "@JSRunOn(.main) cannot move '\(display)' to the main thread: it is isolated to @\(name)."
                )
                return .direct
            }
            switch isolation {
            case .actor, .globalActor:
                if member != .nonisolated {
                    log.error(
                        runOn,
                        "mainOnIsolatedMember",
                        "@JSRunOn(.main) cannot move actor-isolated member '\(display)' to the main thread; write it "
                            + "nonisolated.",
                        fixIts: [addNonisolated]
                    )
                    return .direct
                }
            case .unannotated, .nonisolated:
                break
            }
            return .mainActor
        case .background, .io:
            let spelled = "@JSRunOn(.\(execution.rawValue))"
            if case .globalActor(let name) = member {
                log.error(
                    runOn,
                    "backgroundOnIsolatedMember",
                    "\(spelled) cannot be applied to '\(display)', which is @\(name); remove @\(name) and write it "
                        + "nonisolated."
                )
                return .direct
            }
            if isolation == .nonisolated {
                guard execution == .background else { return .concurrent(io: true) }
                log.warning(
                    runOn,
                    "redundantBackground",
                    "@JSRunOn(.background) on '\(display)' is redundant: \(typeName) is nonisolated, so its members "
                        + "already run off the main thread.",
                    fixIts: [removeFix]
                )
                return .direct
            }
            if member != .nonisolated {
                log.error(
                    runOn,
                    "backgroundRequiresNonisolated",
                    "\(spelled) requires '\(display)' to be nonisolated.",
                    fixIts: [addNonisolated]
                )
                return .direct
            }
            return .concurrent(io: execution == .io)
        }
    }

    // MARK: - Descriptions

    private func describe(_ declaration: some DeclGroupSyntax) -> String {
        if let decl = declaration.as(StructDeclSyntax.self) { return "struct \(decl.name.text)" }
        if let decl = declaration.as(EnumDeclSyntax.self) { return "enum \(decl.name.text)" }
        if let decl = declaration.as(ProtocolDeclSyntax.self) { return "protocol \(decl.name.text)" }
        if let decl = declaration.as(ExtensionDeclSyntax.self) {
            return "extension of \(decl.extendedType.trimmedDescription)"
        }
        if let decl = declaration.as(ClassDeclSyntax.self) { return "class \(decl.name.text)" }
        if let decl = declaration.as(ActorDeclSyntax.self) { return "actor \(decl.name.text)" }
        return "this declaration"
    }

    private func found(_ decl: DeclSyntax) -> String {
        if decl.is(InitializerDeclSyntax.self) { return "; found on an initializer" }
        if decl.is(DeinitializerDeclSyntax.self) { return "; found on a deinitializer" }
        if decl.is(SubscriptDeclSyntax.self) { return "; found on a subscript" }
        if decl.is(VariableDeclSyntax.self) { return "; use @JSProperty for properties" }
        if decl.is(FunctionDeclSyntax.self) { return "; use @JSMethod for methods" }
        return ""
    }
}

extension String {
    fileprivate var capitalizingFirst: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}
