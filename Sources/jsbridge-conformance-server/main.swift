// A stdio server for cross-host conformance tests: the Swift host with the Kotlin JVM sample's bridges, speaking
// the same line protocol as the Kotlin JVM conformance server, so one driver can feed both the same requests.
//
// Protocol (as the JVM server): prints `READY` once the bridges are registered. Reads standard input line by line;
// each line is trimmed; `QUIT` stops the server at once (requests still running get no reply); a line starting with
// `IN:` hands the rest of the line to the transport as one message from the page; every other line is ignored.
// Every message the host sends (replies, and events if a bridge sent any) is printed as `OUT:<json>`. Input that
// gets no reply (ignored by the host) prints nothing. The end of the input stops the server like `QUIT`.
//
// Requests are handled concurrently, as on a real page; replies can arrive in any order.
//
// Run it with `swift run jsbridge-conformance-server`.

import Foundation
import JSBridgeCore
import JSBridgeSampleBridges
import Synchronization

/// Writes whole lines to standard output, one at a time, without buffering.
final class LineWriter: Sendable {
    private let lock = Mutex(())

    func write(_ line: String) {
        lock.withLock { _ in
            FileHandle.standardOutput.write(Data((line + "\n").utf8))
        }
    }
}

/// The page side of the transport: messages come from standard input and go to standard output.
final class StdioEndpoint: BridgeEndpoint {
    let name = BridgeConstants.defaultBridgeName
    let platform = "swift-stdio"
    private let output: LineWriter
    private let handlers = Mutex<[UInt64: @Sendable (String) -> Void]>([:])
    private let nextHandlerID = Atomic<UInt64>(0)

    init(output: LineWriter) {
        self.output = output
    }

    func send(_ message: String) {
        output.write("OUT:" + message)
    }

    func onMessage(_ handler: @escaping @Sendable (String) -> Void) -> BridgeSubscription {
        let id = nextHandlerID.add(1, ordering: .relaxed).newValue
        handlers.withLock { $0[id] = handler }
        return BridgeSubscription { [weak self] in
            self?.handlers.withLock { _ = $0.removeValue(forKey: id) }
        }
    }

    /// Delivers one message from standard input to the subscribed handlers, in subscription order.
    func receive(_ message: String) {
        let current = handlers.withLock { $0.sorted { $0.key < $1.key }.map(\.value) }
        for handler in current { handler(message) }
    }

    func dispose() {
        handlers.withLock { $0.removeAll() }
    }
}

let output = LineWriter()
let endpoint = StdioEndpoint(output: output)
let transport: BridgeTransport
do {
    transport = BridgeTransport(endpoint: endpoint, runtime: try SampleBridges.makeRuntime())
} catch {
    FileHandle.standardError.write(Data("jsbridge-conformance-server: \(error)\n".utf8))
    exit(1)
}
output.write("READY")

// Standard input is read on its own thread, so the main actor stays free for the `@MainActor` sample bridges.
Thread.detachNewThread {
    while let line = readLine(strippingNewline: true) {
        let command = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if command == "QUIT" { break }
        if command.hasPrefix("IN:") { endpoint.receive(String(command.dropFirst(3))) }
    }
    transport.dispose()
    exit(0)
}
dispatchMain()
