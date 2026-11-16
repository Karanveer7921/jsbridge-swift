import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

/// `@JSBridge(_:)`: generates the `JSBridgeExportable` extension of a namespaced bridge.
public struct JSBridgeMacro: ExtensionMacro {
    public static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        expand(node, declaration, type, protocols, context, isRoot: false)
    }
}

/// `@JSRootBridge`: generates the `JSBridgeExportable` extension of the root bridge.
public struct JSRootBridgeMacro: ExtensionMacro {
    public static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        expand(node, declaration, type, protocols, context, isRoot: true)
    }
}

private func expand(
    _ node: AttributeSyntax,
    _ declaration: some DeclGroupSyntax,
    _ type: some TypeSyntaxProtocol,
    _ protocols: [TypeSyntax],
    _ context: some MacroExpansionContext,
    isRoot: Bool
) -> [ExtensionDeclSyntax] {
    let (model, diagnostics) = BridgeParser.parse(
        attribute: node,
        declaration: declaration,
        isRoot: isRoot,
        lexicalContext: context.lexicalContext
    )
    for diagnostic in diagnostics { context.diagnose(diagnostic) }
    guard let model else { return [] }
    let source = AdapterGenerator(
        model: model,
        typeName: type.trimmedDescription,
        declaresConformance: !protocols.isEmpty
    ).source()
    guard let extensionDecl = DeclSyntax(stringLiteral: source).as(ExtensionDeclSyntax.self) else { return [] }
    return [extensionDecl]
}

/// `@JSMethod`, `@JSProperty` and `@JSRunOn`: markers read by the bridge macros. They generate nothing and warn
/// when they cannot take effect.
public struct MarkerMacro: PeerMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        let name = node.simpleName
        if name == "JSRunOn", isBridgeType(Syntax(declaration)) {
            context.diagnose(
                Diagnostic(
                    node: node,
                    message: BridgeDiagnostic(
                        "runOnOnType",
                        "@JSRunOn applies to members. To choose where all members of a bridge run, write the type "
                            + "@MainActor or nonisolated, or make it an actor."
                    )
                )
            )
            return []
        }
        if let enclosing = context.lexicalContext.first, isBridgeType(enclosing) { return [] }
        context.diagnose(
            Diagnostic(
                node: node,
                message: BridgeDiagnostic(
                    "markerOutsideBridge",
                    "@\(name) has no effect outside a @JSBridge or @JSRootBridge type.",
                    severity: .warning
                )
            )
        )
        return []
    }

    private static func isBridgeType(_ syntax: Syntax) -> Bool {
        guard let attributes = syntax.asProtocol(WithAttributesSyntax.self)?.attributes,
            syntax.is(ClassDeclSyntax.self) || syntax.is(ActorDeclSyntax.self)
                || syntax.is(StructDeclSyntax.self) || syntax.is(EnumDeclSyntax.self)
        else { return false }
        return attributes.contains(named: "JSBridge") || attributes.contains(named: "JSRootBridge")
    }
}
