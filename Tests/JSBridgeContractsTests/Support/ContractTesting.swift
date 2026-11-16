import Foundation
import Testing

@testable import JSBridgeContractsKit

/// The package root, found from this file's path.
let packageRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // Support
    .deletingLastPathComponent()  // JSBridgeContractsTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()

let sampleBridgesDirectory = packageRoot.appending(path: "Sources/JSBridgeSampleBridges")

/// A fixture file of this test target.
func fixture(_ name: String) throws -> String {
    let url = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
    return try String(contentsOf: url, encoding: .utf8)
}

/// The contract of the sample bridges, with paths relative to the package root.
func generateSampleContract() throws -> BridgeContracts.Generation {
    BridgeContracts.generate(try BridgeContracts.loadSources(at: [sampleBridgesDirectory], relativeTo: packageRoot))
}

/// Generates the contract of one in-memory source file. Every test source imports nothing: the tool reads syntax.
func generate(_ source: String, externalTypes: [String: String] = [:]) -> BridgeContracts.Generation {
    BridgeContracts.generate(
        [ContractSource(path: "Bridges.swift", text: source)],
        options: BridgeContracts.Options(externalTypes: externalTypes)
    )
}

/// The generated text of `source`; records an issue and returns "" when generation fails.
func contract(
    _ source: String,
    externalTypes: [String: String] = [:],
    sourceLocation: SourceLocation = #_sourceLocation
) -> String {
    let generation = generate(source, externalTypes: externalTypes)
    guard let output = generation.output else {
        Issue.record("generation failed: \(generation.diagnostics)", sourceLocation: sourceLocation)
        return ""
    }
    return output
}

/// The messages of the diagnostics with `severity`.
func messages(_ diagnostics: [ContractDiagnostic], _ severity: ContractDiagnostic.Severity) -> [String] {
    diagnostics.filter { $0.severity == severity }.map(\.message)
}

/// A `.d.ts` split into its top-level declarations.
struct ContractDocument {
    /// The comment before the first declaration.
    var header: String
    /// The declarations in file order: name (without type parameters) and full text.
    var declarations: [(name: String, text: String)]

    init(_ text: String) {
        var header = ""
        var declarations: [(name: String, text: String)] = []
        for block in text.components(separatedBy: "\n\n") {
            let trimmed = block.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            // A block may hold several one-line helper aliases.
            let starts = trimmed.components(separatedBy: "\n").filter { $0.hasPrefix("export ") }
            if starts.isEmpty {
                header += trimmed + "\n"
                continue
            }
            if starts.count > 1, trimmed.components(separatedBy: "\n").allSatisfy({ $0.hasPrefix("export type ") }) {
                for line in starts { declarations.append((Self.name(of: line), line)) }
            } else {
                declarations.append((Self.name(of: starts[0]), trimmed))
            }
        }
        self.header = header
        self.declarations = declarations
    }

    private static func name(of line: String) -> String {
        let words = line.split(separator: " ")
        guard words.count >= 3 else { return line }
        let name = words[2]
        return String(name.prefix { $0 != "<" && $0 != "=" })
    }

    var names: [String] { declarations.map(\.name) }

    /// The declarations by name; member order inside each stays significant, declaration order does not.
    var byName: [String: String] {
        Dictionary(declarations.map { ($0.name, $0.text) }, uniquingKeysWith: { first, _ in first })
    }

    /// The text of the declaration named `name`.
    subscript(name: String) -> String? { byName[name] }
}

/// `NativeBridgeContract` with its members sorted: it lists the namespaces in bridge order, which is the platform's
/// (file path order in Swift, KSP order in Kotlin). Member order stays significant in every other interface.
func sortingNamespaceMembers(_ document: ContractDocument) -> [String: String] {
    var byName = document.byName
    if let main = byName["NativeBridgeContract"] {
        var lines = main.components(separatedBy: "\n")
        if lines.count > 2 {
            let members = lines[1..<(lines.count - 1)].sorted()
            lines = [lines[0]] + members + [lines[lines.count - 1]]
        }
        byName["NativeBridgeContract"] = lines.joined(separator: "\n")
    }
    return byName
}

/// Records one issue per declaration that differs, is missing, or is extra, comparing by name (see
/// ``sortingNamespaceMembers(_:)`` for the one interface whose member order is not compared).
func expectSameDeclarations(
    _ actual: ContractDocument,
    _ expected: ContractDocument,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    let actualByName = sortingNamespaceMembers(actual)
    let expectedByName = sortingNamespaceMembers(expected)
    for (name, text) in expectedByName.sorted(by: { $0.key < $1.key }) {
        guard let actualText = actualByName[name] else {
            Issue.record("missing declaration \(name)", sourceLocation: sourceLocation)
            continue
        }
        #expect(actualText == text, "declaration \(name) differs", sourceLocation: sourceLocation)
    }
    for name in actualByName.keys.sorted() where expectedByName[name] == nil {
        Issue.record("unexpected declaration \(name)", sourceLocation: sourceLocation)
    }
    #expect(actual.declarations.count == expected.declarations.count, sourceLocation: sourceLocation)
}
