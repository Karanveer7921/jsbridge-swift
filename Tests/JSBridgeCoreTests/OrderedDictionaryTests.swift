import Foundation
import JSBridgeSampleBridges
import Testing

@testable import JSBridgeCore

/// The insertion-ordered typed map: wire order, `LinkedHashMap` duplicate handling, key conversion identical to
/// `[K: V]`, order-sensitive equality and the collection API.
@Suite struct OrderedDictionaryTests {
    private struct Holder: Codable, Equatable {
        let byId: BridgeOrderedDictionary<Int32, String>
    }

    private func encodedText(_ value: some Encodable) throws -> String {
        try BridgeValueEncoder().encode(value).serialized()
    }

    // MARK: Decoding

    @Test func decodesInJSONOrder() throws {
        let map = try decode(BridgeOrderedDictionary<String, Int32>.self, #"{"z":1,"a":2,"m":3,"b":4}"#)
        #expect(map.keys == ["z", "a", "m", "b"])
        #expect(map.values == [1, 2, 3, 4])
        let empty = try decode(BridgeOrderedDictionary<String, Int32>.self, "{}")
        #expect(empty.isEmpty)
    }

    @Test func repeatedKeysKeepFirstPositionAndLastValue() throws {
        let map = try decode(BridgeOrderedDictionary<Int32, String>.self, #"{"2":"a","1":"b","01":"c","1.0":"d"}"#)
        #expect(map.keys == [2, 1])
        #expect(map.values == ["a", "d"])
        let enumKeys = try decode(
            BridgeOrderedDictionary<AccountStatus, Int32>.self, #"{"suspended":1,"ACTIVE":2,"suspendedByAdmin":3}"#)
        #expect(enumKeys.keys == [.suspendedByAdmin, .active])
        #expect(enumKeys.values == [3, 2])
    }

    @Test(arguments: ["1", "01", "1.0", "+1", "1e0"])
    func integerKeysAreConvertedLikeDictionaryKeys(name: String) throws {
        let text = #"{"\#(name)":"x"}"#
        let ordered = try decode(BridgeOrderedDictionary<Int32, String>.self, text)
        #expect(ordered.dictionary == (try decode([Int32: String].self, text)))
        #expect(ordered.keys == [1])
    }

    @Test func stringAndEnumKeys() throws {
        let strings = try decode(BridgeOrderedDictionary<String, [String]>.self, #"{"b":[1,true],"a":[]}"#)
        #expect(strings == ["b": ["1", "true"], "a": []])
        let statuses = try decode(
            BridgeOrderedDictionary<AccountStatus, Bool>.self, #"{"suspended":true,"ACTIVE":"false"}"#)
        #expect(statuses == [.suspendedByAdmin: true, .active: false])
        let unsigned = try decode(BridgeOrderedDictionary<UInt8, Int64>.self, #"{"255":1,"0":2}"#)
        #expect(unsigned.keys == [255, 0])
    }

    /// The messages are the codec's `[K: V]` messages, which follow the Kotlin host.
    @Test(arguments: [
        #"{"1":"a","x":"b"}"#,
        #"{"1.5":"a"}"#,
        #"{"3000000000":"a"}"#,
        #"{"":"a"}"#,
        #"{"1":[]}"#,
        "[]",
        #""text""#,
    ])
    func rejectedIntegerKeysAndValuesFailLikeDictionaries(text: String) throws {
        let ordered = try #require(bridgeError { try decode(BridgeOrderedDictionary<Int32, String>.self, text) })
        let plain = try #require(bridgeError { try decode([Int32: String].self, text) })
        #expect(ordered.code == BridgeErrorCode.invalidRequest)
        #expect(
            ordered.message
                == plain.message.replacingOccurrences(
                    of: "Dictionary<Int32, String>", with: "BridgeOrderedDictionary<Int32, String>"))
    }

    @Test func rejectedKeysHaveTheCodecMessages() throws {
        #expect(
            bridgeError { try decode(BridgeOrderedDictionary<Int32, String>.self, #"{"1":"a","x":"b"}"#) }?.message
                == "expected Int32 but got string \"x\"")
        let enumError = bridgeError {
            try decode(BridgeOrderedDictionary<AccountStatus, Int32>.self, #"{"ACTIVE":1,"gone":2}"#)
        }
        #expect(enumError?.message == "'gone' is not a valid AccountStatus (expected one of ACTIVE, suspended)")
        #expect(
            bridgeError { try decode(BridgeOrderedDictionary<String, Int32>.self, #"{"a":"x"}"#) }?.message
                == (bridgeError { try decode([String: Int32].self, #"{"a":"x"}"#) }?.message))
    }

    @Test func argumentErrorsNameTheParameter() throws {
        let arguments = BridgeArguments([try json(#"{"1":"a","x":"b"}"#)])
        let error = bridgeError {
            try arguments.decode(BridgeOrderedDictionary<Int32, String>.self, at: 0, name: "byId")
        }
        #expect(error?.message == "Invalid argument 'byId' (#0): expected Int32 but got string \"x\"")
        let missing = bridgeError {
            try BridgeArguments([]).decode(BridgeOrderedDictionary<Int32, String>.self, at: 0, name: "byId")
        }
        #expect(missing?.message.hasPrefix("Missing required argument 'byId' (#0)") == true)
    }

    @Test func insideDTOsKeysFollowTheFieldRules() throws {
        let holder = try decode(Holder.self, #"{"byId":{"3":"c","1":"a"}}"#)
        #expect(holder.byId.keys == [3, 1])
        let text = #"{"byId":{"1.0":"a"}}"#
        let error = try #require(bridgeError { try decode(Holder.self, text) })
        struct PlainHolder: Codable { let byId: [Int32: String] }
        let plain = try #require(bridgeError { try decode(PlainHolder.self, text) })
        #expect(error.message == plain.message.replacingOccurrences(of: "PlainHolder", with: "Holder"))
    }

    @Test func nonFiniteValuesAreRejected() throws {
        let value = JSONValue.object(["a": .int(1), "b": .double(.infinity)])
        let error = bridgeError {
            try BridgeValueDecoder().decode(BridgeOrderedDictionary<String, Double>.self, from: value)
        }
        #expect(error?.code == BridgeErrorCode.invalidRequest)
    }

    // MARK: Encoding

    @Test func encodesInStoredOrderWithStringKeys() throws {
        var map: BridgeOrderedDictionary<Int32, String> = [10: "ten", 2: "two"]
        map[-1] = "minus one"
        #expect(try encodedText(map) == #"{"10":"ten","2":"two","-1":"minus one"}"#)
        let statuses: BridgeOrderedDictionary<AccountStatus, [Int32]> = [.suspendedByAdmin: [1], .active: []]
        #expect(try encodedText(statuses) == #"{"suspended":[1],"ACTIVE":[]}"#)
        #expect(try encodedText(BridgeOrderedDictionary<String, Int32>()) == "{}")
        #expect(try encodedText(Holder(byId: [5: "e", 4: "d"])) == #"{"byId":{"5":"e","4":"d"}}"#)
    }

    @Test func roundTripsThroughTheCodec() throws {
        let text =
            #"{"b":{"user_id":"2","tags":[],"status":"ACTIVE"},"a":{"user_id":"1","tags":["x"],"status":"ACTIVE"}}"#
        let map = try decode(BridgeOrderedDictionary<String, AccountProfile>.self, text)
        #expect(try encodedText(map) == text)
    }

    @Test func nonFiniteResultsFailToEncode() {
        let map: BridgeOrderedDictionary<String, Double> = ["a": .nan]
        #expect(bridgeError { try BridgeValueEncoder().encode(map) }?.code == BridgeErrorCode.serializationError)
    }

    @Test func foundationCodersUseTheSameKeyRules() throws {
        let data = Data(#"{"01":"a","2":"b"}"#.utf8)
        let decoded = try JSONDecoder().decode(BridgeOrderedDictionary<Int32, String>.self, from: data)
        #expect(decoded.dictionary == [1: "a", 2: "b"])
        let encoded = try JSONEncoder().encode(BridgeOrderedDictionary<Int32, String>([(7, "x")]))
        #expect(String(decoding: encoded, as: UTF8.self) == #"{"7":"x"}"#)
    }

    // MARK: Value semantics and API

    @Test func equalityAndHashingAreOrderSensitive() {
        let ab: BridgeOrderedDictionary<String, Int> = ["a": 1, "b": 2]
        let ba: BridgeOrderedDictionary<String, Int> = ["b": 2, "a": 1]
        #expect(ab != ba)
        #expect(ab.dictionary == ba.dictionary)
        #expect(ab == BridgeOrderedDictionary([("a", 1), ("b", 2)]))
        #expect(Set([ab, ab, ba]).count == 2)
        #expect(ab.hashValue == BridgeOrderedDictionary<String, Int>([("a", 1), ("b", 2)]).hashValue)
    }

    @Test func subscriptAppendsReplacesAndRemoves() {
        var map: BridgeOrderedDictionary<String, Int> = ["a": 1, "b": 2, "c": 3]
        map["d"] = 4
        map["a"] = 10
        #expect(map.keys == ["a", "b", "c", "d"])
        #expect(map.values == [10, 2, 3, 4])
        #expect(map["a"] == 10)
        #expect(map["zz"] == nil)
        map["b"] = nil
        #expect(map.keys == ["a", "c", "d"])
        #expect(map.index(forKey: "d") == 2)
        #expect(map["d"] == 4)
        #expect(map.updateValue(30, forKey: "c") == 3)
        #expect(map.updateValue(5, forKey: "e") == nil)
        #expect(map.removeValue(forKey: "a") == 10)
        #expect(map.removeValue(forKey: "a") == nil)
        #expect(map.keys == ["c", "d", "e"])
        #expect(map.values == [30, 4, 5])
        #expect(map.index(forKey: "e") == 2)
    }

    @Test func initializersUseLinkedHashMapSemantics() {
        let pairs = BridgeOrderedDictionary([("x", 1), ("y", 2), ("x", 3)])
        #expect(pairs.keys == ["x", "y"])
        #expect(pairs.values == [3, 2])
        let literal: BridgeOrderedDictionary<String, Int> = ["x": 1, "y": 2, "x": 3]
        #expect(literal == pairs)
        let fromDictionary = BridgeOrderedDictionary(["k": 1])
        #expect(fromDictionary.keys == ["k"])
    }

    @Test func randomAccessCollectionOfEntries() {
        let map: BridgeOrderedDictionary<Int32, String> = [3: "c", 1: "a", 2: "b"]
        #expect(map.count == 3)
        #expect(map.startIndex == 0)
        #expect(map.endIndex == 3)
        #expect(map[1].key == 1)
        #expect(map[1].value == "a")
        #expect(map.last?.key == 2)
        #expect(map.map(\.key) == [3, 1, 2])
        #expect(map.reversed().map(\.value) == ["b", "a", "c"])
        #expect(map.description == #"[3: "c", 1: "a", 2: "b"]"#)
        #expect(BridgeOrderedDictionary<String, Int>().description == "[:]")
    }

    @Test func isSendableWhenItsElementsAre() async {
        let map: BridgeOrderedDictionary<String, Int> = ["a": 1]
        let copy = await Task.detached { map }.value
        #expect(copy == map)
    }
}
