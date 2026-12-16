import Foundation
import Testing

@testable import JSBridgeContractsKit

// tsc runs as a child process, which only macOS has (`Process` is unavailable on iOS).
#if os(macOS)
    /// Runs `tsc --noEmit --strict` (TypeScript 5.1 or later) on generated contracts.
    ///
    /// tsc is not part of the Swift toolchain or of this package. Set `JSBRIDGE_TSC` to a tsc: TypeScript's `bin/tsc`
    /// script (run with `JSBRIDGE_NODE`, else `node` on the `PATH`) or a native tsc executable. Without it the tests are
    /// skipped. The pinned version and its install command are in the contracts tool's handover notes and the CI job.
    enum TypeScriptCompiler {
        struct Tool {
            let executable: URL
            let leadingArguments: [String]
        }

        /// Whether `JSBRIDGE_TSC` is set. When it is, a missing tsc or node fails the tests instead of skipping them.
        static let isConfigured = !(ProcessInfo.processInfo.environment["JSBRIDGE_TSC"] ?? "").isEmpty

        static let tool: Tool? = {
            let environment = ProcessInfo.processInfo.environment
            guard let path = environment["JSBRIDGE_TSC"], !path.isEmpty, FileManager.default.fileExists(atPath: path)
            else { return nil }
            let tsc = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            let head = (try? FileHandle(forReadingFrom: tsc).read(upToCount: 64)).flatMap { $0 }
            let isNodeScript = head.map { String(decoding: $0, as: UTF8.self).hasPrefix("#!") } ?? false
            guard isNodeScript else { return Tool(executable: tsc, leadingArguments: []) }
            let nodeCandidates =
                [environment["JSBRIDGE_NODE"]] + (environment["PATH"] ?? "").split(separator: ":").map { "\($0)/node" }
            guard let node = nodeCandidates.compactMap({ $0 }).first(where: FileManager.default.isExecutableFile) else {
                return nil
            }
            return Tool(executable: URL(fileURLWithPath: node), leadingArguments: [tsc.path])
        }()

        static let unavailableMessage: Comment = """
            JSBRIDGE_TSC is not set, so the TypeScript compile is skipped. Set JSBRIDGE_TSC to the \
            tsc of TypeScript 5.1 or later, e.g. JSBRIDGE_TSC=$PWD/.scratch/tools/typescript/node_modules/.bin/tsc after \
            `npm install --prefix .scratch/tools/typescript --save-exact typescript@7.0.2`, and JSBRIDGE_NODE to node when \
            it is not on the PATH.
            """

        /// Runs tsc with `arguments` in `directory`; returns the exit status and the combined output.
        static func run(_ tool: Tool, _ arguments: [String], in directory: URL) throws -> (
            status: Int32, output: String
        ) {
            let process = Process()
            process.executableURL = tool.executable
            process.arguments = tool.leadingArguments + arguments
            process.currentDirectoryURL = directory
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            try process.run()
            let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            return (process.terminationStatus, output)
        }

        /// Type-checks `contract` together with the usage file, as `native-bridge-contracts.d.ts`.
        static func check(_ tool: Tool, contract: String) throws -> (status: Int32, output: String) {
            let directory = FileManager.default.temporaryDirectory.appending(path: "contracts-tsc-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            try Data(contract.utf8).write(to: directory.appending(path: "native-bridge-contracts.d.ts"))
            try Data(try fixture("sample-contract-usage.ts").utf8).write(to: directory.appending(path: "usage.ts"))
            let configuration = """
                {
                  "compilerOptions": {
                    "target": "es2022", "lib": ["es2022"], "module": "esnext", "moduleResolution": "bundler", "types": []
                  },
                  "files": ["native-bridge-contracts.d.ts", "usage.ts"]
                }
                """
            try Data(configuration.utf8).write(to: directory.appending(path: "tsconfig.json"))
            return try run(tool, ["--project", "tsconfig.json", "--noEmit", "--strict"], in: directory)
        }
    }

    @Suite("TypeScript compile")
    struct TypeScriptCompilerTests {
        @Test(
            "The compiler is TypeScript 5.1 or later",
            .enabled(if: TypeScriptCompiler.isConfigured, TypeScriptCompiler.unavailableMessage))
        func version() throws {
            let tool = try #require(TypeScriptCompiler.tool, "JSBRIDGE_TSC is set, but it or node was not found")
            let result = try TypeScriptCompiler.run(tool, ["--version"], in: packageRoot)
            let numbers = result.output.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            try #require(numbers.count >= 2, "unexpected tsc --version output: \(result.output)")
            #expect(
                numbers[0] > 5 || (numbers[0] == 5 && numbers[1] >= 1), "writable properties need 5.1: \(result.output)"
            )
        }

        @Test(
            "The generated sample contract and a web file using every member compile with --noEmit --strict",
            .enabled(if: TypeScriptCompiler.isConfigured, TypeScriptCompiler.unavailableMessage)
        )
        func swiftContractCompiles() throws {
            let tool = try #require(TypeScriptCompiler.tool, "JSBRIDGE_TSC is set, but it or node was not found")
            let contract = try #require(try generateSampleContract().output)
            let result = try TypeScriptCompiler.check(tool, contract: contract)
            #expect(result.status == 0, "\(result.output)")
        }

        @Test(
            "The same web file compiles against the Kotlin contract",
            .enabled(if: TypeScriptCompiler.isConfigured, TypeScriptCompiler.unavailableMessage)
        )
        func kotlinContractCompiles() throws {
            let tool = try #require(TypeScriptCompiler.tool, "JSBRIDGE_TSC is set, but it or node was not found")
            let result = try TypeScriptCompiler.check(
                tool, contract: try fixture("kotlin-native-bridge-contracts.d.ts"))
            #expect(result.status == 0, "\(result.output)")
        }

        @Test(
            "Contracts using every helper alias and mapping compile",
            .enabled(if: TypeScriptCompiler.isConfigured, TypeScriptCompiler.unavailableMessage)
        )
        func mappingsCompile() throws {
            let tool = try #require(TypeScriptCompiler.tool, "JSBRIDGE_TSC is set, but it or node was not found")
            let contract = try #require(
                generate(
                    """
                    enum Mode: String, Codable { case fast, slow = "SLOW" }
                    enum Empty: String, Codable {}
                    struct Page<T: Codable>: Codable { let items: [T]; let next: T?; let at: Date? }
                    struct Odd: Codable {
                        let plain: Int
                        enum CodingKeys: String, CodingKey { case plain = "display-name" }
                    }
                    @JSRootBridge final class Root {
                        @JSMethod func f(`default`: Int, m: [Mode: Page<Odd>], e: Empty?, j: JSONObject) -> JSONValue { .null }
                    }
                    @JSBridge("native_bridge") final class Other {
                        @JSProperty(writable: true) var when: Date = .now
                        @JSMethod func g(a: Int = 1, b: Set<String>? = nil) -> [Int: [String]] { [:] }
                    }
                    """
                ).output)
            let directory = FileManager.default.temporaryDirectory.appending(path: "contracts-tsc-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            try Data(contract.utf8).write(to: directory.appending(path: "native-bridge-contracts.d.ts"))
            let result = try TypeScriptCompiler.run(
                tool,
                [
                    "--noEmit", "--strict", "--target", "es2022", "--lib", "es2022", "--types", "",
                    "native-bridge-contracts.d.ts",
                ],
                in: directory
            )
            #expect(result.status == 0, "\(result.output)")
        }
    }
#endif
