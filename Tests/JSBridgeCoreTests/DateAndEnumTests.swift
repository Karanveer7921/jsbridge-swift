import Foundation
import Testing

@testable import JSBridgeCore

@Suite struct DateTests {
    /// Accepted input and the instant it denotes, written back in this host's output format. Values were
    /// checked against the Kotlin host (which keeps sub-millisecond digits that a `Date` drops).
    @Test(arguments: [
        ("2026-08-22T09:00:00.000Z", "2026-08-22T09:00:00Z"),
        ("2026-08-22T09:00:00Z", "2026-08-22T09:00:00Z"),
        ("2026-08-22t09:00:00z", "2026-08-22T09:00:00Z"),
        ("2024-02-29T00:00Z", "2024-02-29T00:00:00Z"),
        ("2026-08-22T09:00:00+02:00", "2026-08-22T07:00:00Z"),
        ("2026-08-22T09:00:00+02:30", "2026-08-22T06:30:00Z"),
        ("2026-08-22T09:00:00-00:00", "2026-08-22T09:00:00Z"),
        ("2026-08-22T09:00:00+18:00", "2026-08-21T15:00:00Z"),
        ("2026-08-22T09:00+02:00", "2026-08-22T07:00:00Z"),
        ("2026-08-22T09:00:00.5Z", "2026-08-22T09:00:00.500Z"),
        ("2026-08-22T09:00:00.25Z", "2026-08-22T09:00:00.250Z"),
        ("2026-08-22T09:00:00.999999Z", "2026-08-22T09:00:00.999Z"),
        ("2026-08-22T09:00:00.123456789Z", "2026-08-22T09:00:00.123Z"),
        ("1969-12-31T23:59:59.9995Z", "1969-12-31T23:59:59.999Z"),
        ("1970-01-01T00:00:00Z", "1970-01-01T00:00:00Z"),
        ("0000-01-01T00:00:00Z", "0000-01-01T00:00:00Z"),
        ("9999-12-31T23:59:59.999Z", "9999-12-31T23:59:59.999Z"),
        ("2026-08-22T23:59:60Z", "2026-08-22T23:59:59Z"),
        ("2026-08-22T24:00:00Z", "2026-08-23T00:00:00Z"),
    ])
    func acceptsISO8601(input: String, output: String) throws {
        let date = try decode(Date.self, "\"\(input)\"")
        #expect(try BridgeValueEncoder().encode(date) == .string(output))
    }

    @Test(arguments: [
        "2026-08-22T09:00:00", "2026-08-22", "2026-08-22T09:00:00+0200", "2026-08-22T09:00:00+19:00",
        "2026-02-29T00:00:00Z", "2026-8-22T09:00:00Z", "2026-08-22T09:60:00Z", "2026-08-22T25:00:00Z",
        "2026-08-22T24:00:01Z", "2026-13-01T00:00:00Z", "2026-08-32T00:00:00Z", "2026-08-22T09:00:00.1234567891Z",
        "2026-08-22T09:00:00.Z", "2026-08-22T09:00:00+02:00:00", "2026-08-22 09:00:00Z", " 2026-08-22T09:00:00Z",
        "2026-08-22T09:00:00Zx", "",
    ])
    func rejectsOtherStrings(input: String) {
        let error = bridgeError { try decode(Date.self, "\"\(input)\"") }
        #expect(error?.message == "'\(input)' is not a valid ISO-8601 date-time for Date")
    }

    @Test(arguments: ["1000", "true", "null", "[]"])
    func rejectsNonStrings(input: String) {
        #expect(bridgeError { try decode(Date.self, input) }?.code == BridgeErrorCode.invalidRequest)
    }

    @Test(arguments: [
        (0.0, "1970-01-01T00:00:00Z"),
        (30.0, "1970-01-01T00:00:30Z"),
        (1.25, "1970-01-01T00:00:01.250Z"),
        (1.2509, "1970-01-01T00:00:01.250Z"),
        (1.001, "1970-01-01T00:00:01.001Z"),
        (-0.0005, "1969-12-31T23:59:59.999Z"),
        (1_787_389_200, "2026-08-22T09:00:00Z"),
        (253_402_300_800, "+10000-01-01T00:00:00Z"),
    ])
    func writesZeroOrThreeFractionDigits(seconds: Double, expected: String) throws {
        #expect(try BridgeValueEncoder().encode(Date(timeIntervalSince1970: seconds)) == .string(expected))
    }

    @Test func millisecondsRoundTrip() throws {
        for millis in stride(from: Int64(-5_000), through: 5_000, by: 7) {
            let text = ISO8601.format(millis: 1_787_389_200_000 + millis)
            #expect(ISO8601.parseMillis(text) == 1_787_389_200_000 + millis)
            let date = try #require(ISO8601.parse(text))
            #expect(ISO8601.format(date) == text)
        }
    }
}

@Suite struct EnumTests {
    @Test func parameterLevelEnumsAcceptWireAndCaseNames() throws {
        #expect(try decode(AccountStatus.self, "\"suspended\"") == .suspendedByAdmin)
        #expect(try decode(AccountStatus.self, "\"suspendedByAdmin\"") == .suspendedByAdmin)
        #expect(try decode(AccountStatus.self, "\"ACTIVE\"") == .active)
        #expect(try decode(AccountStatus.self, "\"active\"") == .active)
        #expect(try decode([AccountStatus].self, "[\"suspendedByAdmin\",\"ACTIVE\"]") == [.suspendedByAdmin, .active])
        #expect(try decode([String: AccountStatus].self, #"{"a":"suspendedByAdmin"}"#) == ["a": .suspendedByAdmin])
        #expect(try decode([AccountStatus: Int32].self, #"{"suspendedByAdmin":1}"#) == [.suspendedByAdmin: 1])
    }

    @Test(arguments: ["\"bogus\"", "\"Active\"", "5", "true"])
    func unknownNamesAreRejected(text: String) {
        let error = bridgeError { try decode(AccountStatus.self, text) }
        #expect(error?.code == BridgeErrorCode.invalidRequest)
        #expect(error?.message.hasSuffix("is not a valid AccountStatus (expected one of ACTIVE, suspended)") == true)
    }

    @Test func messageNamesTheRejectedValue() {
        let error = bridgeError { try decode(AccountStatus.self, "\"bogus\"") }
        #expect(error?.message == "'bogus' is not a valid AccountStatus (expected one of ACTIVE, suspended)")
    }

    @Test func dtoEnumFieldsAcceptOnlyWireNames() throws {
        let wire = #"{"user_id":"u","tags":[],"status":"suspended"}"#
        #expect(try decode(AccountProfile.self, wire).status == .suspendedByAdmin)
        let caseName = #"{"user_id":"u","tags":[],"status":"suspendedByAdmin"}"#
        #expect(bridgeError { try decode(AccountProfile.self, caseName) }?.code == BridgeErrorCode.invalidRequest)
        let lowerCase = #"{"user_id":"u","tags":[],"status":"active"}"#
        #expect(bridgeError { try decode(AccountProfile.self, lowerCase) }?.code == BridgeErrorCode.invalidRequest)
    }

    @Test func outputUsesTheWireName() throws {
        let encoder = BridgeValueEncoder()
        #expect(try encoder.encode(AccountStatus.suspendedByAdmin) == "suspended")
        #expect(try encoder.encode([AccountStatus.suspendedByAdmin: 1]) == ["suspended": 1])
        let profile = AccountProfile(userId: "u1", tags: ["admin"], status: .active, note: nil)
        #expect(try encoder.encode(profile).serialized() == #"{"user_id":"u1","tags":["admin"],"status":"ACTIVE"}"#)
    }
}
