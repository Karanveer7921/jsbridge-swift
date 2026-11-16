import Foundation
import PackagePlugin

/// Command plugin that writes `native-bridge-contracts.d.ts` into the package or project.
///
/// ```sh
/// swift package --allow-writing-to-package-directory generate-bridge-contracts [--target App] [--output path]
/// swift package generate-bridge-contracts --check
/// ```
///
/// Sources: the `--target` options; else the `sources` of `jsbridge-contracts.json` in the package directory; else
/// every non-test Swift target. Output: `--output`; else the settings file's `output`; else
/// `native-bridge-contracts.d.ts` in the package directory. `--check` fails when the file is missing or out of date
/// instead of writing it. Other options are passed to `jsbridge-contracts`.
@main
struct GenerateBridgeContracts: CommandPlugin {
    func performCommand(context: PluginContext, arguments: [String]) async throws {
        var extractor = ArgumentExtractor(arguments)
        let targetNames = extractor.extractOption(named: "target")
        let isCheck = extractor.extractFlag(named: "check") > 0
        let passThrough = extractor.remainingArguments

        var sources: [URL] = []
        if !targetNames.isEmpty {
            for target in try context.package.targets(named: targetNames) {
                guard let module = target as? SourceModuleTarget else {
                    throw PluginFailure("Target '\(target.name)' has no Swift sources.")
                }
                sources.append(module.directoryURL)
            }
        } else if !hasSettingsFile(in: context.package.directoryURL) {
            sources = context.package.targets.compactMap { $0 as? SourceModuleTarget }
                .filter { $0.kind != .test }
                .map(\.directoryURL)
        }
        try runContractsTool(
            context.tool(named: "jsbridge-contracts").url,
            mode: isCheck ? "check" : "generate",
            sources: sources,
            passThrough: passThrough,
            directory: context.package.directoryURL
        )
    }
}

/// Whether `directory` has a `jsbridge-contracts.json`.
func hasSettingsFile(in directory: URL) -> Bool {
    FileManager.default.fileExists(atPath: directory.appending(path: "jsbridge-contracts.json").path)
}

/// Runs the contracts tool in `directory` (where it finds `jsbridge-contracts.json`); fails when the tool does.
func runContractsTool(
    _ tool: URL,
    mode: String,
    sources: [URL],
    passThrough: [String],
    directory: URL
) throws {
    var arguments = [mode]
    for source in sources { arguments += ["--source", source.path] }
    arguments += passThrough
    let process = Process()
    process.executableURL = tool
    process.arguments = arguments
    process.currentDirectoryURL = directory
    try process.run()
    process.waitUntilExit()
    guard process.terminationReason == .exit, process.terminationStatus == 0 else {
        throw PluginFailure("jsbridge-contracts \(mode) failed (status \(process.terminationStatus)).")
    }
}

struct PluginFailure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

#if canImport(XcodeProjectPlugin)
    import XcodeProjectPlugin

    // In an Xcode project: right-click the project → Generate Bridge Contracts. Xcode asks to trust the plugin the first
    // time ("Trust & Enable"). The same options apply; `--target` names Xcode targets.
    extension GenerateBridgeContracts: XcodeCommandPlugin {
        func performCommand(context: XcodePluginContext, arguments: [String]) throws {
            var extractor = ArgumentExtractor(arguments)
            let targetNames = Set(extractor.extractOption(named: "target"))
            let isCheck = extractor.extractFlag(named: "check") > 0
            let passThrough = extractor.remainingArguments
            let directory = context.xcodeProject.directoryURL

            var sources: [URL] = []
            if !targetNames.isEmpty || !hasSettingsFile(in: directory) {
                let targets = context.xcodeProject.targets.filter {
                    targetNames.isEmpty ? $0.product.map(isAppOrLibrary) ?? false : targetNames.contains($0.displayName)
                }
                let missing = targetNames.subtracting(targets.map(\.displayName))
                if !missing.isEmpty {
                    throw PluginFailure("No target named \(missing.sorted().joined(separator: ", ")) in the project.")
                }
                sources = targets.flatMap { target in
                    target.inputFiles.filter { $0.url.pathExtension == "swift" }.map(\.url)
                }
            }
            try runContractsTool(
                context.tool(named: "jsbridge-contracts").url,
                mode: isCheck ? "check" : "generate",
                sources: sources,
                passThrough: passThrough,
                directory: directory
            )
        }

        private func isAppOrLibrary(_ product: XcodeProduct) -> Bool {
            switch product.kind {
            case .application, .framework, .library, .executable: true
            default: false
            }
        }
    }
#endif
