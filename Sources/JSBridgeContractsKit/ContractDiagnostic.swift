/// A place in a scanned source file. Lines and columns start at 1.
public struct SourcePosition: Sendable, Hashable {
    public var path: String
    public var line: Int
    public var column: Int

    public init(path: String, line: Int, column: Int) {
        self.path = path
        self.line = line
        self.column = column
    }
}

/// An error or warning of the contracts tool.
public struct ContractDiagnostic: Sendable, Hashable, CustomStringConvertible {
    public enum Severity: String, Sendable, Hashable {
        case error
        case warning
    }

    public var severity: Severity
    public var message: String
    public var position: SourcePosition?

    public init(_ severity: Severity, _ message: String, at position: SourcePosition? = nil) {
        self.severity = severity
        self.message = message
        self.position = position
    }

    /// `path:line:column: error: message`, the format Xcode and SwiftPM show inline.
    public var description: String {
        guard let position else { return "\(severity.rawValue): \(message)" }
        return "\(position.path):\(position.line):\(position.column): \(severity.rawValue): \(message)"
    }
}

extension Array where Element == ContractDiagnostic {
    /// Whether any diagnostic is an error.
    public var containsErrors: Bool { contains { $0.severity == .error } }
}
