import Foundation

/// Reads Swift bridge declarations, checks them, and renders the TypeScript contract the web app types its bridge
/// with (`native-bridge-contracts.d.ts`), the same file the Android build generates from Kotlin.
public enum BridgeContracts {
    /// The library version written in the header; keep it equal to `BridgeConstants.libraryVersion`.
    public static let version = "0.2.1"
    /// The wire protocol version written in the header.
    public static let protocolVersion = 1
    /// The default name of the generated file.
    public static let fileName = "native-bridge-contracts.d.ts"

    /// The result of ``generate(_:options:)``.
    public struct Generation: Sendable {
        /// The file contents; `nil` when there are errors.
        public var output: String?
        public var diagnostics: [ContractDiagnostic]
    }

    public struct Options: Sendable {
        /// TypeScript text for Swift type names the tool cannot see or describe, e.g. `["Money": "string"]`.
        public var externalTypes: [String: String]

        public init(externalTypes: [String: String] = [:]) {
            self.externalTypes = externalTypes
        }
    }

    /// Generates the contract from `sources`.
    ///
    /// Checks every rule the tool knows: the name and duplicate rules of each bridge type, the rules across types,
    /// and TypeScript name clashes. The output depends only on the sources' paths and contents, never on their order.
    public static func generate(_ sources: [ContractSource], options: Options = Options()) -> Generation {
        let module = SourceScanner.scan(sources)
        var diagnostics = module.diagnostics
        diagnostics += BridgeRules.checkEachType(module.bridges)
        diagnostics += BridgeRules.checkAcrossTypes(module.bridges)
        let rendered = TypeScriptRenderer.render(
            bridges: module.bridges, types: module.types, externalTypes: options.externalTypes, version: version)
        diagnostics += rendered.diagnostics
        return Generation(output: diagnostics.containsErrors ? nil : rendered.text, diagnostics: diagnostics)
    }

    /// Checks the rules across bridge types (one root bridge, unique namespaces and paths, no path equal to a
    /// namespace) and TypeScript name clashes; reports type mapping warnings too.
    ///
    /// The per-type rules are left to the bridge macros, which report them inline when the code compiles, so a
    /// build that runs both does not show them twice.
    public static func validate(_ sources: [ContractSource], options: Options = Options()) -> Generation {
        let module = SourceScanner.scan(sources)
        var diagnostics = BridgeRules.checkAcrossTypes(module.bridges)
        let rendered = TypeScriptRenderer.render(
            bridges: module.bridges, types: module.types, externalTypes: options.externalTypes, version: version)
        diagnostics += rendered.diagnostics
        return Generation(output: diagnostics.containsErrors ? nil : rendered.text, diagnostics: diagnostics)
    }

    /// Reads the `.swift` files at `urls`: files as given, directories recursively (hidden entries skipped).
    ///
    /// Paths in diagnostics are relative to `base` when the file is inside it.
    public static func loadSources(at urls: [URL], relativeTo base: URL? = nil) throws -> [ContractSource] {
        var files: Set<URL> = []
        for url in urls {
            let url = url.standardizedFileURL
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                throw ContractsError("No such file or directory: \(url.path)")
            }
            if !isDirectory.boolValue {
                files.insert(url)
                continue
            }
            let enumerator = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
            while let file = enumerator?.nextObject() as? URL {
                if file.pathExtension == "swift" { files.insert(file.standardizedFileURL) }
            }
        }
        let basePath = base.map { $0.standardizedFileURL.path + "/" }
        return try files.sorted { $0.path < $1.path }.map { file in
            let text = try String(contentsOf: file, encoding: .utf8)
            var path = file.path
            if let basePath, path.hasPrefix(basePath) { path.removeFirst(basePath.count) }
            return ContractSource(path: path, text: text)
        }
    }
}

/// A usage or file error of the contracts tool.
public struct ContractsError: Error, CustomStringConvertible, Sendable {
    public var description: String

    public init(_ description: String) {
        self.description = description
    }
}
