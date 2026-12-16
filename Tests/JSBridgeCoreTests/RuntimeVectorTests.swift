import Foundation
import JSBridgeSampleBridges
import Testing

@testable import JSBridgeCore

/// Replays the captured Kotlin vectors through `BridgeRuntime.handle(rawMessage:)` with the Swift sample bridges.
///
/// Each vector runs against a fresh runtime that has first replayed every earlier vector in file order, so
/// vectors that depend on an earlier one (`set limits` then `get limits`, `setUser` then `getUser`) see the
/// same state as in the captured run.
///
/// Comparison: both replies are parsed and compared as trees, except that
/// * `error.message` is compared by prefix: the Kotlin message up to the first of `": "` (inclusive),
///   `" of type "` (type names differ: `List<String>` versus `Array<String>`) or the Kotlin-specific note
///   `" (JS null/undefined"`; messages with none of these must match exactly;
/// * `result.bridgeVersion` is informative (must be a string);
/// * the `init` capability list must equal the Kotlin list without `typed:unserializable`, which has no Swift
///   equivalent.
@Suite struct RuntimeVectorTests {
    static let vectors: [GoldenVector] = (try? GoldenVector.loadAll()) ?? []

    /// Capabilities of the Kotlin sample that the Swift sample does not have.
    static let kotlinOnlyPaths: Set<String> = ["typed:unserializable"]

    @Test func allVectorsAreLoaded() {
        #expect(Self.vectors.count == 47)
    }

    @Test(arguments: vectors)
    func replyMatchesKotlin(vector: GoldenVector) async throws {
        let runtime = try await SampleBridges.makeRuntime()
        for earlier in Self.vectors.prefix(while: { $0.line != vector.line }) {
            _ = await runtime.handle(rawMessage: earlier.request)
        }
        let actual = await runtime.handle(rawMessage: vector.request)

        guard let expected = vector.reply else {
            #expect(actual == nil, "ignored input must get no reply")
            return
        }
        let reply = try json(try #require(actual, "expected a reply"))
        let (actualTree, actualMessage) = Self.normalised(reply, kotlinOnlyPaths: [])
        let (expectedTree, expectedMessage) = Self.normalised(expected, kotlinOnlyPaths: Self.kotlinOnlyPaths)
        #expect(actualTree == expectedTree)
        if let expectedMessage {
            let message = try #require(actualMessage, "reply has no error message")
            let prefix = Self.comparablePrefix(of: expectedMessage)
            #expect(message.hasPrefix(prefix), "message \"\(message)\" does not start with \"\(prefix)\"")
        }
        if case .object(let result)? = reply["result"], result["capabilities"] != nil {
            #expect(result["bridgeVersion"]?.stringValue != nil)
        }
    }

    /// Further requests to every sample member, answered by the Kotlin JVM sample server (replayed in order on one
    /// runtime, compared with the same rule). They pin the sample adapters to the Kotlin sample's behaviour.
    @Test func sampleProbesMatchKotlin() async throws {
        let url = try #require(
            Bundle.module.url(forResource: "sample-probes", withExtension: "jsonl", subdirectory: "Vectors"))
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        #expect(lines.count == 74)
        let runtime = try await SampleBridges.makeRuntime()
        for line in lines {
            let entry = try JSONValue.parse(String(line))
            let request = try #require(entry["request"]?.stringValue)
            let expected = try #require(entry["reply"])
            let reply = try json(try #require(await runtime.handle(rawMessage: request), "no reply to \(request)"))
            let (actualTree, actualMessage) = Self.normalised(reply, kotlinOnlyPaths: [])
            let (expectedTree, expectedMessage) = Self.normalised(expected, kotlinOnlyPaths: Self.kotlinOnlyPaths)
            #expect(actualTree == expectedTree, "\(request)")
            if let expectedMessage {
                let prefix = Self.comparablePrefix(of: expectedMessage)
                #expect(actualMessage?.hasPrefix(prefix) == true, "\(actualMessage ?? "nil") vs \(prefix)")
            }
        }
    }

    /// The init capability list is exactly the Kotlin sample's, in order, minus Kotlin-only entries.
    @Test func capabilityOrderMatchesKotlin() async throws {
        let kotlin = try #require(Self.vectors.first?.reply?["result"]?["capabilities"]?.arrayValue)
        let expected = kotlin.filter { !Self.kotlinOnlyPaths.contains($0["path"]?.stringValue ?? "") }
        let runtime = try await SampleBridges.makeRuntime()
        #expect(runtime.capabilities.map(\.jsonValue) == expected)
    }

    /// The part of a Kotlin message the Swift message must start with (see the suite comment).
    static func comparablePrefix(of message: String) -> String {
        let cuts = [
            message.range(of: ": ").map(\.upperBound),
            message.range(of: " of type ").map(\.lowerBound),
            message.range(of: " (JS null/undefined").map(\.lowerBound),
        ]
        guard let cut = cuts.compactMap({ $0 }).min() else { return message }
        return String(message[..<cut])
    }

    /// The reply without `error.message`, `result.bridgeVersion` and the listed capabilities, plus the message.
    static func normalised(_ reply: JSONValue, kotlinOnlyPaths: Set<String>) -> (JSONValue, String?) {
        guard case .object(var object) = reply else { return (reply, nil) }
        var message: String?
        if case .object(var error)? = object["error"] {
            message = error["message"]?.stringValue
            error["message"] = nil
            object["error"] = .object(error)
        }
        if case .object(var result)? = object["result"], case .array(let capabilities)? = result["capabilities"] {
            result["bridgeVersion"] = nil
            result["capabilities"] = .array(
                capabilities.filter { !kotlinOnlyPaths.contains($0["path"]?.stringValue ?? "") })
            object["result"] = .object(result)
        }
        return (.object(object), message)
    }
}
