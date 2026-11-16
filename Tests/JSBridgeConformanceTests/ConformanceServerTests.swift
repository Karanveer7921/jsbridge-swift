#if os(macOS)
    import Foundation
    import JSBridgeCore
    import Testing

    /// The Swift conformance server on its own (no Java needed): its line protocol, and its replies to every
    /// corpus file compared with the Kotlin replies recorded in the file.
    @Suite("Swift conformance server")
    struct ConformanceServerTests {
        static let platformRequest =
            #"{"type":"request","operation":"invoke","id":"ID","payload":{"path":"platform","args":[]}}"#

        static func platform(id: String) -> String { platformRequest.replacing("ID", with: id) }

        @Test func speaksTheLineProtocolOfTheJVMServer() async throws {
            let server = try await ServerProcess(name: "swift", executable: try ServerLocation.swiftServer())
            server.sendLine("hello")  // not a command: ignored
            server.sendLine("OUT:" + Self.platform(id: "out"))  // only IN: lines are input
            server.sendLine("in:" + Self.platform(id: "lowercase"))  // the prefix is case-sensitive
            server.sendLine("IN:not json")  // ignored by the host: no output
            server.sendLine("  IN:" + Self.platform(id: "trimmed") + " \t")  // lines are trimmed
            server.sendLine("IN:" + Self.platform(id: "crlf") + "\r")
            server.sendLine("quit")  // QUIT is case-sensitive
            server.send(Self.platform(id: "after-quit-lowercase"))
            #expect(try await server.waitForReplies(id: "trimmed"))
            #expect(try await server.waitForReplies(id: "crlf"))
            #expect(try await server.waitForReplies(id: "after-quit-lowercase"))
            let status = try await server.quit()
            #expect(status == 0)

            let lines = server.lines
            #expect(lines.first == "READY")
            #expect(lines.dropFirst().allSatisfy { $0.hasPrefix("OUT:") })
            #expect(Set(server.repliesByID.keys) == ["trimmed", "crlf", "after-quit-lowercase"])
            #expect(server.unparsedOutput.isEmpty)
            let reply = try #require(server.repliesByID["trimmed"]?.first)
            #expect(reply["result"]?.stringValue == "JVM Sample Engine (NodeJS / Desktop Interop)")
        }

        @Test func endOfInputStopsTheServer() async throws {
            let server = try await ServerProcess(name: "swift", executable: try ServerLocation.swiftServer())
            server.send(Self.platform(id: "p"))
            #expect(try await server.waitForReplies(id: "p"))
            #expect(try await server.closeInput() == 0)
        }

        @Test func repliesArePrintedOnePerLineAsTheyComplete() async throws {
            let server = try await ServerProcess(name: "swift", executable: try ServerLocation.swiftServer())
            let ids = (0..<200).map { "c\($0)" }
            for id in ids { server.send(Self.platform(id: id)) }
            for id in ids { #expect(try await server.waitForReplies(id: id)) }
            try await server.quit()
            #expect(server.lines.count == ids.count + 1)
            #expect(server.repliesByID.values.allSatisfy { $0.count == 1 })
        }

        /// Every request id of a file that gets a reply is unique, so replies can be matched by id.
        @Test(arguments: Corpus.allFiles)
        func answeredRequestsHaveUniqueIDs(file: String) throws {
            let ids = try Corpus.load(file).filter { $0.recordedReply != nil }.compactMap(\.id)
            #expect(Set(ids).count == ids.count)
        }

        /// The Swift server's replies against the Kotlin replies recorded in the corpus, with the same rules as the
        /// live comparison. Recorded replies are refreshed with `Scripts/capture-kotlin-replies.py`.
        @Test(arguments: Corpus.allFiles)
        func repliesMatchTheRecordedKotlinReplies(file: String) async throws {
            let entries = try Corpus.load(file)
            let server = try await ServerProcess(name: "swift", executable: try ServerLocation.swiftServer())
            let swift = try await Replay.run(entries, on: server)
            var recorded: [String: [JSONValue]] = [:]
            for entry in entries {
                if let reply = entry.recordedReply, let id = entry.id { recorded[id, default: []].append(reply) }
            }
            let result = DifferentialResult(entries: entries, kotlin: recorded, swift: swift)
            print("[recorded Kotlin replies vs Swift server] \(file): \(result.summary)")
            #expect(result.mismatches.isEmpty, "\(result.mismatches.joined(separator: "\n"))")
        }
    }
#endif
