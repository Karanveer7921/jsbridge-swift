import Foundation
import JSBridge
import Testing

// Every shape of the expansion tests, compiled for real in this module's default isolation (the expansion tests
// only compare text). Keep `GeneratedShapes.swift` identical in both placement targets.

struct Profile: Codable, Sendable {
    let id: String
}

@JSBridge("user")
@MainActor final class UserBridge {
    @JSMethod
    func greet(name: String = "World") -> String { "Hello, \(name)" }

    @JSMethod
    func save(profiles: [Profile]) async throws -> Int { 0 }

    @JSMethod("doMagic")
    func executeMagic(prefix: String, value: Int32) -> String { "" }

    @JSMethod
    func showToast(message: String) {}

    @JSProperty(writable: true)
    var theme: String = "light"

    @JSProperty
    let userId: String = "u1"
}

@JSRootBridge
final class RootBridge: Sendable {
    @JSMethod func platform() -> String { "ios" }
    @JSMethod func echo(message: String) -> String { message }
}

@JSBridge
actor StorageUtils {
    @JSMethod func getValue(key: String) -> String? { nil }
    @JSMethod func setValue(key: String, value: String) {}
    @JSMethod @JSRunOn(.main) nonisolated func showPanel() {}
    @JSProperty var theme: String = "dark"
}

@JSBridge("files")
nonisolated final class FileBridge: Sendable {
    @JSMethod func size(path: String) throws -> Int64 { 0 }
    @JSMethod @JSRunOn(.main) func showPicker() {}
    @JSMethod @JSRunOn(.io) func read(path: String) throws -> String { "" }
}

@JSBridge
final class ErrorBridge: Sendable {
    @JSMethod @JSRunOn(.main) func triggerFailure() throws {}
    @JSMethod @JSRunOn(.main) func title() -> String { "" }
    @JSMethod @JSRunOn(.main) func flash(times: Int32) {}
    @JSProperty @JSRunOn(.main) let label: String = ""
}

@JSBridge("media")
@MainActor final class MediaBridge {
    @JSMethod @JSRunOn(.background) nonisolated func checksum(of path: String) throws -> String { "" }
    @JSMethod @JSRunOn(.background) nonisolated func warmUp() {}
    @JSMethod @JSRunOn(.background) nonisolated func fetch(id: String) async throws -> Data { Data() }
    @JSMethod @JSRunOn(.io) nonisolated func write(path: String, text: String) throws {}
    @JSMethod @JSRunOn(.io) nonisolated func load(path: String) async -> String { "" }
    @JSMethod @JSRunOn(.io) @concurrent func stat(path: String) async -> Int64 { 0 }
    @JSProperty @JSRunOn(.io) nonisolated var cacheSize: Int64 { 0 }
}

@JSBridge
@MainActor final class Defaults {
    @JSMethod func allDefaulted(name: String = "World", times: Int32 = 1) -> String { "" }
    @JSMethod func middleDefaulted(a: Int32, b: String? = "dflt", c: Int32 = 3) -> String { "" }
    @JSMethod func optionalWithDefault(note: String? = nil) {}
    @JSMethod func nonTrailingDefault(a: Int32 = 1, b: Int32) -> Int32 { a + b }
    @JSMethod func unlabeled(_ value: String, in scope: String = "all") -> String { "" }
}

@JSBridge
final class Worker: Sendable {
    @JSMethod func reset() {}
    @JSMethod func load() async throws -> [String] { [] }
    @JSMethod func refresh() async {}
    @JSMethod func validate(input: JSONValue) throws {}
    @JSMethod nonisolated func version() -> String { "1" }
    @JSProperty let name: String = "worker"
}

@JSBridge
final class Settings: @unchecked Sendable {
    @JSProperty(writable: true) var volume: Double = 1
    @JSProperty("isMuted", writable: true) var muted: Bool {
        get { false }
        set {}
    }
    @JSProperty(writable: true) var observed: Int32 = 0 { didSet {} }
    @JSProperty var computed: String { "" }
    @JSProperty var remote: String { get async throws { "" } }
    @JSProperty(writable: false) var locked: Bool = false
}

enum Container {
    @JSBridge
    final class NestedBridge: Sendable {
        @JSMethod func `default`(`for` key: String) -> String { key }
        @JSMethod func optional(value: Int32?, other: Int32? = 4) {}
        @JSMethod func toString() -> String { "" }
    }
}

@JSBridge("empty")
final class EmptyBridge: Sendable {
    func notExported() {}
}

@Suite("Generated shapes compile and register")
struct GeneratedShapeTests {
    @Test @MainActor func everyShapeRegisters() throws {
        let runtime = BridgeRuntime()
        try runtime.register(UserBridge())
        try runtime.register(RootBridge())
        try runtime.register(StorageUtils())
        try runtime.register(FileBridge())
        try runtime.register(ErrorBridge())
        try runtime.register(MediaBridge())
        try runtime.register(Defaults())
        try runtime.register(Worker())
        try runtime.register(Settings())
        try runtime.register(Container.NestedBridge())
        try runtime.register(EmptyBridge())
        #expect(runtime.capabilities.count > 40)
    }
}
