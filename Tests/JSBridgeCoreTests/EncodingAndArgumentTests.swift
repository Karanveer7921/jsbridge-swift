import Foundation
import JSBridgeSampleBridges
import Testing

@testable import JSBridgeCore

@Suite struct ValueEncodingTests {
    let encoder = BridgeValueEncoder()

    @Test func encodesScalars() throws {
        #expect(try encoder.encode("s") == "s")
        #expect(try encoder.encode(true) == true)
        #expect(try encoder.encode(Int32(-3)) == .int(-3))
        #expect(try encoder.encode(UInt64.max) == .double(Double(UInt64.max)))
        #expect(try encoder.encode(2.5) == .double(2.5))
        #expect(try encoder.encode(URL(string: "https://example.com/a?b=1")) == "https://example.com/a?b=1")
        #expect(try encoder.encode(JSONValue.int(9_007_199_254_740_993)) == .int(9_007_199_254_740_993))
    }

    @Test func floatsUseTheirOwnShortestText() throws {
        #expect(try encoder.encode(Float(0.1)).serialized() == "0.1")
        #expect(try encoder.encode(Float(1.5e-5)).serialized() == "1.5E-5")
        #expect(try encoder.encode(Float(3)).serialized() == "3")
        #expect(try encoder.encode([Float(0.2), 0.3]).serialized() == "[0.2,0.3]")
    }

    @Test(arguments: [Double.nan, .infinity, -.infinity])
    func nonFiniteNumbersAreSerializationErrors(value: Double) {
        let error = bridgeError { try encoder.encode(["x": value]) }
        #expect(error?.code == BridgeErrorCode.serializationError)
        #expect(bridgeError { try encoder.encode(Float(value)) }?.code == BridgeErrorCode.serializationError)
    }

    @Test func nanMessageMatchesKotlin() {
        let error = bridgeError { try encoder.encode(Double.nan) }
        #expect(error?.message == "NaN cannot be sent over the bridge: NaN and Infinity are not valid JSON.")
    }

    @Test func nilDTOFieldsAreOmittedButTopLevelNilIsNull() throws {
        let profile = AccountProfile(userId: "u", tags: [], status: .active, note: nil)
        #expect(try encoder.encode(profile)["note"] == nil)
        #expect(try encoder.encode(String?.none) == .null)
        #expect(try encoder.encode([String?.none, "a"]) == [nil, "a"])
    }

    @Test func dictionaryKeysBecomeStrings() throws {
        #expect(try encoder.encode([1: "a", 2: "b"]) == ["1": "a", "2": "b"])
        #expect(try encoder.encode(["k": [1, 2]]) == ["k": [1, 2]])
    }

    @Test func encodesNestedDTOs() throws {
        let page = Page(items: [User(name: "A", age: 3)], total: 1)
        #expect(try encoder.encode(page).serialized() == #"{"items":[{"name":"A","age":3}],"total":1}"#)
        let date = try #require(ISO8601.parse("2026-08-22T09:00:30Z"))
        let measured = Measurements(ratio: 0.5, small: 0.1, flag: false, when: date)
        let expected = #"{"ratio":0.5,"small":0.1,"flag":false,"when":"2026-08-22T09:00:30Z"}"#
        #expect(try encoder.encode(measured).serialized() == expected)
    }

    @Test func roundTripsThroughTheDecoder() throws {
        let profile = AccountProfile(userId: "u", tags: ["a", "b"], status: .suspendedByAdmin, note: "n")
        let decoded = try BridgeValueDecoder().decode(AccountProfile.self, from: try encoder.encode(profile))
        #expect(decoded == profile)
    }

    @Test func codecResults() throws {
        let codec = BridgeCodec.default
        #expect(codec.result(()) == .void)
        #expect(try codec.result(String?.none) == .value(.null))
        #expect(try codec.result("x") == .value("x"))
        #expect(bridgeError { try codec.result(Double.nan) }?.code == BridgeErrorCode.serializationError)
    }
}

@Suite struct ArgumentTests {
    let codec = BridgeCodec.default

    @Test func missingAndNullRequiredArgumentsAreReported() throws {
        let missing = bridgeError { try codec.arguments([]).decode(String.self, at: 0, name: "name") }
        #expect(missing?.code == BridgeErrorCode.invalidRequest)
        #expect(missing?.message.hasPrefix("Missing required argument 'name' (#0) of type String.") == true)
        let null = bridgeError { try codec.arguments([nil, "?"]).decode(String.self, at: 0, name: "name") }
        #expect(null?.message.hasPrefix("Missing required argument 'name' (#0) of type String.") == true)
        let any = bridgeError { try codec.arguments([nil]).decode(JSONValue.self, at: 0, name: "value") }
        #expect(any?.code == BridgeErrorCode.invalidRequest)
    }

    @Test func optionalArgumentsBecomeNil() throws {
        #expect(try codec.arguments([]).decode(String?.self, at: 0, name: "a") == nil)
        #expect(try codec.arguments([nil]).decode(JSONValue?.self, at: 0, name: "a") == nil)
        #expect(try codec.arguments([5]).decode(String?.self, at: 0, name: "a") == "5")
    }

    @Test func invalidArgumentsNameTheParameter() {
        let error = bridgeError { try codec.arguments([[1, 2.5]]).decode([Int32].self, at: 0, name: "values") }
        #expect(error?.message == "Invalid argument 'values' (#0): expected an integer for Int32 but got 2.5")
        let range = bridgeError { try codec.arguments([[3_000_000_000]]).decode([Int32].self, at: 0, name: "values") }
        #expect(range?.message == "Invalid argument 'values' (#0): 3000000000 is out of range for Int32")
        let keyed = bridgeError {
            try codec.arguments([["1": "a", "x": "b"]]).decode([Int32: String].self, at: 0, name: "byId")
        }
        #expect(keyed?.message == "Invalid argument 'byId' (#0): expected Int32 but got string \"x\"")
        let dto = bridgeError { try codec.arguments([["name": "B"]]).decode(User.self, at: 0, name: "user") }
        #expect(
            dto?.message.hasPrefix("Invalid argument 'user' (#0): Cannot decode User: Field 'age' is required") == true)
    }

    /// `optionalMiddle(a: Int32, b: String? = "dflt", c: Int32 = 3)` and `greet(name = "World", punctuation = "!")`.
    @Test(
        arguments: [
            ([], [true, true], 0),
            ([nil], [true, true], 0),
            ([nil, "?"], [true, true], 2),
            (["a", nil], [true, true], 1),
            ([1, nil], [false, false, true], 2),
            ([1, nil, nil], [false, false, true], 2),
            ([1, "x", 5, "extra"], [false, false, true], 3),
            ([nil, nil], [false, false], 2),
        ] as [([JSONValue], [Bool], Int)])
    func effectiveCountDropsOnlyTrailingDefaultedNulls(args: [JSONValue], nullMeansDefault: [Bool], expected: Int) {
        let arguments = codec.arguments(args)
        #expect(
            arguments.effectiveCount(parameters: nullMeansDefault.count, nullMeansDefault: nullMeansDefault) == expected
        )
    }

    @Test func propertyValues() throws {
        let error = bridgeError { try codec.decodeProperty([String].self, nil, name: "tags") }
        #expect(error?.message.hasPrefix("Missing required value for property 'tags' of type Array<String>.") == true)
        #expect(bridgeError { try codec.decodeProperty([String].self, .null, name: "tags") } != nil)
        #expect(try codec.decodeProperty([String].self, [1, true], name: "tags") == ["1", "true"])
        #expect(try codec.decodeProperty(String?.self, .null, name: "theme") == nil)
        let limits = try codec.decodeProperty([String: Int32].self, ["a": 1], name: "limits")
        #expect(limits == ["a": 1])
    }
}
