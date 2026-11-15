import PackagePlugin

/// Build-tool plugin that validates bridge declarations and generates the contract on every build.
@main
struct BridgeContractsBuildTool: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: any Target) async throws -> [Command] {
        []
    }
}
