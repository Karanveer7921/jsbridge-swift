import JSBridgeSampleBridges
import Testing

@testable import JSBridgeCore

/// The lenient conversion table, as observed on the Kotlin host.
@Suite struct CoercionTests {
    // MARK: String

    @Test(arguments: [
        ("\"x\"", "x"),
        ("5", "5"),
        ("true", "true"),
        ("false", "false"),
        ("2.5", "2.5"),
        ("1e21", "1.0E21"),
        ("0.0001", "1.0E-4"),
        ("12345678.5", "1.23456785E7"),
        ("1.0", "1"),
        ("-0", "0"),
        ("-0.0", "0"),
        ("9007199254740994", "9007199254740994"),
        ("0.001", "0.001"),
        ("1e19", "1.0E19"),
        ("10000000000000000000", "1.0E19"),
        ("1e-7", "1.0E-7"),
    ])
    func stringAcceptsTextNumbersAndBooleans(text: String, expected: String) throws {
        #expect(try decode(String.self, text) == expected)
    }

    @Test(arguments: [("[]", "an array"), ("{}", "an object"), ("null", "null")])
    func stringRejectsContainersAndNull(text: String, kind: String) throws {
        let error = bridgeError { try decode(String.self, text) }
        #expect(error?.code == BridgeErrorCode.invalidRequest)
        #expect(error?.message == "expected String but got \(kind)")
    }

    // MARK: Integers

    @Test(
        arguments: [
            ("1", 1),
            ("1.0", 1),
            ("1e2", 100),
            ("\"7\"", 7),
            ("\"+7\"", 7),
            ("\"-7\"", -7),
            ("\"7.0\"", 7),
            ("\"1e2\"", 100),
            ("\"-0\"", 0),
            ("\"07\"", 7),
            ("\"5.\"", 5),
            ("-2147483648", Int32.min),
            ("\"-2147483648.0\"", Int32.min),
            ("2147483647", Int32.max),
        ] as [(String, Int32)])
    func int32AcceptsWholeNumbersAndNumericStrings(text: String, expected: Int32) throws {
        #expect(try decode(Int32.self, text) == expected)
    }

    @Test(arguments: [
        ("2.5", "expected an integer for Int32 but got 2.5"),
        ("9.999999999999999e9", "expected an integer for Int32 but got 9.999999999999998E9"),
        ("3000000000", "3000000000 is out of range for Int32"),
        ("1e10", "10000000000 is out of range for Int32"),
        ("2147483648", "2147483648 is out of range for Int32"),
        ("\"3000000000\"", "3000000000 is out of range for Int32"),
        ("\"1e400\"", "expected an integer for Int32 but got 1e400"),
        ("\".5\"", "expected an integer for Int32 but got .5"),
        ("true", "expected Int32 but got true"),
        ("\"true\"", "expected Int32 but got string \"true\""),
        ("\"\"", "expected Int32 but got string \"\""),
        ("\" 7 \"", "expected Int32 but got string \" 7 \""),
        ("\"7d\"", "expected Int32 but got string \"7d\""),
        ("\"7f\"", "expected Int32 but got string \"7f\""),
        ("\"0x1p3\"", "expected Int32 but got string \"0x1p3\""),
        ("\"NaN\"", "expected Int32 but got string \"NaN\""),
        ("\"Infinity\"", "expected Int32 but got string \"Infinity\""),
        ("[1]", "expected Int32 but got an array"),
        ("null", "expected Int32 but got null"),
    ])
    func int32RejectsFractionsRangeAndNonNumbers(text: String, message: String) throws {
        let error = bridgeError { try decode(Int32.self, text) }
        #expect(error?.code == BridgeErrorCode.invalidRequest)
        #expect(error?.message == message)
    }

    @Test func integerWidthsAreRangeChecked() throws {
        #expect(try decode(Int64.self, "9007199254740993") == 9_007_199_254_740_993)
        #expect(try decode(Int64.self, "\"9223372036854775807\"") == Int64.max)
        #expect(bridgeError { try decode(Int64.self, "9223372036854775808") } != nil)
        #expect(try decode(Int8.self, "-128") == -128)
        #expect(bridgeError { try decode(Int8.self, "128") }?.message == "128 is out of range for Int8")
        #expect(try decode(Int16.self, "\"32767\"") == 32767)
        #expect(try decode(Int.self, "42") == 42)
        #expect(try decode(UInt8.self, "255") == 255)
        #expect(bridgeError { try decode(UInt8.self, "-1") }?.message == "-1 is out of range for UInt8")
        #expect(try decode(UInt.self, "\"-0\"") == 0)
        #expect(try decode(UInt32.self, "4294967295") == UInt32.max)
        #expect(try decode(UInt64.self, "\"18446744073709551615\"") == UInt64.max)
        #expect(try decode(UInt16.self, "1.0") == 1)
    }

    // MARK: Floating point

    @Test(
        arguments: [
            ("2.5", 2.5), ("1", 1), ("\"2.5\"", 2.5), ("\"1e2\"", 100), ("\".5\"", 0.5), ("\"-7\"", -7), ("\"+7\"", 7),
        ] as [(String, Double)])
    func doubleAcceptsNumbersAndNumericStrings(text: String, expected: Double) throws {
        #expect(try decode(Double.self, text) == expected)
    }

    @Test(arguments: [
        "true", "\"true\"", "\" 1\"", "\"NaN\"", "\"Infinity\"", "\"1e400\"", "\"0x1p3\"", "\"1d\"", "[]",
    ])
    func doubleRejectsNonNumbers(text: String) {
        #expect(bridgeError { try decode(Double.self, text) }?.code == BridgeErrorCode.invalidRequest)
    }

    @Test func floatKeepsItsOwnPrecision() throws {
        #expect(try decode(Float.self, "0.1") == Float(0.1))
        #expect(try decode(Float.self, "\"0.25\"") == 0.25)
    }

    // MARK: Bool

    @Test(arguments: [
        ("true", true), ("false", false), ("\"true\"", true), ("\"false\"", false), ("\"TRUE\"", true),
        ("\"False\"", false),
    ])
    func boolAcceptsBooleansAndBooleanStrings(text: String, expected: Bool) throws {
        #expect(try decode(Bool.self, text) == expected)
    }

    @Test(arguments: ["1", "0", "\"yes\"", "\"1\"", "null", "[]"])
    func boolRejectsEverythingElse(text: String) {
        #expect(bridgeError { try decode(Bool.self, text) }?.code == BridgeErrorCode.invalidRequest)
    }

    // MARK: Collections and maps

    @Test func coercionAppliesToCollectionElements() throws {
        #expect(try decode([String].self, "[1,true,\"x\"]") == ["1", "true", "x"])
        #expect(try decode([Int32].self, "[\"1\",2]") == [1, 2])
        #expect(try decode(Set<String>.self, "[\"a\",\"a\",1]") == ["a", "1"])
        #expect(try decode([[Double]].self, "[[1,\"2.5\"],[]]") == [[1, 2.5], []])
        #expect(
            bridgeError { try decode([Int32].self, "[1,2.5]") }?.message == "expected an integer for Int32 but got 2.5")
        #expect(bridgeError { try decode([String].self, "[\"a\",null]") }?.message == "expected String but got null")
        #expect(try decode([String?].self, "[\"a\",null]") == ["a", nil])
    }

    @Test func mapKeysAreConvertedLikeValues() throws {
        #expect(try decode([Int32: String].self, #"{"1":"a","01":"b","1.0":"c"}"#) == [1: "c"])
        let error = bridgeError { try decode([Int32: String].self, #"{"1":"a","x":"b"}"#) }
        #expect(error?.message == "expected Int32 but got string \"x\"")
        #expect(try decode([String: Int32].self, #"{"a":"3","b":4.0}"#) == ["a": 3, "b": 4])
        #expect(try decode([String: [String]].self, #"{"a":[1,true]}"#) == ["a": ["1", "true"]])
        #expect(bridgeError { try decode([String: String].self, "[]") }?.code == BridgeErrorCode.invalidRequest)
    }

    // MARK: DTOs

    @Test func coercionAppliesInsideDTOs() throws {
        #expect(try decode(User.self, #"{"name":5,"age":"3"}"#) == User(name: "5", age: 3))
        #expect(try decode(User.self, #"{"name":true,"age":7.0,"extra":[1]}"#) == User(name: "true", age: 7))
        #expect(try decode(User.self, #"{"name":1e21,"age":"1e2"}"#) == User(name: "1.0E21", age: 100))
        #expect(try decode(User.self, #"{"name":"n","age":"-0"}"#) == User(name: "n", age: 0))
        #expect(try decode(User.self, #"{"name":"n","age":"07"}"#) == User(name: "n", age: 7))
        let page = try decode(Page<String>.self, #"{"items":["x",1],"total":1.0}"#)
        #expect(page == Page(items: ["x", "1"], total: 1))
    }

    @Test(arguments: [
        #"{"name":"n","age":"3.0"}"#, #"{"name":"n","age":"+7"}"#, #"{"name":"n","age":"0x1p3"}"#,
        #"{"name":"n","age":"true"}"#, #"{"name":"n","age":true}"#, #"{"name":"n","age":2.5}"#,
        #"{"name":"n","age":3000000000}"#, #"{"name":"n","age":null}"#, #"{"name":"n","age":[1]}"#,
        #"{"name":null,"age":1}"#, #"{"name":[],"age":1}"#, #"{"name":{},"age":1}"#,
    ])
    func dtoFieldsRejectWhatKotlinRejects(text: String) {
        let error = bridgeError { try decode(User.self, text) }
        #expect(error?.code == BridgeErrorCode.invalidRequest)
        #expect(error?.message.hasPrefix("Cannot decode User: ") == true)
    }

    @Test func missingDTOFieldIsReported() {
        let error = bridgeError { try decode(User.self, #"{"name":"B"}"#) }
        #expect(error?.message == "Cannot decode User: Field 'age' is required, but it was missing")
        #expect(
            bridgeError { try decode(User.self, "[]") }?.message == "Cannot decode User: expected User but got an array"
        )
    }

    @Test func optionalDTOFieldsAcceptNullAndAbsence() throws {
        let profile = try decode(AccountProfile.self, #"{"user_id":"u","tags":[1],"status":"ACTIVE","note":null}"#)
        #expect(profile == AccountProfile(userId: "u", tags: ["1"], status: .active, note: nil))
        let measured = try decode(Measurements.self, #"{"ratio":"2.5","small":"0.1","flag":"TRUE"}"#)
        #expect(measured == Measurements(ratio: 2.5, small: 0.1, flag: true, when: nil))
    }

    // MARK: JSONValue and optionals

    @Test func jsonValueIsPassedThroughExactly() throws {
        let text = #"{"a":[1,2.5,"s",null,true,9007199254740993]}"#
        #expect(try decode(JSONValue.self, text) == json(text))
        #expect(try decode(JSONValue?.self, "null") == nil)
        #expect(try decode(String?.self, "null") == nil)
        #expect(try decode(String?.self, "5") == "5")
    }

    // MARK: Strict mode

    @Test func strictModeAcceptsOnlyMatchingJSONTypes() throws {
        let strict = BridgeValueDecoder(policy: .strict)
        #expect(try strict.decode(String.self, from: "x") == "x")
        #expect(try strict.decode(Int32.self, from: .double(1.0)) == 1)
        #expect(bridgeError { try strict.decode(String.self, from: 5) } != nil)
        #expect(bridgeError { try strict.decode(Int32.self, from: "7") } != nil)
        #expect(bridgeError { try strict.decode(Double.self, from: "2.5") } != nil)
        #expect(bridgeError { try strict.decode(Bool.self, from: "true") } != nil)
        #expect(bridgeError { try strict.decode(AccountStatus.self, from: "suspendedByAdmin") } != nil)
        #expect(try strict.decode(AccountStatus.self, from: "suspended") == .suspendedByAdmin)
    }
}
