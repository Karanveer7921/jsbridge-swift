import Foundation
import JSBridgeSampleBridges
import Testing

@testable import JSBridgeCore

/// Sends one request through `runtime` and parses the reply.
func reply(_ runtime: BridgeRuntime, _ operation: String, id: String = "t", payload: JSONValue) async throws
    -> JSONValue
{
    let raw = try await #require(runtime.handle(rawMessage: try request(operation, id: id, payload: payload)))
    return try JSONValue.parse(raw)
}

func registrationError(_ body: () throws -> Void) -> BridgeRegistrationError? {
    do {
        try body()
        return nil
    } catch let error as BridgeRegistrationError {
        return error
    } catch {
        Issue.record("unexpected error \(error)")
        return nil
    }
}

/// A bridge whose descriptor can be anything, to test descriptor validation.
final class DescriptorBridge: JSBridgeExportable, Sendable {
    nonisolated(unsafe) static var descriptor = BridgeDescriptor(namespace: "d", isRoot: false, capabilities: [])
    static var bridgeDescriptor: BridgeDescriptor { descriptor }

    func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
        .void
    }
    func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue { .null }
    func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {}
}

@Suite struct RegistrationTests {
    @Test @MainActor func reRegisteringTheSameInstanceIsANoOp() throws {
        let runtime = BridgeRuntime()
        let bridge = SampleBridges.userBridge(platformName: "iOS")
        try runtime.register(bridge)
        let before = runtime.capabilities
        try runtime.register(bridge)
        #expect(runtime.capabilities == before)
    }

    @Test @MainActor func anotherInstanceOfTheSameTypeIsRejected() throws {
        let runtime = BridgeRuntime()
        try runtime.register(SampleBridges.userBridge(platformName: "iOS"))
        let error = registrationError { try runtime.register(SampleBridges.userBridge(platformName: "iOS")) }
        #expect(error?.kind == .duplicateInstance)
    }

    @Test func onlyOneRootIsAllowed() throws {
        let runtime = BridgeRuntime()
        try runtime.register(SampleBridges.rootBridge(platformDescription: "ios"))
        let error = registrationError { try runtime.register(namespace: nil) { $0.method("other") { _ in 1 } } }
        #expect(error?.kind == .secondRoot)
    }

    @Test @MainActor func namespacesAndPathsMustBeUnique() throws {
        let runtime = BridgeRuntime()
        try runtime.register(SampleBridges.userBridge(platformName: "iOS"))
        #expect(
            registrationError { try runtime.register(namespace: "user") { $0.method("x") { _ in 1 } } }?.kind
                == .duplicateNamespace)
        // A root function named like an existing namespace.
        #expect(
            registrationError { try runtime.register(namespace: nil) { $0.method("user") { _ in 1 } } }?.kind
                == .pathCollidesWithNamespace)
        // Two members with the same name in one registration.
        let duplicate = registrationError {
            try runtime.register(namespace: "dup") { b in
                b.method("a") { _ in 1 }
                b.property("a", get: { 1 })
            }
        }
        #expect(duplicate?.kind == .duplicatePath)
    }

    @Test @MainActor func aNamespaceMayNotEqualAnExistingRootPath() throws {
        let runtime = BridgeRuntime()
        try runtime.register(namespace: nil) { $0.method("user") { _ in 1 } }
        #expect(
            registrationError { try runtime.register(SampleBridges.userBridge(platformName: "iOS")) }?.kind
                == .pathCollidesWithNamespace)
    }

    @Test(arguments: ["", "1abc", "my-ns", "a b", "$x", "a.b", "é", "a:b"])
    func invalidNamespacesAreRejected(name: String) {
        let runtime = BridgeRuntime()
        #expect(
            registrationError { try runtime.register(namespace: name) { $0.method("m") { _ in 1 } } }?.kind
                == .invalidName)
    }

    @Test(arguments: ["", "1abc", "my-fn", "a b", "$get", "a:b"])
    func invalidMemberNamesAreRejected(name: String) {
        let runtime = BridgeRuntime()
        #expect(
            registrationError { try runtime.register(namespace: "ns") { $0.method(name) { _ in 1 } } }?.kind
                == .invalidName)
        #expect(
            registrationError { try runtime.register(namespace: nil) { $0.method(name) { _ in 1 } } }?.kind
                == .invalidName)
    }

    @Test func reservedNamesAreRejected() throws {
        for namespace in ["then", "__proto__", "toString", "toJSON", "onEvent", "dispose"] {
            let runtime = BridgeRuntime()
            #expect(
                registrationError { try runtime.register(namespace: namespace) { $0.method("m") { _ in 1 } } }?.kind
                    == .reservedName, "namespace \(namespace)")
        }
        for member in ["then", "__proto__", "toString", "toJSON", "onEvent", "dispose"] {
            let runtime = BridgeRuntime()
            #expect(
                registrationError { try runtime.register(namespace: nil) { $0.method(member) { _ in 1 } } }?.kind
                    == .reservedName, "root member \(member)")
        }
        for member in ["then", "__proto__"] {
            let runtime = BridgeRuntime()
            #expect(
                registrationError { try runtime.register(namespace: "ns") { $0.method(member) { _ in 1 } } }?.kind
                    == .reservedName, "member \(member)")
        }
        // Only the root proxy intercepts these, so they are fine inside a namespace.
        let runtime = BridgeRuntime()
        try runtime.register(namespace: "ns") { b in
            for member in ["toString", "toJSON", "onEvent", "dispose"] { b.method(member) { _ in 1 } }
        }
        #expect(runtime.capabilities.count == 5)
    }

    @Test func descriptorsMustMatchTheirNamespace() {
        let cases: [BridgeDescriptor] = [
            BridgeDescriptor(namespace: "d", isRoot: false, capabilities: [.init(path: "other:f", kind: .function)]),
            BridgeDescriptor(namespace: "d", isRoot: false, capabilities: [.init(path: "x", kind: .namespace)]),
            BridgeDescriptor(namespace: "", isRoot: true, capabilities: [.init(path: "d", kind: .namespace)]),
        ]
        for descriptor in cases {
            DescriptorBridge.descriptor = descriptor
            #expect(registrationError { try BridgeRuntime().register(DescriptorBridge()) }?.kind == .invalidDescriptor)
        }
        DescriptorBridge.descriptor = BridgeDescriptor(
            namespace: "d", isRoot: false, capabilities: [.init(path: "d:a:b", kind: .function)])
        #expect(registrationError { try BridgeRuntime().register(DescriptorBridge()) }?.kind == .invalidName)
    }

    @Test @MainActor func aFailedRegistrationChangesNothing() throws {
        let runtime = BridgeRuntime()
        try runtime.register(SampleBridges.userBridge(platformName: "iOS"))
        let before = runtime.capabilities
        _ = registrationError {
            try runtime.register(namespace: "half") { b in
                b.method("ok") { _ in 1 }
                b.method("then") { _ in 1 }
            }
        }
        #expect(runtime.capabilities == before)
        try runtime.register(namespace: "half") { $0.method("ok") { _ in 1 } }
        #expect(runtime.capabilities.count == before.count + 2)
    }

    @Test func errorsThrownByTheBuildClosurePropagate() {
        struct Stop: Error {}
        let runtime = BridgeRuntime()
        #expect(throws: Stop.self) { try runtime.register(namespace: "x") { _ in throw Stop() } }
        #expect(runtime.capabilities.isEmpty)
    }
}

@Suite struct InitTests {
    @Test func initListsCapabilitiesInRegistrationOrder() async throws {
        let runtime = BridgeRuntime()
        try runtime.register(namespace: "b") { b in
            b.property("p1", get: { 1 })
            b.method("f1") { _ in 1 }
            b.property("p2", get: { 1 }, set: { _ in })
            b.voidMethod("f2") { _ in }
            b.property("p3", set: { _ in })
        }
        try runtime.register(namespace: nil) { $0.method("rootFn") { _ in 1 } }
        let result = try await reply(runtime, "init", payload: ["sessionId": "s"])["result"]
        #expect(
            try result?["capabilities"]
                == json(
                    """
                    [{"path":"b","kind":"namespace","readable":true,"writable":false},
                     {"path":"b:f1","kind":"function","readable":true,"writable":false},
                     {"path":"b:f2","kind":"function","readable":true,"writable":false},
                     {"path":"b:p1","kind":"property","readable":true,"writable":false},
                     {"path":"b:p2","kind":"property","readable":true,"writable":true},
                     {"path":"b:p3","kind":"property","readable":false,"writable":true},
                     {"path":"rootFn","kind":"function","readable":true,"writable":false}]
                    """))
    }

    @Test func everyInitSeesTheCurrentRegistry() async throws {
        let runtime = BridgeRuntime()
        let empty = try await reply(runtime, "init", payload: [:])
        #expect(empty["result"]?["capabilities"] == [])
        try runtime.register(namespace: "late") { $0.method("m") { _ in 1 } }
        let later = try await reply(runtime, "init", payload: [:])
        #expect(later["result"]?["capabilities"]?.arrayValue?.count == 2)
    }

    @Test func initResultFields() async throws {
        let runtime = BridgeRuntime(bridgeName: "Other")
        let withSession = try await reply(
            runtime, "init", id: "i", payload: ["sessionId": "abc", "bridgeName": "x", "clientVersion": "9"])
        #expect(
            try withSession
                == json(
                    #"{"type":"reply","operation":"init","id":"i","status":"success","result":{"protocolVersion":1,"#
                        + #""bridgeVersion":"\#(BridgeConstants.libraryVersion)","sessionId":"abc","capabilities":[]}}"#
                ))
        #expect(try await reply(runtime, "init", payload: [:])["result"]?["sessionId"] == "sess-default")
        #expect(try await reply(runtime, "init", payload: ["sessionId": nil])["result"]?["sessionId"] == "sess-default")
        #expect(try await reply(runtime, "init", payload: ["sessionId": ""])["result"]?["sessionId"] == "")
    }
}

@Suite struct RoutingTests {
    @Test func functionsAndPropertiesAreRoutedSeparately() async throws {
        let runtime = try await SampleBridges.makeRuntime()
        let cases: [(String, JSONValue, String)] = [
            ("invoke", ["path": "user:userId", "args": []], BridgeErrorCode.methodNotFound),
            ("invoke", ["path": "user", "args": []], BridgeErrorCode.methodNotFound),
            ("invoke", ["path": "user:", "args": []], BridgeErrorCode.methodNotFound),
            ("invoke", ["path": "", "args": []], BridgeErrorCode.methodNotFound),
            ("get", ["path": "user:greet"], BridgeErrorCode.propertyNotFound),
            ("get", ["path": "user"], BridgeErrorCode.propertyNotFound),
            ("set", ["path": "user:greet", "value": 1], BridgeErrorCode.propertyNotFound),
            ("set", ["path": "nope", "value": 1], BridgeErrorCode.propertyNotFound),
        ]
        for (operation, payload, code) in cases {
            let reply = try await reply(runtime, operation, payload: payload)
            #expect(reply["error"]?["code"] == .string(code), "\(operation) \(payload)")
            #expect(reply["operation"] == .string(operation))
        }
        let missing = try await reply(runtime, "invoke", payload: ["path": "user:userId", "args": []])
        #expect(missing["error"]?["message"] == "Target method 'user:userId' is not registered on native bridge.")
        let noProperty = try await reply(runtime, "set", payload: ["path": "nope"])
        #expect(noProperty["error"]?["message"] == "Property 'nope' is not registered on native bridge.")
    }

    @Test func readOnlyIsCheckedBeforeTheValueIsDecoded() async throws {
        let runtime = try await SampleBridges.makeRuntime()
        let raw = #"{"type":"request","operation":"set","id":"t","payload":{"path":"user:userId","value":1e400}}"#
        let readOnly = try json(try #require(await runtime.handle(rawMessage: raw)))
        #expect(
            try readOnly["error"] == json(#"{"code":"READ_ONLY_PROPERTY","message":"Property 'userId' is read-only."}"#)
        )
        let missingValue = try await reply(runtime, "set", payload: ["path": "typed:tags"])
        #expect(missingValue["error"]?["code"] == .string(BridgeErrorCode.invalidRequest))
    }

    @Test func outOfRangeNumbersFailOnlyWhereTheyAreDecoded() async throws {
        let runtime = try await SampleBridges.makeRuntime()
        func send(_ payload: String) async throws -> JSONValue {
            let raw = #"{"type":"request","operation":"invoke","id":"t","payload":\#(payload)}"#
            return try json(try #require(await runtime.handle(rawMessage: raw)))
        }
        #expect(try await send(#"{"path":"echo","args":["x",1e400]}"#)["result"] == "Echo: x")
        let used = try await send(#"{"path":"dataBridge:echoAny","args":[[1e400]]}"#)
        #expect(used["error"]?["code"] == .string(BridgeErrorCode.invalidRequest))
        #expect(try await send(#"{"path":"nope","args":[1e400]}"#)["error"]?["code"] == "METHOD_NOT_FOUND")
        let setRaw = #"{"type":"request","operation":"set","id":"t","payload":{"path":"typed:limits","value":1e400}}"#
        let set = try json(try #require(await runtime.handle(rawMessage: setRaw)))
        #expect(set["error"]?["code"] == .string(BridgeErrorCode.invalidRequest))
    }

    @Test func writeOnlyPropertiesAnswerWriteOnly() async throws {
        let runtime = BridgeRuntime()
        let stored = Recorder<String?>(nil)
        try runtime.register(namespace: "vault") { b in
            b.property("secret") { value in
                let decoded = try value.decode(String.self)
                stored.update { $0 = decoded }
            }
        }
        let get = try await reply(runtime, "get", payload: ["path": "vault:secret"])
        #expect(
            try get["error"] == json(#"{"code":"WRITE_ONLY_PROPERTY","message":"Property 'secret' is write-only."}"#))
        let set = try await reply(runtime, "set", payload: ["path": "vault:secret", "value": "s3"])
        #expect(set["status"] == "ack")
        #expect(stored.value == "s3")
    }

    @Test func builderMembersBehaveLikeGeneratedOnes() async throws {
        let runtime = BridgeRuntime()
        let count = Recorder<Int32>(0)
        try runtime.register(namespace: "legacy") { b in
            b.method("ping") { _ in "pong" }
            b.method("add") { args in
                try args.decode(Int32.self, at: 0, name: "a") + args.decode(Int32.self, at: 1, name: "b")
            }
            b.method("nothing") { _ in String?.none }
            b.voidMethod("reset") { _ in count.update { $0 = 0 } }
            b.property(
                "count", get: { count.value },
                set: { value in
                    let decoded = try value.decode(Int32.self)
                    count.update { $0 = decoded }
                })
        }
        #expect(try await reply(runtime, "invoke", payload: ["path": "legacy:ping"])["result"] == "pong")
        #expect(try await reply(runtime, "invoke", payload: ["path": "legacy:add", "args": [2, "3"]])["result"] == 5)
        let missing = try await reply(runtime, "invoke", payload: ["path": "legacy:add", "args": [2]])
        #expect(missing["error"]?["message"]?.stringValue?.hasPrefix("Missing required argument 'b' (#1)") == true)
        let nothing = try await reply(runtime, "invoke", payload: ["path": "legacy:nothing"])
        #expect(
            try nothing == json(#"{"type":"reply","operation":"invoke","id":"t","status":"success","result":null}"#))
        #expect(try await reply(runtime, "set", payload: ["path": "legacy:count", "value": "7"])["status"] == "ack")
        #expect(try await reply(runtime, "get", payload: ["path": "legacy:count"])["result"] == 7)
        let bad = try await reply(runtime, "set", payload: ["path": "legacy:count", "value": true])
        #expect(bad["error"]?["code"] == .string(BridgeErrorCode.invalidRequest))
        #expect(bad["error"]?["message"]?.stringValue?.hasPrefix("Invalid value for property 'count': ") == true)
        let reset = try await reply(runtime, "invoke", payload: ["path": "legacy:reset", "args": []])
        #expect(try reset == json(#"{"type":"reply","operation":"invoke","id":"t","status":"ack"}"#))
        #expect(count.value == 0)
    }

    @Test func handleReturnsNilForIgnoredInput() async throws {
        let runtime = try await SampleBridges.makeRuntime()
        for raw in ["", "not json", "[]", #"{"type":"request","operation":"invoke","payload":{}}"#] {
            #expect(await runtime.handle(rawMessage: raw) == nil)
        }
    }
}

@Suite struct ErrorMappingTests {
    struct Described: Error, CustomStringConvertible {
        var description: String { "described failure" }
    }
    struct Localized: LocalizedError {
        var errorDescription: String? { "localized failure" }
    }
    struct LocalizedWithoutDescription: LocalizedError {}
    struct NoNaN: Encodable {
        let value: Double
    }

    static func runtime() throws -> BridgeRuntime {
        let runtime = BridgeRuntime()
        try runtime.register(namespace: "e") { b in
            b.method("custom") { _ -> Int in throw BridgeError(code: "PAYMENT_DECLINED", message: "Card declined") }
            b.method("localized") { _ -> Int in throw Localized() }
            b.method("described") { _ -> Int in throw Described() }
            b.method("noDescription") { _ -> Int in throw LocalizedWithoutDescription() }
            b.method("cancelled") { _ -> Int in throw CancellationError() }
            b.method("nan") { _ in NoNaN(value: .nan) }
            b.method("rawNaN") { _ in JSONValue.array([.double(.nan)]) }
            b.method("float") { _ in Float(0.1) }
            b.property("failing", get: { () throws -> Int in throw Localized() })
        }
        return runtime
    }

    @Test(arguments: [
        ("custom", "PAYMENT_DECLINED", "Card declined"),
        ("localized", "NATIVE_ERROR", "localized failure"),
        ("described", "NATIVE_ERROR", "described failure"),
        ("noDescription", "NATIVE_ERROR", "LocalizedWithoutDescription()"),
        ("cancelled", "NATIVE_ERROR", "CancellationError()"),
        ("nan", "SERIALIZATION_ERROR", "NaN cannot be sent over the bridge: NaN and Infinity are not valid JSON."),
        ("rawNaN", "SERIALIZATION_ERROR", "NaN cannot be sent over the bridge: NaN and Infinity are not valid JSON."),
    ])
    func thrownErrorsMapToReplies(member: String, code: String, message: String) async throws {
        let reply = try await reply(try Self.runtime(), "invoke", payload: ["path": .string("e:\(member)")])
        #expect(reply["status"] == "error")
        #expect(reply["error"] == ["code": .string(code), "message": .string(message)])
    }

    @Test func getterErrorsAreMappedToo() async throws {
        let reply = try await reply(try Self.runtime(), "get", payload: ["path": "e:failing"])
        #expect(reply["error"] == ["code": "NATIVE_ERROR", "message": "localized failure"])
    }

    @Test func floatResultsUseFloatDigits() async throws {
        let raw = try await Self.runtime().handle(
            rawMessage: try request("invoke", id: "f", payload: ["path": "e:float"]))
        #expect(raw == #"{"type":"reply","operation":"invoke","id":"f","status":"success","result":0.1}"#)
    }
}
