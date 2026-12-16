import Foundation

/// The settings file of the contracts tool, `jsbridge-contracts.json`. Paths are relative to the file.
///
/// ```json
/// {
///   "sources": ["Sources/AppBridges", "Sources/Models"],
///   "output": "web/src/native-bridge-contracts.d.ts",
///   "externalTypes": { "Money": "string" },
///   "bundleContract": false
/// }
/// ```
///
/// `bundleContract` is read by the build-tool plugin only: when `true`, the contract it writes into its work directory
/// is also copied into the target's resource bundle.
public struct ContractsConfiguration: Codable, Sendable, Equatable {
    public static let fileName = "jsbridge-contracts.json"

    public var sources: [String]?
    public var output: String?
    public var externalTypes: [String: String]?
    public var bundleContract: Bool?

    public init(
        sources: [String]? = nil,
        output: String? = nil,
        externalTypes: [String: String]? = nil,
        bundleContract: Bool? = nil
    ) {
        self.sources = sources
        self.output = output
        self.externalTypes = externalTypes
        self.bundleContract = bundleContract
    }

    public static func load(from url: URL) throws -> ContractsConfiguration {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw ContractsError("Cannot read \(url.path): \(error.localizedDescription)")
        }
        do {
            return try JSONDecoder().decode(ContractsConfiguration.self, from: data)
        } catch {
            throw ContractsError("\(url.path) is not a valid contracts configuration: \(error)")
        }
    }
}

/// The `jsbridge-contracts` command line: `generate`, `check` and `validate`.
public enum ContractsCommandLine {
    public static let usage = """
        usage: jsbridge-contracts <command> [options]

        commands:
          generate   write the TypeScript contract (only when its contents change)
          check      exit with status 1 when the contract file is missing or out of date
          validate   check the rules across bridge types and TypeScript name clashes; with --output, also write
                     the contract

        options:
          --config <file>                  settings file (default: ./jsbridge-contracts.json when it exists)
          --no-config                      ignore ./jsbridge-contracts.json
          --source <path>                  a Swift file or directory to scan; repeatable; replaces the sources of
                                           the settings file
          --output <file>                  the contract file (default: the settings file's output, else
                                           ./native-bridge-contracts.d.ts)
          --external-type <Name=TypeScript>  the TypeScript type of a Swift type; repeatable
          --stamp <file>                   validate only: also write a Swift file holding a comment (a build
                                           output that is compiled, not bundled)
          --quiet                          print diagnostics only
          --help, --version
        """

    /// Exit status for a usage error.
    public static let usageStatus: Int32 = 64

    /// Runs the tool. Messages go to `standardOutput`, diagnostics and errors to `standardError`.
    public static func run(
        _ arguments: [String],
        currentDirectory: URL,
        standardOutput: (String) -> Void,
        standardError: (String) -> Void
    ) -> Int32 {
        guard let command = arguments.first else {
            standardError(usage)
            return usageStatus
        }
        switch command {
        case "--help", "-h", "help":
            standardOutput(usage)
            return 0
        case "--version":
            standardOutput("jsbridge-contracts \(BridgeContracts.version)")
            return 0
        case "generate", "check", "validate":
            break
        default:
            standardError("error: unknown command '\(command)'\n\n\(usage)")
            return usageStatus
        }

        let options: Options
        do {
            options = try Options(Array(arguments.dropFirst()))
        } catch {
            standardError("error: \(error)\n\n\(usage)")
            return usageStatus
        }

        do {
            let settings = try Settings(
                options, currentDirectory: currentDirectory, outputRequired: command != "validate")
            // Diagnostics show a file the way its source was given: relative to the current directory, or absolute.
            let sources = try Set(
                settings.sources.flatMap { source in
                    try BridgeContracts.loadSources(
                        at: [source.url], relativeTo: source.relative ? currentDirectory : nil)
                }
            ).sorted { $0.path < $1.path }
            let contractOptions = BridgeContracts.Options(externalTypes: settings.externalTypes)
            let generation =
                command == "validate"
                ? BridgeContracts.validate(sources, options: contractOptions)
                : BridgeContracts.generate(sources, options: contractOptions)
            for diagnostic in generation.diagnostics { standardError(diagnostic.description) }
            guard let output = generation.output else {
                let count = generation.diagnostics.filter { $0.severity == .error }.count
                standardError("error: \(command) failed with \(count) error\(count == 1 ? "" : "s")")
                return 1
            }
            func say(_ message: String) { if !options.quiet { standardOutput(message) } }
            let display = displayPath(settings.output, relativeTo: currentDirectory)
            switch command {
            case "check":
                return check(output, at: settings.output, display: display, say: say, fail: standardError)
            default:
                if let stamp = options.stamp {
                    let file = resolvePath(stamp, in: currentDirectory)
                    try write(stampText, to: file, display: file.path, say: { _ in })
                }
                if let file = settings.output {
                    try write(output, to: file, display: display ?? file.path, say: say)
                } else {
                    say("Validated \(sources.count) source file\(sources.count == 1 ? "" : "s").")
                }
                return 0
            }
        } catch {
            standardError("error: \(error)")
            return 1
        }
    }

    private static let stampText = """
        // Written by `jsbridge-contracts validate` when the bridge declarations pass validation.
        // It holds no code; the contract is native-bridge-contracts.d.ts in the same directory.

        """

    private static func check(
        _ expected: String,
        at file: URL?,
        display: String?,
        say: (String) -> Void,
        fail: (String) -> Void
    ) -> Int32 {
        guard let file, let display else { return 1 }
        guard let data = FileManager.default.contents(atPath: file.path) else {
            fail("error: \(display) does not exist. Run `jsbridge-contracts generate` to create it.")
            return 1
        }
        let current = String(decoding: data, as: UTF8.self)
        guard current == expected else {
            let currentLines = current.split(separator: "\n", omittingEmptySubsequences: false)
            let expectedLines = expected.split(separator: "\n", omittingEmptySubsequences: false)
            let line =
                zip(currentLines, expectedLines).enumerated().first { $0.element.0 != $0.element.1 }?.offset
                ?? min(currentLines.count, expectedLines.count)
            fail(
                "error: \(display) is out of date (first difference on line \(line + 1)). Run "
                    + "`jsbridge-contracts generate` to update it."
            )
            return 1
        }
        say("\(display) is up to date.")
        return 0
    }

    private static func write(_ output: String, to file: URL, display: String, say: (String) -> Void) throws {
        if FileManager.default.contents(atPath: file.path) == Data(output.utf8) {
            say("\(display) is up to date.")
            return
        }
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(output.utf8).write(to: file, options: .atomic)
        } catch {
            throw ContractsError("Cannot write \(file.path): \(error.localizedDescription)")
        }
        say("Wrote \(display).")
    }

    /// `path` as a file URL: absolute paths as they are, others inside `directory` (whether or not its URL ends in
    /// a slash).
    static func resolvePath(_ path: String, in directory: URL) -> URL {
        let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : directory.appending(path: path)
        return url.standardizedFileURL
    }

    private static func displayPath(_ url: URL?, relativeTo base: URL) -> String? {
        guard let url else { return nil }
        let basePath = base.standardizedFileURL.path + "/"
        let path = url.standardizedFileURL.path
        return path.hasPrefix(basePath) ? String(path.dropFirst(basePath.count)) : path
    }

    // MARK: - Options

    private struct Options {
        var config: String?
        var noConfig = false
        var stamp: String?
        var sources: [String] = []
        var output: String?
        var externalTypes: [String: String] = [:]
        var quiet = false

        init(_ arguments: [String]) throws {
            var remaining = arguments[...]
            func value(for option: String) throws -> String {
                guard let value = remaining.popFirst() else { throw ContractsError("\(option) needs a value") }
                return value
            }
            while let argument = remaining.popFirst() {
                switch argument {
                case "--config": config = try value(for: argument)
                case "--no-config": noConfig = true
                case "--stamp": stamp = try value(for: argument)
                case "--source": sources.append(try value(for: argument))
                case "--output": output = try value(for: argument)
                case "--external-type":
                    let pair = try value(for: argument)
                    guard let equals = pair.firstIndex(of: "="), equals != pair.startIndex else {
                        throw ContractsError("--external-type needs Name=TypeScript, got '\(pair)'")
                    }
                    externalTypes[String(pair[..<equals])] = String(pair[pair.index(after: equals)...])
                case "--quiet": quiet = true
                default: throw ContractsError("unknown option '\(argument)'")
                }
            }
        }
    }

    /// Options merged with the settings file.
    private struct Settings {
        var sources: [(url: URL, relative: Bool)]
        var output: URL?
        var externalTypes: [String: String]

        init(_ options: Options, currentDirectory: URL, outputRequired: Bool) throws {
            var configuration = ContractsConfiguration()
            var configDirectory = currentDirectory
            if let path = options.config {
                let url = resolvePath(path, in: currentDirectory)
                configuration = try ContractsConfiguration.load(from: url)
                configDirectory = url.deletingLastPathComponent()
            } else if !options.noConfig {
                let url = currentDirectory.appending(path: ContractsConfiguration.fileName)
                if FileManager.default.fileExists(atPath: url.path) {
                    configuration = try ContractsConfiguration.load(from: url)
                }
            }
            func resolve(_ path: String, in directory: URL) -> URL { resolvePath(path, in: directory) }
            if !options.sources.isEmpty {
                sources = options.sources.map { (resolve($0, in: currentDirectory), !$0.hasPrefix("/")) }
            } else if let configured = configuration.sources, !configured.isEmpty {
                sources = configured.map { (resolve($0, in: configDirectory), !$0.hasPrefix("/")) }
            } else {
                throw ContractsError("no sources: pass --source or list them in \(ContractsConfiguration.fileName)")
            }
            if let path = options.output {
                output = resolve(path, in: currentDirectory)
            } else if let path = configuration.output {
                output = resolve(path, in: configDirectory)
            } else if outputRequired {
                output = currentDirectory.appending(path: BridgeContracts.fileName)
            }
            externalTypes = (configuration.externalTypes ?? [:]).merging(options.externalTypes) { $1 }
        }
    }
}
