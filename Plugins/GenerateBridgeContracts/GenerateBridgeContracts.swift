import PackagePlugin

/// Command plugin that writes `native-bridge-contracts.d.ts` into the package or project.
@main
struct GenerateBridgeContracts: CommandPlugin {
    func performCommand(context: PluginContext, arguments: [String]) async throws {
        Diagnostics.remark("generate-bridge-contracts is not implemented yet")
    }
}
