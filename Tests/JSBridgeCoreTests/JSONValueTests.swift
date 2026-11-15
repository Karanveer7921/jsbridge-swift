import Foundation
import Testing

@testable import JSBridgeCore

@Suite struct JSONParsingTests {
    @Test(arguments: [
        ("1", JSONValue.int(1)),
        ("-0", .int(0)),
        ("1.0", .double(1.0)),
        ("2.5", .double(2.5)),
        ("1e2", .double(100)),
        ("-1E-2", .double(-0.01)),
        ("9223372036854775807", .int(Int64.max)),
        ("-9223372036854775808", .int(Int64.min)),
        ("9223372036854775808", .double(9_223_372_036_854_775_808)),
        ("9007199254740993", .int(9_007_199_254_740_993)),
        ("true", .bool(true)),
        ("false", .bool(false)),
        ("null", .null),
        ("\"\"", .string("")),
        ("[]", .array([])),
        ("{}", .object(JSONObject())),
        ("  {\"a\" : [1, \"x\", null] }\n", ["a": [1, "x", nil]] as JSONValue),
    ])
    func parsesStandardJSON(text: String, expected: JSONValue) throws {
        #expect(try JSONValue.parse(text) == expected)
    }

    @Test(arguments: [
        "", " ", "{", "}", "[1,]", "{\"a\":1,}", "01", "1.", ".5", "-", "+1", "1e", "1e+", "tru", "nul", "[1 2]",
        "{\"a\" 1}", "{a:1}", "'x'", "\"\\x\"", "\"\\u12\"", "\"\\u12G4\"", "NaN", "Infinity", "-Infinity", "1 2",
        "[]]", "{}x", "{\"a\":1} trailing", "\"unterminated", "\"tab\there\"", "\"nl\nhere\"", "[", "{\"a\":",
    ])
    func rejectsMalformedJSON(text: String) {
        #expect(throws: JSONParseError.self) { try JSONValue.parse(text) }
    }

    @Test func numbersBeyondDoubleRangeAreRejected() {
        #expect(throws: JSONParseError(reason: .numberOutOfRange, offset: 1)) { try JSONValue.parse("[1e400]") }
    }

    @Test func lastDuplicateKeyWinsAtTheFirstPosition() throws {
        let value = try JSONValue.parse(#"{"a":1,"b":2,"a":3}"#)
        let object = try #require(value.objectValue)
        #expect(object.keys == ["a", "b"])
        #expect(object["a"] == 3)
        #expect(try value.serialized() == #"{"a":3,"b":2}"#)
    }

    @Test(arguments: [
        (#""a\"b\\c\/\u00e9\n""#, "a\"b\\c/é\n"),
        (#""\b\f\r\t""#, "\u{08}\u{0C}\r\t"),
        (#""\ud83d\ude00""#, "😀"),
        (#""\ud800""#, "\u{FFFD}"),
        (#""\ud800x""#, "\u{FFFD}x"),
        (#""\udc00""#, "\u{FFFD}"),
        (#""\ud800\u0041""#, "\u{FFFD}A"),
        ("\"é😀\"", "é😀"),
    ])
    func decodesStringEscapes(text: String, expected: String) throws {
        #expect(try JSONValue.parse(text) == .string(expected))
    }

    @Test func nestingLimitIsEnforcedWithoutRecursion() throws {
        let atLimit = "[".repeated(256) + "]".repeated(256)
        #expect(throws: Never.self) { try JSONValue.parse(atLimit) }
        let overLimit = "[".repeated(257) + "]".repeated(257)
        #expect(throws: JSONParseError.self) { try JSONValue.parse(overLimit) }

        let n = 100_000
        let hostile = "[".repeated(n) + "]".repeated(n)
        let reason = onSmallStack { () -> JSONParseError.Reason? in
            do throws(JSONParseError) {
                _ = try JSONValue.parse(hostile)
                return nil
            } catch {
                return error.reason
            }
        }
        #expect(reason == .nestingTooDeep)
    }
}

@Suite struct JSONWritingTests {
    @Test(arguments: [
        (JSONValue.double(2.5), "2.5"),
        (.double(1e21), "1.0E21"),
        (.double(0.0001), "1.0E-4"),
        (.double(1.0), "1"),
        (.double(-0.0), "0"),
        (.double(12_345_678.5), "1.23456785E7"),
        (.double(1e19), "1.0E19"),
        (.double(100), "100"),
        (.double(0.001), "0.001"),
        (.double(0.000_999), "9.99E-4"),
        (.double(1_234_567.0), "1234567"),
        (.double(1e7), "10000000"),
        (.double(9_999_999.5), "9999999.5"),
        (.double(10_000_000.5), "1.00000005E7"),
        (.double(5e-324), "4.9E-324"),
        (.double(1.797_693_134_862_315_7e308), "1.7976931348623157E308"),
        (.double(-2.5), "-2.5"),
        (.double(0.1 + 0.2), "0.30000000000000004"),
        (.double(123.456), "123.456"),
        (.double(1e-7), "1.0E-7"),
        (.double(9_223_372_036_854_775_808), "9.223372036854776E18"),
        (.double(-9_223_372_036_854_775_808), "-9223372036854775808"),
        (.double(282_879_384_806_159_008), "282879384806159008"),
        (.int(9_007_199_254_740_993), "9007199254740993"),
        (.int(-42), "-42"),
    ])
    func writesNumbersLikeKotlin(value: JSONValue, expected: String) throws {
        #expect(try value.serialized() == expected)
    }

    @Test func echoedJSONIsNormalisedLikeKotlin() throws {
        // Same input as a capture from the Kotlin host's echo of arbitrary JSON.
        let input = #"{"a":1e21,"b":0.0001,"c":1.0,"d":-0.0,"e":12345678.5,"h":1e19,"i":100,"j":0.001,"k":1234567.0}"#
        let expected = #"{"a":1.0E21,"b":1.0E-4,"c":1,"d":0,"e":1.23456785E7,"h":1.0E19,"i":100,"j":0.001,"k":1234567}"#
        #expect(try JSONValue.parse(input).serialized() == expected)
    }

    @Test func escapesStringsPerRFC8259() throws {
        let value = JSONValue.string("\"\\\n\r\t\u{08}\u{0C}\u{01}\u{1F}/é\u{2028}😀\u{7F}")
        #expect(try value.serialized() == #""\"\\\n\r\t\b\f\u0001\u001f/é"# + "\u{2028}😀\u{7F}\"")
    }

    @Test func writesCompactJSONInInsertionOrder() throws {
        let value: JSONValue = [
            "type": "reply", "id": "x", "list": [1, 2.5, "s", nil, true], "empty": [:], "none": [],
        ]
        #expect(
            try value.serialized() == #"{"type":"reply","id":"x","list":[1,2.5,"s",null,true],"empty":{},"none":[]}"#)
    }

    @Test(arguments: [Double.nan, .infinity, -.infinity])
    func refusesNonFiniteNumbers(value: Double) {
        let error = bridgeError { try JSONValue.array([.int(1), .object(["x": .double(value)])]).serialized() }
        #expect(error?.code == BridgeErrorCode.serializationError)
        #expect(
            error?.message.hasSuffix("cannot be sent over the bridge: NaN and Infinity are not valid JSON.") == true)
    }

    @Test func writesDeepValuesWithoutRecursion() throws {
        // Building and releasing a deep value is recursive in Swift (that is why incoming messages are
        // depth-checked before parsing), so it happens on a large stack; only the writing runs on a tiny one.
        let depth = 5_000
        let written = onSmallStack(bytes: 16 << 20) { () -> String? in
            var value = JSONValue.int(1)
            for _ in 0..<depth { value = .array([value]) }
            let deep = value
            return withExtendedLifetime(deep) { onSmallStack(bytes: 64 * 1024) { try? deep.serialized() } ?? nil }
        }
        let text = try #require(written ?? nil)
        #expect(text == "[".repeated(depth) + "1" + "]".repeated(depth))
    }

    @Test func roundTripsThroughText() throws {
        let text = #"{"s":"\u0000é","n":[0,-1,2.5,1.0E-4],"o":{"nested":{"deeper":[true,false,null]}}}"#
        let value = try JSONValue.parse(text)
        #expect(try JSONValue.parse(try value.serialized()) == value)
    }
}

@Suite struct JSONValueAPITests {
    @Test func objectEqualityIgnoresKeyOrder() throws {
        #expect(try JSONValue.parse(#"{"a":1,"b":2}"#) == JSONValue.parse(#"{"b":2,"a":1}"#))
        #expect(JSONValue.int(1) != JSONValue.double(1))
    }

    @Test func accessors() {
        let value: JSONValue = ["a": [1, "x"], "b": true]
        #expect(value["a"]?[1]?.stringValue == "x")
        #expect(value["a"]?[0]?.doubleValue == 1)
        #expect(value["b"]?.boolValue == true)
        #expect(value["missing"] == nil)
        #expect(value[0] == nil)
    }

    @Test func removingAKeyKeepsTheOthersInOrder() {
        var object: JSONObject = ["a": 1, "b": 2, "c": 3]
        object["b"] = nil
        #expect(object.keys == ["a", "c"])
        #expect(object.count == 2)
    }

    @Test func isCodableWithFoundationCoders() throws {
        let value: JSONValue = ["a": [1, 2.5, "s", nil, true]]
        let data = try JSONEncoder().encode(value)
        #expect(try JSONDecoder().decode(JSONValue.self, from: data) == value)
    }
}
