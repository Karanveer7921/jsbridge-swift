import Foundation
import Testing

@testable import JSBridgeContractsKit

/// A temporary directory with a bridge source, removed when the value is released.
final class Workspace {
    let directory: URL

    init(bridges: String = Workspace.validBridges) throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "contracts-cli-\(UUID().uuidString)")
        try write(bridges, to: "Sources/App/Bridges.swift")
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    static let validBridges = """
        struct Note: Codable { let title: String }
        @JSRootBridge final class Root { @JSMethod func version() -> String { "" } }
        @JSBridge("notes") final class NotesBridge { @JSMethod func latest() -> Note { fatalError() } }
        """

    func write(_ text: String, to path: String) throws {
        let url = directory.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func read(_ path: String) -> String? {
        FileManager.default.contents(atPath: directory.appending(path: path).path).map {
            String(decoding: $0, as: UTF8.self)
        }
    }

    /// Runs the command line in-process in this directory.
    func run(_ arguments: String...) -> (status: Int32, output: [String], errors: [String]) {
        var output: [String] = []
        var errors: [String] = []
        let status = ContractsCommandLine.run(
            arguments,
            currentDirectory: directory,
            standardOutput: { output.append($0) },
            standardError: { errors.append($0) }
        )
        return (status, output, errors)
    }
}

@Suite("Command line")
struct CommandLineTests {
    @Test("generate writes the file, and leaves an unchanged file alone")
    func generate() throws {
        let workspace = try Workspace()
        let first = workspace.run("generate", "--source", "Sources/App", "--output", "web/contracts.d.ts")
        #expect(first.status == 0)
        #expect(first.output == ["Wrote web/contracts.d.ts."])
        let written = try #require(workspace.read("web/contracts.d.ts"))
        #expect(written.contains("export interface INotesContract {\n  latest(): Promise<Note>;\n}"))

        let file = workspace.directory.appending(path: "web/contracts.d.ts").path
        let modified = try FileManager.default.attributesOfItem(atPath: file)[.modificationDate] as? Date
        let second = workspace.run("generate", "--source", "Sources/App", "--output", "web/contracts.d.ts")
        #expect(second.status == 0)
        #expect(second.output == ["web/contracts.d.ts is up to date."])
        #expect(try FileManager.default.attributesOfItem(atPath: file)[.modificationDate] as? Date == modified)
    }

    @Test("generate writes native-bridge-contracts.d.ts in the current directory by default")
    func defaultOutput() throws {
        let workspace = try Workspace()
        #expect(workspace.run("generate", "--source", "Sources/App", "--quiet").status == 0)
        #expect(workspace.read("native-bridge-contracts.d.ts") != nil)
    }

    @Test("check passes on a current file and fails on a missing or stale one")
    func check() throws {
        let workspace = try Workspace()
        let missing = workspace.run("check", "--source", "Sources/App")
        #expect(missing.status == 1)
        #expect(
            missing.errors == [
                "error: native-bridge-contracts.d.ts does not exist. Run `jsbridge-contracts generate` to create it."
            ])

        #expect(workspace.run("generate", "--source", "Sources/App").status == 0)
        let current = workspace.run("check", "--source", "Sources/App")
        #expect(current.status == 0)
        #expect(current.output == ["native-bridge-contracts.d.ts is up to date."])

        // The sources change; the file does not.
        try workspace.write(
            Workspace.validBridges + "\n@JSBridge final class Extra { @JSMethod func f() {} }",
            to: "Sources/App/Bridges.swift")
        let stale = workspace.run("check", "--source", "Sources/App")
        #expect(stale.status == 1)
        #expect(
            stale.errors == [
                "error: native-bridge-contracts.d.ts is out of date (first difference on line 19). Run "
                    + "`jsbridge-contracts generate` to update it."
            ])
    }

    @Test("validate reports errors across types with their locations and fails")
    func validateErrors() throws {
        let workspace = try Workspace()
        try workspace.write(
            """
            @JSRootBridge final class Second {
                @JSMethod func notes() {}
            }
            """,
            to: "Sources/App/More.swift"
        )
        let result = workspace.run("validate", "--source", "Sources/App")
        #expect(result.status == 1)
        #expect(
            result.errors == [
                "Sources/App/More.swift:1:27: error: Multiple @JSRootBridge types found (Root, Second). Only one root "
                    + "bridge is allowed per application.",
                "Sources/App/More.swift:2:20: error: Path collision: the path 'notes' of method 'notes' in Second "
                    + "equals the namespace of class NotesBridge. A name cannot be both a root member and a namespace.",
                "error: validate failed with 2 errors",
            ])
        #expect(workspace.read("native-bridge-contracts.d.ts") == nil)
    }

    @Test("validate passes, prints warnings, and writes the file only with --output")
    func validatePasses() throws {
        let workspace = try Workspace(
            bridges: "@JSBridge final class A { @JSMethod func f(d: Data) {} }")
        let result = workspace.run("validate", "--source", "Sources/App")
        #expect(result.status == 0)
        #expect(result.output == ["Validated 1 source file."])
        #expect(result.errors.count == 1)
        #expect(result.errors.first?.hasPrefix("Sources/App/Bridges.swift:1:42: warning: Type 'Data'") == true)
        #expect(workspace.read("native-bridge-contracts.d.ts") == nil)

        #expect(
            workspace.run("validate", "--source", "Sources/App", "--output", "out.d.ts", "--stamp", "Stamp.swift")
                .status == 0)
        #expect(workspace.read("out.d.ts")?.contains("f(d: KAny)") == true)
        #expect(workspace.read("Stamp.swift")?.hasPrefix("// Written by `jsbridge-contracts validate`") == true)
    }

    @Test("Absolute source paths are shown absolute, so Xcode can open them")
    func absolutePaths() throws {
        let workspace = try Workspace(bridges: "@JSRootBridge final class A {}\n@JSRootBridge final class B {}")
        let source = workspace.directory.appending(path: "Sources/App").path
        let result = workspace.run("validate", "--source", source)
        #expect(result.errors.first?.hasPrefix(source + "/Bridges.swift:2:27: error:") == true)
    }

    @Test("The settings file supplies sources, output and external types, relative to itself")
    func settingsFile() throws {
        let workspace = try Workspace(
            bridges: "@JSBridge final class A { @JSMethod func f(m: Money) {} }")
        try workspace.write(
            """
            { "sources": ["../Sources/App"], "output": "../web/contracts.d.ts", "externalTypes": { "Money": "string" } }
            """,
            to: "config/jsbridge-contracts.json"
        )
        let result = workspace.run("generate", "--config", "config/jsbridge-contracts.json")
        #expect(result.status == 0)
        #expect(result.errors.isEmpty)
        #expect(workspace.read("web/contracts.d.ts")?.contains("f(m: string)") == true)

        // ./jsbridge-contracts.json is found without --config; --no-config ignores it.
        try workspace.write(#"{ "sources": ["Sources/App"], "output": "found.d.ts" }"#, to: "jsbridge-contracts.json")
        #expect(workspace.run("generate").status == 0)
        #expect(workspace.read("found.d.ts") != nil)
        let ignored = workspace.run("generate", "--no-config")
        #expect(ignored.status == 1)
        #expect(ignored.errors == ["error: no sources: pass --source or list them in jsbridge-contracts.json"])

        // --source and --output replace the file's; --external-type adds to its external types.
        #expect(
            workspace.run(
                "generate", "--config", "config/jsbridge-contracts.json", "--output", "override.d.ts",
                "--external-type", "Money=number"
            ).status == 0)
        #expect(workspace.read("override.d.ts")?.contains("f(m: number)") == true)
    }

    @Test("Usage errors exit with status 64")
    func usageErrors() throws {
        let workspace = try Workspace()
        #expect(workspace.run().status == ContractsCommandLine.usageStatus)
        #expect(workspace.run("publish").status == ContractsCommandLine.usageStatus)
        #expect(workspace.run("generate", "--source").status == ContractsCommandLine.usageStatus)
        #expect(workspace.run("generate", "--external-type", "=x").status == ContractsCommandLine.usageStatus)
        #expect(workspace.run("generate", "--frobnicate").status == ContractsCommandLine.usageStatus)
        #expect(workspace.run("--help").status == 0)
        #expect(workspace.run("--version").output == ["jsbridge-contracts \(BridgeContracts.version)"])
        let missing = workspace.run("generate", "--source", "Nowhere")
        #expect(missing.status == 1)
        #expect(missing.errors.first?.hasPrefix("error: No such file or directory: ") == true)
    }

    #if os(macOS)
        @Test("The jsbridge-contracts executable exits non-zero on a stale file")
        func executable() throws {
            let workspace = try Workspace()
            let tool = Bundle(for: BundleMarker.self).bundleURL.deletingLastPathComponent()
                .appending(path: "jsbridge-contracts")
            try #require(FileManager.default.isExecutableFile(atPath: tool.path), "build jsbridge-contracts first")
            try workspace.write("stale\n", to: "native-bridge-contracts.d.ts")

            let process = Process()
            process.executableURL = tool
            process.arguments = ["check", "--source", "Sources/App"]
            process.currentDirectoryURL = workspace.directory
            let errors = Pipe()
            process.standardError = errors
            process.standardOutput = Pipe()
            try process.run()
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            #expect(process.terminationStatus == 1)
            #expect(message.contains("native-bridge-contracts.d.ts is out of date (first difference on line 1)"))
        }
    #endif
}

private final class BundleMarker {}
