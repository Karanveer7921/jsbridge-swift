import Foundation
import JSBridgeContractsKit

// Command-line front end for the contracts tool: generate, check and validate. The logic lives in
// JSBridgeContractsKit so the tests can run it in-process.
let status = ContractsCommandLine.run(
    Array(CommandLine.arguments.dropFirst()),
    currentDirectory: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true),
    standardOutput: { print($0) },
    standardError: { message in FileHandle.standardError.write(Data((message + "\n").utf8)) }
)
exit(status)
