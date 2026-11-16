#if os(macOS)
    import Foundation
    import JSBridgeCore
    import Testing

    /// The request-level differential between the Kotlin host and the Swift host.
    ///
    /// Each corpus file is fed to a fresh Kotlin JVM conformance server and a fresh Swift conformance server, one
    /// request at a time in file order (see `Replay`). The replies are sorted by request id, normalised and compared
    /// (see `ReplyComparison`). Every difference must be one of the accepted differences (`AcceptedDifference`);
    /// the test prints how many requests hit each one.
    ///
    /// Needs Java 17 or later and the JVM conformance server. Run it with:
    ///
    ///     JSBRIDGE_JVM_SERVER=/path/to/jvm-conformance-server/run-server.sh \
    ///         swift test --filter JSBridgeConformanceTests
    ///
    /// Without `JSBRIDGE_JVM_SERVER` the live comparison is skipped; the Swift server is still compared with the
    /// recorded Kotlin replies (`ConformanceServerTests`).
    @Suite("Cross-host differential")
    struct CrossHostDifferentialTests {
        static let jvmServerHint = "set JSBRIDGE_JVM_SERVER to the JVM conformance server's run-server.sh"

        @Test(
            .enabled(if: ServerLocation.jvmServer != nil, Comment(rawValue: jvmServerHint)), arguments: Corpus.allFiles)
        func swiftRepliesMatchKotlinReplies(file: String) async throws {
            let entries = try Corpus.load(file)
            let jvmServer = try #require(ServerLocation.jvmServer)
            async let kotlinServer = ServerProcess(
                name: "kotlin", executable: jvmServer, environment: ServerLocation.jvmEnvironment)
            async let swiftServer = ServerProcess(name: "swift", executable: try ServerLocation.swiftServer())
            let (kotlinProcess, swiftProcess) = try await (kotlinServer, swiftServer)
            async let kotlinReplies = Replay.run(entries, on: kotlinProcess)
            async let swiftReplies = Replay.run(entries, on: swiftProcess)
            let (kotlin, swift) = try await (kotlinReplies, swiftReplies)

            let result = DifferentialResult(entries: entries, kotlin: kotlin, swift: swift)
            print("[Kotlin JVM server vs Swift server] \(file): \(result.summary)")
            #expect(result.mismatches.isEmpty, "\(result.mismatches.joined(separator: "\n"))")
            #expect(kotlinProcess.unparsedOutput.isEmpty && swiftProcess.unparsedOutput.isEmpty)

            // The recorded replies (used without Java) must still be what the JVM server answers.
            let stale = entries.filter { entry in
                let live = entry.id.flatMap { kotlin[$0]?.first }
                return live.map { ReplyComparison.normalised($0, fromKotlin: true) }
                    != entry.recordedReply.map { ReplyComparison.normalised($0, fromKotlin: true) }
            }
            #expect(
                stale.isEmpty,
                "recorded Kotlin replies differ from the JVM server; recapture them: \(stale.map(\.location))")
        }
    }
#endif
