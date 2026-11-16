#if os(macOS)
    import Foundation
    import JSBridgeCore
    import Synchronization

    /// A conformance server running as a child process: the Swift `jsbridge-conformance-server` or the Kotlin JVM
    /// server. Both speak the same line protocol: `READY` once started, `IN:<json>` lines in, `OUT:<json>` lines out,
    /// `QUIT` to stop.
    ///
    /// `@unchecked Sendable`: `process` and `input` are only touched by the test task that owns the server; the
    /// output, written by the pipe's reader thread, is guarded by a mutex.
    final class ServerProcess: @unchecked Sendable {
        struct Failure: Error, CustomStringConvertible {
            let description: String
        }

        let name: String
        private let process: Process
        private let input: FileHandle
        private let output = Output()

        private final class Output: Sendable {
            let state = Mutex(State())
        }

        fileprivate struct State {
            var pending = Data()
            var lines: [String] = []
            var repliesByID: [String: [JSONValue]] = [:]
            var unparsedOutput: [String] = []
            var closed = false
        }

        /// Starts `executable` and waits for `READY`.
        init(
            name: String,
            executable: URL,
            environment: [String: String] = [:],
            readyTimeout: Duration = .seconds(60)
        ) async throws {
            self.name = name
            let process = Process()
            process.executableURL = executable
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
            let stdin = Pipe()
            let stdout = Pipe()
            process.standardInput = stdin
            process.standardOutput = stdout
            process.standardError = FileHandle.nullDevice
            self.process = process
            self.input = stdin.fileHandleForWriting
            let reader = stdout.fileHandleForReading
            reader.readabilityHandler = { [output] handle in
                let data = handle.availableData
                output.state.withLock { state in
                    guard !data.isEmpty else {
                        state.closed = true
                        return
                    }
                    state.pending.append(data)
                    while let newline = state.pending.firstIndex(of: UInt8(ascii: "\n")) {
                        let lineData = state.pending[state.pending.startIndex..<newline]
                        state.pending.removeSubrange(state.pending.startIndex...newline)
                        let line = String(decoding: lineData, as: UTF8.self)
                        state.lines.append(line)
                        guard line.hasPrefix("OUT:") else { continue }
                        if let reply = try? JSONValue.parse(String(line.dropFirst(4))),
                            let id = reply["id"]?.stringValue
                        {
                            state.repliesByID[id, default: []].append(reply)
                        } else {
                            state.unparsedOutput.append(line)
                        }
                    }
                }
            }
            do {
                try process.run()
            } catch {
                throw Failure(description: "\(name): cannot start \(executable.path): \(error)")
            }
            guard try await waitUntil(timeout: readyTimeout, { $0.lines.first == "READY" }) else {
                process.terminate()
                throw Failure(description: "\(name) did not print READY within \(readyTimeout)")
            }
        }

        deinit {
            if process.isRunning { process.terminate() }
        }

        /// Sends one line as is (no `IN:` prefix added).
        func sendLine(_ line: String) {
            try? input.write(contentsOf: Data((line + "\n").utf8))
        }

        /// Sends `message` as one message from the page.
        func send(_ message: String) {
            sendLine("IN:" + message)
        }

        /// Waits until `id` has at least `count` replies. Returns `false` on timeout.
        func waitForReplies(id: String, count: Int = 1, timeout: Duration = .seconds(10)) async throws -> Bool {
            try await waitUntil(timeout: timeout) { ($0.repliesByID[id]?.count ?? 0) >= count }
        }

        /// Every reply so far, by `id`, in arrival order.
        var repliesByID: [String: [JSONValue]] { output.state.withLock { $0.repliesByID } }

        /// Every output line so far, `READY` included.
        var lines: [String] { output.state.withLock { $0.lines } }

        /// `OUT:` lines that are not a JSON object with a string `id`.
        var unparsedOutput: [String] { output.state.withLock { $0.unparsedOutput } }

        /// Sends `QUIT` and waits for the process to exit. Returns its exit status, or `nil` if it had to be
        /// terminated.
        @discardableResult
        func quit(timeout: Duration = .seconds(10)) async throws -> Int32? {
            sendLine("QUIT")
            return try await waitForExit(timeout: timeout)
        }

        /// Closes standard input and waits for the process to exit.
        @discardableResult
        func closeInput(timeout: Duration = .seconds(10)) async throws -> Int32? {
            try input.close()
            return try await waitForExit(timeout: timeout)
        }

        private func waitForExit(timeout: Duration) async throws -> Int32? {
            let clock = ContinuousClock()
            let deadline = clock.now + timeout
            while process.isRunning {
                if clock.now >= deadline {
                    process.terminate()
                    return nil
                }
                try await Task.sleep(for: .milliseconds(5))
            }
            return process.terminationStatus
        }

        private func waitUntil(timeout: Duration, _ condition: (State) -> Bool) async throws -> Bool {
            let clock = ContinuousClock()
            let deadline = clock.now + timeout
            while true {
                let (met, closed) = output.state.withLock { (condition($0), $0.closed) }
                if met { return true }
                if closed || clock.now >= deadline { return false }
                try await Task.sleep(for: .microseconds(200))
            }
        }
    }

    /// Where the servers are.
    enum ServerLocation {
        /// The Kotlin JVM conformance server's `run-server.sh`, from `JSBRIDGE_JVM_SERVER`; `nil` when not set.
        static var jvmServer: URL? {
            guard let path = ProcessInfo.processInfo.environment["JSBRIDGE_JVM_SERVER"], !path.isEmpty else {
                return nil
            }
            return URL(filePath: path)
        }

        /// Environment for the JVM server: UTF-8 standard input and output whatever the machine's locale is.
        static let jvmEnvironment = ["JAVA_TOOL_OPTIONS": "-Dfile.encoding=UTF-8"]

        /// The Swift `jsbridge-conformance-server` built next to the test bundle, or `JSBRIDGE_SWIFT_SERVER` when
        /// set.
        static func swiftServer() throws -> URL {
            if let path = ProcessInfo.processInfo.environment["JSBRIDGE_SWIFT_SERVER"], !path.isEmpty {
                return URL(filePath: path)
            }
            let productsDirectory = Bundle(for: BundleMarker.self).bundleURL.deletingLastPathComponent()
            let url = productsDirectory.appending(path: "jsbridge-conformance-server")
            guard FileManager.default.isExecutableFile(atPath: url.path) else {
                throw ServerProcess.Failure(
                    description: "jsbridge-conformance-server not found at \(url.path); build it with `swift build`")
            }
            return url
        }

        private final class BundleMarker {}
    }
#endif
