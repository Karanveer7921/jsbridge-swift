import Foundation
import Testing

@testable import JSBridgeCore

/// One captured request/reply pair from the Kotlin host.
struct GoldenVector: Sendable, CustomTestStringConvertible {
    enum Classification: String, Sendable {
        case valid
        case invalid
        case ignored
    }

    let line: Int
    let name: String
    let request: String
    let reply: JSONValue?

    var testDescription: String { "line \(line): \(name)" }

    /// What the codec must decide for `request`, derived from the captured reply: no reply means ignored; an
    /// `INVALID_REQUEST` whose message reports the request itself as invalid (`Invalid '<op>' request: …`) means
    /// the envelope phase rejected it; anything else (even an argument error) is a valid request.
    var expected: Classification {
        guard let reply else { return .ignored }
        if case .string(let operation)? = reply["operation"],
            reply["error"]?["code"] == .string(BridgeErrorCode.invalidRequest),
            case .string(let message)? = reply["error"]?["message"],
            message.hasPrefix("Invalid '\(operation)' request:")
        {
            return .invalid
        }
        return .valid
    }

    static func loadAll() throws -> [GoldenVector] {
        let url = try #require(
            Bundle.module.url(forResource: "golden-vectors", withExtension: "jsonl", subdirectory: "Vectors"))
        let text = try String(contentsOf: url, encoding: .utf8)
        var vectors: [GoldenVector] = []
        for (offset, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
        where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            let entry = try JSONValue.parse(String(line))
            let name = try #require(entry["vector"]?.stringValue)
            let request = try #require(entry["request"]?.stringValue)
            var reply = entry["reply"]
            if reply?.isNull == true { reply = nil }
            vectors.append(GoldenVector(line: offset + 1, name: name, request: request, reply: reply))
        }
        return vectors
    }
}

@Suite(.serialized) struct GoldenVectorTests {
    static let vectors: [GoldenVector] = (try? GoldenVector.loadAll()) ?? []

    @Test func allVectorsAreLoaded() throws {
        #expect(try GoldenVector.loadAll().count == 47)
        #expect(Self.vectors.count == 47)
    }

    /// Replays each captured request through the codec, one at a time in file order.
    @Test(.serialized, arguments: vectors)
    func requestIsClassifiedLikeKotlin(vector: GoldenVector) throws {
        let result = BridgeCodec.default.decodeRequest(vector.request)
        switch (vector.expected, result) {
        case (.ignored, .ignored):
            break
        case (.valid, .valid(let request)):
            let reply = try #require(vector.reply)
            #expect(reply["id"] == .string(request.id))
            #expect(reply["operation"] == .string(request.operation.rawValue))
        case (.invalid, .invalid(let id, let operation, let message)):
            let expectedReply = try #require(vector.reply)
            let reply = BridgeReply.invalidRequest(id: id, operation: operation, message: message)
            var actual = try JSONValue.parse(try BridgeCodec.default.encodeReply(reply))
            var expected = expectedReply
            // Messages are informative; compare everything else structurally.
            actual = Self.withoutErrorMessage(actual)
            expected = Self.withoutErrorMessage(expected)
            #expect(actual == expected)
        default:
            Issue.record("expected \(vector.expected.rawValue), got \(result)")
        }
    }

    /// The codec writes the captured replies' JSON back identically (key order aside), which covers the number
    /// and string forms the Kotlin host produced.
    @Test(.serialized, arguments: vectors.filter { $0.reply != nil })
    func capturedReplyRoundTrips(vector: GoldenVector) throws {
        let reply = try #require(vector.reply)
        #expect(try JSONValue.parse(try reply.serialized()) == reply)
    }

    static func withoutErrorMessage(_ value: JSONValue) -> JSONValue {
        guard case .object(var object) = value, case .object(var error)? = object["error"] else { return value }
        error["message"] = nil
        object["error"] = .object(error)
        return .object(object)
    }
}
