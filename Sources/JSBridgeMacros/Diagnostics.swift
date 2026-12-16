import SwiftDiagnostics
import SwiftSyntax

/// A diagnostic of the bridge macros.
struct BridgeDiagnostic: DiagnosticMessage {
    let message: String
    let diagnosticID: MessageID
    let severity: DiagnosticSeverity

    init(_ id: String, _ message: String, severity: DiagnosticSeverity = .error) {
        self.message = message
        self.diagnosticID = MessageID(domain: "JSBridgeMacros", id: id)
        self.severity = severity
    }
}

/// The message of a bridge macro fix-it.
struct BridgeFixIt: FixItMessage {
    let message: String
    let fixItID: MessageID

    init(_ id: String, _ message: String) {
        self.message = message
        self.fixItID = MessageID(domain: "JSBridgeMacros", id: id)
    }
}

/// Collects the diagnostics of one macro expansion.
struct DiagnosticLog {
    private(set) var diagnostics: [Diagnostic] = []

    var hasErrors: Bool { diagnostics.contains { $0.diagMessage.severity == .error } }

    mutating func error(_ node: some SyntaxProtocol, _ id: String, _ message: String, fixIts: [FixIt] = []) {
        diagnostics.append(Diagnostic(node: Syntax(node), message: BridgeDiagnostic(id, message), fixIts: fixIts))
    }

    mutating func warning(_ node: some SyntaxProtocol, _ id: String, _ message: String, fixIts: [FixIt] = []) {
        diagnostics.append(
            Diagnostic(node: Syntax(node), message: BridgeDiagnostic(id, message, severity: .warning), fixIts: fixIts)
        )
    }
}
