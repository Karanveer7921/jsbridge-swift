#if os(macOS)
    import Foundation
    import JSBridgeCore

    /// One request of a corpus file, with the reply the Kotlin host gave when the file was captured (`nil`: no reply).
    struct CorpusEntry: Sendable {
        let file: String
        let line: Int
        let label: String
        let request: String
        let recordedReply: JSONValue?

        /// The id the replies to this request carry: from the recorded reply, else the first `"id":"…"` in the text
        /// (also for text that is not strict JSON, which the Kotlin host may still read).
        var id: String? {
            if let id = recordedReply?["id"]?.stringValue { return id }
            guard let match = request.firstMatch(of: /"id"\s*:\s*"([^"\\]+)"/) else { return nil }
            return String(match.1)
        }

        var location: String { "\(file):\(line) \(label)" }
    }

    /// The request corpora fed to both servers. Each file is replayed in order on a fresh pair of servers, as when
    /// its Kotlin replies were captured.
    enum Corpus {
        /// The protocol's golden vectors (captured from the Kotlin host).
        static let goldenVectors = "golden-vectors.jsonl"
        /// Further requests to every sample member (captured from the Kotlin JVM server).
        static let sampleProbes = "sample-probes.jsonl"
        /// Value-decoding edge cases, hostile but answerable shapes, unanswerable input, and the cases that show the
        /// known differences between the hosts (captured from the Kotlin JVM server).
        static let edgeCases = "edge-cases.jsonl"

        static let allFiles = [goldenVectors, sampleProbes, edgeCases]

        static func load(_ file: String) throws -> [CorpusEntry] {
            let text = try String(contentsOf: try url(of: file), encoding: .utf8)
            var entries: [CorpusEntry] = []
            for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
            where !line.isEmpty {
                let object = try JSONValue.parse(String(line))
                guard let request = object["request"]?.stringValue, let reply = object["reply"] else {
                    throw ServerProcess.Failure(description: "\(file):\(index + 1): needs \"request\" and \"reply\"")
                }
                let label = object["case"]?.stringValue ?? object["vector"]?.stringValue ?? ""
                // `JSONValue` is expressible by `nil`, so spell out the optional: JSON null means "no reply".
                let recordedReply: JSONValue? = reply.isNull ? .none : reply
                entries.append(
                    CorpusEntry(
                        file: file,
                        line: index + 1,
                        label: label,
                        request: request,
                        recordedReply: recordedReply
                    ))
            }
            return entries
        }

        /// The vectors and probes live with the core tests (they also replay them in process); the edge cases are
        /// a resource of this target.
        static func url(of file: String) throws -> URL {
            if file == edgeCases {
                guard
                    let url = Bundle.module.url(
                        forResource: "edge-cases", withExtension: "jsonl", subdirectory: "Corpus")
                else { throw ServerProcess.Failure(description: "edge-cases.jsonl is missing from the test bundle") }
                return url
            }
            return URL(filePath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appending(path: "JSBridgeCoreTests/Vectors/\(file)")
        }
    }

    /// Replays a corpus on a server.
    ///
    /// The requests are sent one at a time, in file order: a request that has a reply is followed only after that
    /// reply arrived, so a request that depends on an earlier one (`set` then `get`, `setUser` then `getUser`) sees
    /// its effect. Requests without a reply are not waited for. Text that is not standard JSON (which only the Kotlin
    /// host reads) is waited for briefly. At the end, the driver waits a little longer for stray replies, then
    /// stops the server.
    enum Replay {
        static let replyTimeout: Duration = .seconds(10)
        static let nonStandardJSONTimeout: Duration = .seconds(1)
        static let strayReplyWait: Duration = .milliseconds(300)

        static func run(_ entries: [CorpusEntry], on server: ServerProcess) async throws -> [String: [JSONValue]] {
            for entry in entries {
                let id = entry.id
                let before = id.map { server.repliesByID[$0]?.count ?? 0 } ?? 0
                server.send(entry.request)
                if entry.recordedReply != nil, let id {
                    let timeout = RequestTraits(entry.request).isNotStandardJSON ? nonStandardJSONTimeout : replyTimeout
                    _ = try await server.waitForReplies(id: id, count: before + 1, timeout: timeout)
                }
            }
            try await Task.sleep(for: strayReplyWait)
            let replies = server.repliesByID
            try await server.quit()
            return replies
        }
    }
#endif
