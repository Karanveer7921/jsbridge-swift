import AccessLevelTestSupport
import JSBridge
import Testing

// Registers and calls bridge types that another module declares as `public`, `open` or `package`: the generated
// adapters must be visible across the module boundary.

@Suite("Bridges declared in another module")
struct CrossModuleBridgeTests {
    @Test("Public, open and package bridges register and answer from another module")
    func registerAndCall() async throws {
        let runtime = BridgeRuntime()
        try runtime.register(PublicGreeter())
        try runtime.register(await PublicRoot())
        try runtime.register(PublicCounter())
        try runtime.register(PublicWorker())
        try runtime.register(OpenEcho())
        try runtime.register(PackageClock())

        #expect(
            await reply(runtime, "invoke", #"{"path":"greeter:greet","args":["Swift"]}"#) == .string("Hello, Swift"))
        #expect(await reply(runtime, "invoke", #"{"path":"greeter:greet","args":[]}"#) == .string("Hello, World"))
        #expect(await reply(runtime, "set", #"{"path":"greeter:salutation","value":"Hi"}"#) == .null)
        #expect(await reply(runtime, "get", #"{"path":"greeter:salutation"}"#) == .string("Hi"))
        #expect(await reply(runtime, "invoke", #"{"path":"platform","args":[]}"#) == .string("ios"))
        #expect(await reply(runtime, "invoke", #"{"path":"publicCounter:increment","args":[]}"#) == .int(1))
        #expect(await reply(runtime, "invoke", #"{"path":"publicWorker:work","args":[]}"#) == .string("done"))
        #expect(await reply(runtime, "invoke", #"{"path":"openEcho:echo","args":["hey"]}"#) == .string("hey"))
        #expect(await reply(runtime, "invoke", #"{"path":"packageClock:now","args":[]}"#) == .int(42))
        #expect(await reply(runtime, "get", #"{"path":"packageClock:zone"}"#) == .string("UTC"))
    }

    @Test("The generated descriptor is readable from another module")
    func descriptorIsVisible() {
        #expect(PublicGreeter.bridgeDescriptor.namespace == "greeter")
        #expect(PublicRoot.bridgeDescriptor.isRoot)
        #expect(
            PackageClock.bridgeDescriptor.capabilities.map(\.path) == [
                "packageClock", "packageClock:now", "packageClock:zone",
            ])
    }
}

/// Sends one request and returns its `result` (`.null` for a successful reply without one, such as a `set`
/// acknowledgement); fails the test on an error reply.
private func reply(
    _ runtime: BridgeRuntime,
    _ operation: String,
    _ payload: String,
    sourceLocation: SourceLocation = #_sourceLocation
) async -> JSONValue? {
    let request = #"{"type":"request","operation":"\#(operation)","id":"r","payload":\#(payload)}"#
    guard let raw = await runtime.handle(rawMessage: request),
        case .object(let object) = try? JSONValue.parse(raw)
    else {
        Issue.record("no reply to \(request)", sourceLocation: sourceLocation)
        return nil
    }
    // A successful `set` is acknowledged without a result.
    guard object["status"] == .string("success") || object["status"] == .string("ack") else {
        Issue.record("error reply: \(raw)", sourceLocation: sourceLocation)
        return nil
    }
    return object["result"] ?? .null
}
