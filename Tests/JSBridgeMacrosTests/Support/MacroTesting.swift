// The macro module is a compiler plugin, built only for the Mac. Xcode 26 fails to build this target for iOS
// ("Unable to find module dependency: 'JSBridgeMacros'"), so its files are empty there.
#if os(macOS)
    import JSBridgeMacros
    import SwiftParser
    import SwiftSyntax
    import SwiftSyntaxMacroExpansion
    import SwiftSyntaxMacros
    import SwiftSyntaxMacrosGenericTestSupport
    import Testing

    /// The bridge macros as the `JSBridge` module declares them.
    let bridgeMacros: [String: MacroSpec] = [
        "JSBridge": MacroSpec(type: JSBridgeMacro.self, conformances: ["JSBridgeExportable"]),
        "JSRootBridge": MacroSpec(type: JSRootBridgeMacro.self, conformances: ["JSBridgeExportable"]),
        "JSMethod": MacroSpec(type: MarkerMacro.self),
        "JSProperty": MacroSpec(type: MarkerMacro.self),
        "JSRunOn": MacroSpec(type: MarkerMacro.self),
    ]

    /// Expands the bridge macros in `source` and checks the result, the diagnostics and (optionally) the source after
    /// applying fix-its. Failures are recorded as Swift Testing issues at the caller.
    func assertBridgeExpansion(
        _ source: String,
        expandedSource: String,
        diagnostics: [DiagnosticSpec] = [],
        applyFixIts: [String]? = nil,
        fixedSource: String? = nil,
        sourceLocation: Testing.SourceLocation = #_sourceLocation
    ) {
        assertMacroExpansion(
            source,
            expandedSource: expandedSource,
            diagnostics: diagnostics,
            macroSpecs: bridgeMacros,
            applyFixIts: applyFixIts,
            fixedSource: fixedSource,
            failureHandler: { failure in
                Issue.record(Comment(rawValue: failure.message), sourceLocation: sourceLocation)
            }
        )
    }

    /// The expanded text of `source`, the way the assertion computes it (for inspecting new cases).
    func expandBridgeMacros(_ source: String) -> String {
        let file = Parser.parse(source: source)
        let context = BasicMacroExpansionContext(
            sourceFiles: [file: .init(moduleName: "TestModule", fullFilePath: "test.swift")]
        )
        return file.expand(
            macroSpecs: bridgeMacros,
            contextGenerator: {
                BasicMacroExpansionContext(sharingWith: context, lexicalContext: $0.allMacroLexicalContexts())
            },
            indentationWidth: .spaces(4)
        ).description
    }
#endif
