import SwiftCompilerPlugin
import SwiftSyntaxMacros

/// Compiler plug-in entry point for the bridge macros.
@main
struct JSBridgeMacrosPlugin: CompilerPlugin {
    let providingMacros: [any Macro.Type] = [
        JSBridgeMacro.self,
        JSRootBridgeMacro.self,
        MarkerMacro.self,
    ]
}
