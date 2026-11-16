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

/// JavaScript identifier rules shared with the Kotlin processor and the runtime.
enum Identifiers {
    /// Reserved at every level: the client's promise detection and prototype access.
    static let reservedAnywhere: Set<String> = ["then", "__proto__"]
    /// Reserved on the root bridge object (and therefore as namespaces).
    static let reservedAtRoot: Set<String> = ["toString", "toJSON", "onEvent", "dispose"]

    /// `^[a-zA-Z_][a-zA-Z0-9_]*$`, ASCII only.
    static func isValid(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, isStart(first) else { return false }
        return name.unicodeScalars.allSatisfy { isStart($0) || ("0"..."9").contains($0) }
    }

    private static func isStart(_ scalar: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || scalar == "_"
    }

    static func invalidMessage(_ name: String, for target: String) -> String {
        "Invalid identifier '\(name)' for \(target). Identifiers must start with a letter or underscore and contain "
            + "only alphanumeric characters and underscores. Characters like '$', '-' or spaces are not allowed."
    }

    /// The reason `name` is reserved, or `nil`.
    static func reservedPlace(_ name: String, atRoot: Bool) -> String? {
        if reservedAnywhere.contains(name) { return "at any level" }
        if atRoot && reservedAtRoot.contains(name) { return "on the root bridge object" }
        return nil
    }

    static func reservedMessage(_ name: String, for target: String, place: String, suggestion: String) -> String {
        "Name '\(name)' for \(target) is reserved by the JavaScript bridge client (\(place)) and would be "
            + "unreachable from JavaScript. Choose another name, e.g. \(suggestion)."
    }
}
