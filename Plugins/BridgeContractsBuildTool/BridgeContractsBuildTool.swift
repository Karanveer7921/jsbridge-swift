import Foundation
import PackagePlugin

/// Build-tool plugin that checks the bridge declarations of a target on every build and writes their contract into
/// the plugin's work directory.
///
/// It runs `jsbridge-contracts validate`: the rules across bridge types (one root bridge, unique namespaces and
/// paths, no path equal to a namespace) and TypeScript name clashes. Errors fail the build; type mapping warnings are
/// shown as warnings. The per-type rules are reported by the bridge macros, not repeated here.
///
/// The plugin writes only into its work directory: `native-bridge-contracts.d.ts` and a Swift file holding a comment,
/// which is the command's declared output (it is compiled into the target and adds nothing). Use the command plugin to
/// write the contract into the package. `jsbridge-contracts.json` in the package directory, when it exists, supplies
/// `externalTypes`; with `"bundleContract": true` the contract is the declared output instead, so SwiftPM copies it
/// into the target's resource bundle.
@main
struct BridgeContractsBuildTool: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: any Target) async throws -> [Command] {
        guard let module = target as? SourceModuleTarget else { return [] }
        let sources = module.sourceFiles(withSuffix: "swift").map(\.url)
        return try validationCommand(
            tool: context.tool(named: "jsbridge-contracts").url,
            targetName: target.name,
            sources: sources,
            settingsDirectory: context.package.directoryURL,
            workDirectory: context.pluginWorkDirectoryURL
        )
    }
}

/// The `validate` command for one target's Swift files.
func validationCommand(
    tool: URL,
    targetName: String,
    sources: [URL],
    settingsDirectory: URL,
    workDirectory: URL
) -> [Command] {
    guard !sources.isEmpty else { return [] }
    let output = workDirectory.appending(path: "native-bridge-contracts.d.ts")
    let stamp = workDirectory.appending(path: "BridgeContractsValidated.swift")
    var arguments = ["validate", "--quiet", "--output", output.path, "--stamp", stamp.path]
    var inputs = sources
    let settings = settingsDirectory.appending(path: "jsbridge-contracts.json")
    var bundleContract = false
    if FileManager.default.fileExists(atPath: settings.path) {
        bundleContract = readsBundleContract(settings)
        // Only its externalTypes apply: the sources and the output are given here.
        arguments += ["--config", settings.path]
        inputs.append(settings)
    } else {
        arguments.append("--no-config")
    }
    for source in sources { arguments += ["--source", source.path] }
    return [
        .buildCommand(
            displayName: "Validating bridge contracts of \(targetName)",
            executable: tool,
            arguments: arguments,
            inputFiles: inputs,
            // A declared output that is not Swift becomes a resource of the target.
            outputFiles: [bundleContract ? output : stamp]
        )
    ]
}

/// The `bundleContract` setting of `jsbridge-contracts.json`.
func readsBundleContract(_ settings: URL) -> Bool {
    guard let data = FileManager.default.contents(atPath: settings.path),
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return false }
    return object["bundleContract"] as? Bool ?? false
}

#if canImport(XcodeProjectPlugin)
    import XcodeProjectPlugin

    // In an Xcode project: add the plugin under the target's Build Phases → Run Build Tool Plug-ins. Xcode asks to trust
    // it on first use ("Trust & Enable"). `jsbridge-contracts.json` is read from the project directory.
    extension BridgeContractsBuildTool: XcodeBuildToolPlugin {
        func createBuildCommands(context: XcodePluginContext, target: XcodeTarget) throws -> [Command] {
            try validationCommand(
                tool: context.tool(named: "jsbridge-contracts").url,
                targetName: target.displayName,
                sources: target.inputFiles.filter { $0.url.pathExtension == "swift" }.map(\.url),
                settingsDirectory: context.xcodeProject.directoryURL,
                workDirectory: context.pluginWorkDirectoryURL
            )
        }
    }
#endif
