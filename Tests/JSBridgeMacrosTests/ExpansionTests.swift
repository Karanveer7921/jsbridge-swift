#if os(macOS)
    import SwiftSyntaxMacrosGenericTestSupport
    import Testing

    // Expansion snapshots of the bridge macros: the generated `JSBridgeExportable` extension for each supported
    // shape (isolation of the type and member, `@JSRunOn`, default values, properties, names).

    @Suite("Adapter expansion")
    struct ExpansionTests {
        @Test("@MainActor class: entry points take the type's isolation")
        func mainActorClass() {
            assertBridgeExpansion(
                #"""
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
                """#,
                expandedSource: #"""

                    @MainActor final class UserBridge {
                        func greet(name: String = "World") -> String { "Hello, \(name)" }
                        func save(profiles: [Profile]) async throws -> Int { 0 }
                        func executeMagic(prefix: String, value: Int32) -> String { "" }
                        func showToast(message: String) {}
                        var theme: String = "light"
                        let userId: String = "u1"
                    }

                    extension UserBridge: nonisolated JSBridgeExportable {
                        nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "user",
                            isRoot: false,
                            capabilities: [
                                .init(path: "user", kind: .namespace, readable: true, writable: false),
                                .init(path: "user:greet", kind: .function, readable: true, writable: false),
                                .init(path: "user:save", kind: .function, readable: true, writable: false),
                                .init(path: "user:doMagic", kind: .function, readable: true, writable: false),
                                .init(path: "user:showToast", kind: .function, readable: true, writable: false),
                                .init(path: "user:theme", kind: .property, readable: true, writable: true),
                                .init(path: "user:userId", kind: .property, readable: true, writable: false),
                            ],
                            execution: [:]
                        )

                        func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            switch member {
                            case "greet":
                                let argc = args.effectiveCount(parameters: 1, nullMeansDefault: [true])
                                if argc > 0 {
                                    let a0 = try args.decode(String.self, at: 0, name: "name")
                                    return try codec.result(self.greet(name: a0))
                                }
                                return try codec.result(self.greet())
                            case "save":
                                let a0 = try args.decode([Profile].self, at: 0, name: "profiles")
                                return try codec.result(await self.save(profiles: a0))
                            case "doMagic":
                                let a0 = try args.decode(String.self, at: 0, name: "prefix")
                                let a1 = try args.decode(Int32.self, at: 1, name: "value")
                                return try codec.result(self.executeMagic(prefix: a0, value: a1))
                            case "showToast":
                                let a0 = try args.decode(String.self, at: 0, name: "message")
                                self.showToast(message: a0)
                                return .void
                            default:
                                throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
                            }
                        }

                        func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
                            switch member {
                            case "theme":
                                return try codec.encode(self.theme)
                            case "userId":
                                return try codec.encode(self.userId)
                            default:
                                throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                            }
                        }

                        func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
                            switch member {
                            case "theme":
                                self.theme = try codec.decodeProperty(String.self, value, name: "theme")
                            case "userId":
                                throw BridgeError.readOnly(property: "userId")
                            default:
                                throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                            }
                        }
                    }
                    """#
            )
        }

        @Test("Root bridge: single-segment paths and implicit-execution checks")
        func rootBridge() {
            assertBridgeExpansion(
                #"""
                @JSRootBridge
                final class RootBridge: Sendable {
                    @JSMethod func platform() -> String { "ios" }
                    @JSMethod func echo(message: String) -> String { message }
                }
                """#,
                expandedSource: #"""

                    final class RootBridge: Sendable {
                        func platform() -> String { "ios" }
                        func echo(message: String) -> String { message }
                    }

                    extension RootBridge: nonisolated JSBridgeExportable {
                        nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "",
                            isRoot: true,
                            capabilities: [
                                .init(path: "platform", kind: .function, readable: true, writable: false),
                                .init(path: "echo", kind: .function, readable: true, writable: false),
                            ],
                            execution: [:]
                        )

                        func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            switch member {
                            case "platform":
                                codec._checkImplicitExecution(Self.self, "platform", #fileID)
                                return try codec.result(self.platform())
                            case "echo":
                                codec._checkImplicitExecution(Self.self, "echo", #fileID)
                                let a0 = try args.decode(String.self, at: 0, name: "message")
                                return try codec.result(self.echo(message: a0))
                            default:
                                throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
                            }
                        }

                        func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }

                        func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }
                    }
                    """#
            )
        }

        @Test("Actor: no implicit check, members serialised on the actor")
        func actorBridge() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                actor StorageUtils {
                    @JSMethod func getValue(key: String) -> String? { nil }
                    @JSMethod func setValue(key: String, value: String) {}
                    @JSMethod @JSRunOn(.main) nonisolated func showPanel() {}
                    @JSProperty var theme: String = "dark"
                }
                """#,
                expandedSource: #"""

                    actor StorageUtils {
                        func getValue(key: String) -> String? { nil }
                        func setValue(key: String, value: String) {}
                        nonisolated func showPanel() {}
                        var theme: String = "dark"
                    }

                    extension StorageUtils: nonisolated JSBridgeExportable {
                        nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "storageUtils",
                            isRoot: false,
                            capabilities: [
                                .init(path: "storageUtils", kind: .namespace, readable: true, writable: false),
                                .init(path: "storageUtils:getValue", kind: .function, readable: true, writable: false),
                                .init(path: "storageUtils:setValue", kind: .function, readable: true, writable: false),
                                .init(path: "storageUtils:showPanel", kind: .function, readable: true, writable: false),
                                .init(path: "storageUtils:theme", kind: .property, readable: true, writable: false),
                            ],
                            execution: ["showPanel": .main]
                        )

                        func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            switch member {
                            case "getValue":
                                let a0 = try args.decode(String.self, at: 0, name: "key")
                                return try codec.result(self.getValue(key: a0))
                            case "setValue":
                                let a0 = try args.decode(String.self, at: 0, name: "key")
                                let a1 = try args.decode(String.self, at: 1, name: "value")
                                self.setValue(key: a0, value: a1)
                                return .void
                            case "showPanel":
                                await MainActor.run {
                                    self.showPanel()
                                }
                                return .void
                            default:
                                throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
                            }
                        }

                        func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
                            switch member {
                            case "theme":
                                return try codec.encode(self.theme)
                            default:
                                throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                            }
                        }

                        func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
                            switch member {
                            case "theme":
                                throw BridgeError.readOnly(property: "theme")
                            default:
                                throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                            }
                        }
                    }
                    """#
            )
        }

        @Test("Class written nonisolated: @concurrent nonisolated entry points")
        func nonisolatedClass() {
            assertBridgeExpansion(
                #"""
                @JSBridge("files")
                nonisolated final class FileBridge: Sendable {
                    @JSMethod func size(path: String) throws -> Int64 { 0 }
                    @JSMethod @JSRunOn(.main) func showPicker() {}
                    @JSMethod @JSRunOn(.io) func read(path: String) throws -> String { "" }
                }
                """#,
                expandedSource: #"""

                    nonisolated final class FileBridge: Sendable {
                        func size(path: String) throws -> Int64 { 0 }
                        func showPicker() {}
                        func read(path: String) throws -> String { "" }
                    }

                    extension FileBridge: nonisolated JSBridgeExportable {
                        nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "files",
                            isRoot: false,
                            capabilities: [
                                .init(path: "files", kind: .namespace, readable: true, writable: false),
                                .init(path: "files:size", kind: .function, readable: true, writable: false),
                                .init(path: "files:showPicker", kind: .function, readable: true, writable: false),
                                .init(path: "files:read", kind: .function, readable: true, writable: false),
                            ],
                            execution: ["showPicker": .main, "read": .io]
                        )

                        @concurrent nonisolated func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            switch member {
                            case "size":
                                let a0 = try args.decode(String.self, at: 0, name: "path")
                                return try codec.result(self.size(path: a0))
                            case "showPicker":
                                await MainActor.run {
                                    self.showPicker()
                                }
                                return .void
                            case "read":
                                let a0 = try args.decode(String.self, at: 0, name: "path")
                                return try await withTaskExecutorPreference(codec.configuration.executors.io) {
                                    try await { @concurrent () async throws -> BridgeResult in
                                        try codec.result(self.read(path: a0))
                                    }()
                                }
                            default:
                                throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
                            }
                        }

                        @concurrent nonisolated func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }

                        @concurrent nonisolated func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }
                    }
                    """#
            )
        }

        @Test("@JSRunOn(.main) members of a non-isolated class run in MainActor.run")
        func mainMembersOfNonIsolatedClass() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                final class ErrorBridge: Sendable {
                    @JSMethod @JSRunOn(.main) func triggerFailure() throws {}
                    @JSMethod @JSRunOn(.main) func title() -> String { "" }
                    @JSMethod @JSRunOn(.main) func flash(times: Int32) {}
                    @JSProperty @JSRunOn(.main) let label: String = ""
                }
                """#,
                expandedSource: #"""

                    final class ErrorBridge: Sendable {
                        func triggerFailure() throws {}
                        func title() -> String { "" }
                        func flash(times: Int32) {}
                        let label: String = ""
                    }

                    extension ErrorBridge: nonisolated JSBridgeExportable {
                        nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "errorBridge",
                            isRoot: false,
                            capabilities: [
                                .init(path: "errorBridge", kind: .namespace, readable: true, writable: false),
                                .init(path: "errorBridge:triggerFailure", kind: .function, readable: true, writable: false),
                                .init(path: "errorBridge:title", kind: .function, readable: true, writable: false),
                                .init(path: "errorBridge:flash", kind: .function, readable: true, writable: false),
                                .init(path: "errorBridge:label", kind: .property, readable: true, writable: false),
                            ],
                            execution: ["triggerFailure": .main, "title": .main, "flash": .main, "label": .main]
                        )

                        func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            switch member {
                            case "triggerFailure":
                                try await MainActor.run {
                                    try self.triggerFailure()
                                }
                                return .void
                            case "title":
                                return try await MainActor.run {
                                    try codec.result(self.title())
                                }
                            case "flash":
                                let a0 = try args.decode(Int32.self, at: 0, name: "times")
                                await MainActor.run {
                                    self.flash(times: a0)
                                }
                                return .void
                            default:
                                throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
                            }
                        }

                        func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
                            switch member {
                            case "label":
                                return try await MainActor.run {
                                    try codec.encode(self.label)
                                }
                            default:
                                throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                            }
                        }

                        func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
                            switch member {
                            case "label":
                                throw BridgeError.readOnly(property: "label")
                            default:
                                throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                            }
                        }
                    }
                    """#
            )
        }

        @Test("@JSRunOn(.background) / .io members run in an immediately invoked @concurrent closure")
        func backgroundAndIOMembers() {
            assertBridgeExpansion(
                #"""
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
                """#,
                expandedSource: #"""

                    @MainActor final class MediaBridge {
                        nonisolated func checksum(of path: String) throws -> String { "" }
                        nonisolated func warmUp() {}
                        nonisolated func fetch(id: String) async throws -> Data { Data() }
                        nonisolated func write(path: String, text: String) throws {}
                        nonisolated func load(path: String) async -> String { "" }
                        @concurrent func stat(path: String) async -> Int64 { 0 }
                        nonisolated var cacheSize: Int64 { 0 }
                    }

                    extension MediaBridge: nonisolated JSBridgeExportable {
                        nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "media",
                            isRoot: false,
                            capabilities: [
                                .init(path: "media", kind: .namespace, readable: true, writable: false),
                                .init(path: "media:checksum", kind: .function, readable: true, writable: false),
                                .init(path: "media:warmUp", kind: .function, readable: true, writable: false),
                                .init(path: "media:fetch", kind: .function, readable: true, writable: false),
                                .init(path: "media:write", kind: .function, readable: true, writable: false),
                                .init(path: "media:load", kind: .function, readable: true, writable: false),
                                .init(path: "media:stat", kind: .function, readable: true, writable: false),
                                .init(path: "media:cacheSize", kind: .property, readable: true, writable: false),
                            ],
                            execution: ["checksum": .background, "warmUp": .background, "fetch": .background, "write": .io, "load": .io, "stat": .io, "cacheSize": .io]
                        )

                        func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            switch member {
                            case "checksum":
                                let a0 = try args.decode(String.self, at: 0, name: "path")
                                return try await { @concurrent () async throws -> BridgeResult in
                                    try codec.result(self.checksum(of: a0))
                                }()
                            case "warmUp":
                                await { @concurrent () async -> Void in
                                    self.warmUp()
                                }()
                                return .void
                            case "fetch":
                                let a0 = try args.decode(String.self, at: 0, name: "id")
                                return try await { @concurrent () async throws -> BridgeResult in
                                    try codec.result(await self.fetch(id: a0))
                                }()
                            case "write":
                                let a0 = try args.decode(String.self, at: 0, name: "path")
                                let a1 = try args.decode(String.self, at: 1, name: "text")
                                try await withTaskExecutorPreference(codec.configuration.executors.io) {
                                    try await { @concurrent () async throws -> Void in
                                        try self.write(path: a0, text: a1)
                                    }()
                                }
                                return .void
                            case "load":
                                let a0 = try args.decode(String.self, at: 0, name: "path")
                                return try await withTaskExecutorPreference(codec.configuration.executors.io) {
                                    try await { @concurrent () async throws -> BridgeResult in
                                        try codec.result(await self.load(path: a0))
                                    }()
                                }
                            case "stat":
                                let a0 = try args.decode(String.self, at: 0, name: "path")
                                return try await withTaskExecutorPreference(codec.configuration.executors.io) {
                                    try await { @concurrent () async throws -> BridgeResult in
                                        try codec.result(await self.stat(path: a0))
                                    }()
                                }
                            default:
                                throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
                            }
                        }

                        func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
                            switch member {
                            case "cacheSize":
                                return try await withTaskExecutorPreference(codec.configuration.executors.io) {
                                    try await { @concurrent () async throws -> JSONValue in
                                        try codec.encode(self.cacheSize)
                                    }()
                                }
                            default:
                                throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                            }
                        }

                        func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
                            switch member {
                            case "cacheSize":
                                throw BridgeError.readOnly(property: "cacheSize")
                            default:
                                throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                            }
                        }
                    }
                    """#
            )
        }

        @Test("Default values: branches from the most arguments down")
        func defaultValues() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                @MainActor final class Defaults {
                    @JSMethod func allDefaulted(name: String = "World", times: Int32 = 1) -> String { "" }
                    @JSMethod func middleDefaulted(a: Int32, b: String? = "dflt", c: Int32 = 3) -> String { "" }
                    @JSMethod func optionalWithDefault(note: String? = nil) {}
                    @JSMethod func nonTrailingDefault(a: Int32 = 1, b: Int32) -> Int32 { a + b }
                    @JSMethod func unlabeled(_ value: String, in scope: String = "all") -> String { "" }
                }
                """#,
                expandedSource: #"""

                    @MainActor final class Defaults {
                        func allDefaulted(name: String = "World", times: Int32 = 1) -> String { "" }
                        func middleDefaulted(a: Int32, b: String? = "dflt", c: Int32 = 3) -> String { "" }
                        func optionalWithDefault(note: String? = nil) {}
                        func nonTrailingDefault(a: Int32 = 1, b: Int32) -> Int32 { a + b }
                        func unlabeled(_ value: String, in scope: String = "all") -> String { "" }
                    }

                    extension Defaults: nonisolated JSBridgeExportable {
                        nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "defaults",
                            isRoot: false,
                            capabilities: [
                                .init(path: "defaults", kind: .namespace, readable: true, writable: false),
                                .init(path: "defaults:allDefaulted", kind: .function, readable: true, writable: false),
                                .init(path: "defaults:middleDefaulted", kind: .function, readable: true, writable: false),
                                .init(path: "defaults:optionalWithDefault", kind: .function, readable: true, writable: false),
                                .init(path: "defaults:nonTrailingDefault", kind: .function, readable: true, writable: false),
                                .init(path: "defaults:unlabeled", kind: .function, readable: true, writable: false),
                            ],
                            execution: [:]
                        )

                        func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            switch member {
                            case "allDefaulted":
                                let argc = args.effectiveCount(parameters: 2, nullMeansDefault: [true, true])
                                if argc > 1 {
                                    let a0 = try args.decode(String.self, at: 0, name: "name")
                                    let a1 = try args.decode(Int32.self, at: 1, name: "times")
                                    return try codec.result(self.allDefaulted(name: a0, times: a1))
                                }
                                if argc > 0 {
                                    let a0 = try args.decode(String.self, at: 0, name: "name")
                                    return try codec.result(self.allDefaulted(name: a0))
                                }
                                return try codec.result(self.allDefaulted())
                            case "middleDefaulted":
                                let argc = args.effectiveCount(parameters: 3, nullMeansDefault: [false, false, true])
                                if argc > 2 {
                                    let a0 = try args.decode(Int32.self, at: 0, name: "a")
                                    let a1 = try args.decode(String?.self, at: 1, name: "b")
                                    let a2 = try args.decode(Int32.self, at: 2, name: "c")
                                    return try codec.result(self.middleDefaulted(a: a0, b: a1, c: a2))
                                }
                                if argc > 1 {
                                    let a0 = try args.decode(Int32.self, at: 0, name: "a")
                                    let a1 = try args.decode(String?.self, at: 1, name: "b")
                                    return try codec.result(self.middleDefaulted(a: a0, b: a1))
                                }
                                let a0 = try args.decode(Int32.self, at: 0, name: "a")
                                return try codec.result(self.middleDefaulted(a: a0))
                            case "optionalWithDefault":
                                let argc = args.effectiveCount(parameters: 1, nullMeansDefault: [false])
                                if argc > 0 {
                                    let a0 = try args.decode(String?.self, at: 0, name: "note")
                                    self.optionalWithDefault(note: a0)
                                    return .void
                                }
                                self.optionalWithDefault()
                                return .void
                            case "nonTrailingDefault":
                                let a0 = try args.decode(Int32.self, at: 0, name: "a")
                                let a1 = try args.decode(Int32.self, at: 1, name: "b")
                                return try codec.result(self.nonTrailingDefault(a: a0, b: a1))
                            case "unlabeled":
                                let argc = args.effectiveCount(parameters: 2, nullMeansDefault: [false, true])
                                if argc > 1 {
                                    let a0 = try args.decode(String.self, at: 0, name: "value")
                                    let a1 = try args.decode(String.self, at: 1, name: "scope")
                                    return try codec.result(self.unlabeled(a0, in: a1))
                                }
                                let a0 = try args.decode(String.self, at: 0, name: "value")
                                return try codec.result(self.unlabeled(a0))
                            default:
                                throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
                            }
                        }

                        func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }

                        func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }
                    }
                    """#
            )
        }

        @Test("Unannotated class: implicit-execution checks, try and await only where needed")
        func unannotatedClass() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                final class Worker: Sendable {
                    @JSMethod func reset() {}
                    @JSMethod func load() async throws -> [String] { [] }
                    @JSMethod func refresh() async {}
                    @JSMethod func validate(input: JSONValue) throws {}
                    @JSMethod @MainActor func showAlert(text: String) {}
                    @JSMethod nonisolated func version() -> String { "1" }
                    @JSProperty let name: String = "worker"
                    @JSProperty @MainActor var title: String { "" }
                }
                """#,
                expandedSource: #"""

                    final class Worker: Sendable {
                        func reset() {}
                        func load() async throws -> [String] { [] }
                        func refresh() async {}
                        func validate(input: JSONValue) throws {}
                        @MainActor func showAlert(text: String) {}
                        nonisolated func version() -> String { "1" }
                        let name: String = "worker"
                        @MainActor var title: String { "" }
                    }

                    extension Worker: nonisolated JSBridgeExportable {
                        nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "worker",
                            isRoot: false,
                            capabilities: [
                                .init(path: "worker", kind: .namespace, readable: true, writable: false),
                                .init(path: "worker:reset", kind: .function, readable: true, writable: false),
                                .init(path: "worker:load", kind: .function, readable: true, writable: false),
                                .init(path: "worker:refresh", kind: .function, readable: true, writable: false),
                                .init(path: "worker:validate", kind: .function, readable: true, writable: false),
                                .init(path: "worker:showAlert", kind: .function, readable: true, writable: false),
                                .init(path: "worker:version", kind: .function, readable: true, writable: false),
                                .init(path: "worker:name", kind: .property, readable: true, writable: false),
                                .init(path: "worker:title", kind: .property, readable: true, writable: false),
                            ],
                            execution: [:]
                        )

                        func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            switch member {
                            case "reset":
                                codec._checkImplicitExecution(Self.self, "reset", #fileID)
                                self.reset()
                                return .void
                            case "load":
                                codec._checkImplicitExecution(Self.self, "load", #fileID)
                                return try codec.result(await self.load())
                            case "refresh":
                                codec._checkImplicitExecution(Self.self, "refresh", #fileID)
                                await self.refresh()
                                return .void
                            case "validate":
                                codec._checkImplicitExecution(Self.self, "validate", #fileID)
                                let a0 = try args.decode(JSONValue.self, at: 0, name: "input")
                                try self.validate(input: a0)
                                return .void
                            case "showAlert":
                                let a0 = try args.decode(String.self, at: 0, name: "text")
                                await self.showAlert(text: a0)
                                return .void
                            case "version":
                                return try codec.result(self.version())
                            default:
                                throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
                            }
                        }

                        func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
                            switch member {
                            case "name":
                                codec._checkImplicitExecution(Self.self, "name", #fileID)
                                return try codec.encode(self.name)
                            case "title":
                                return try codec.encode(await self.title)
                            default:
                                throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                            }
                        }

                        func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
                            switch member {
                            case "name":
                                throw BridgeError.readOnly(property: "name")
                            case "title":
                                throw BridgeError.readOnly(property: "title")
                            default:
                                throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                            }
                        }
                    }
                    """#
            )
        }

        @Test("Properties: writable stored and computed, read-only, async getter, @MainActor property")
        func properties() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                final class Settings: @unchecked Sendable {
                    @JSProperty(writable: true) var volume: Double = 1
                    @JSProperty("isMuted", writable: true) var muted: Bool { get { false } set {} }
                    @JSProperty(writable: true) var observed: Int32 = 0 { didSet {} }
                    @JSProperty var computed: String { "" }
                    @JSProperty var remote: String { get async throws { "" } }
                    @JSProperty(writable: true) @MainActor var theme: String = "light"
                    @JSProperty(writable: false) var locked: Bool = false
                }
                """#,
                expandedSource: #"""

                    final class Settings: @unchecked Sendable {
                        var volume: Double = 1
                        var muted: Bool { get { false } set {} }
                        var observed: Int32 = 0 { didSet {} }
                        var computed: String { "" }
                        var remote: String { get async throws { "" } }
                        @MainActor var theme: String = "light"
                        var locked: Bool = false
                    }

                    extension Settings: nonisolated JSBridgeExportable {
                        nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "settings",
                            isRoot: false,
                            capabilities: [
                                .init(path: "settings", kind: .namespace, readable: true, writable: false),
                                .init(path: "settings:volume", kind: .property, readable: true, writable: true),
                                .init(path: "settings:isMuted", kind: .property, readable: true, writable: true),
                                .init(path: "settings:observed", kind: .property, readable: true, writable: true),
                                .init(path: "settings:computed", kind: .property, readable: true, writable: false),
                                .init(path: "settings:remote", kind: .property, readable: true, writable: false),
                                .init(path: "settings:theme", kind: .property, readable: true, writable: true),
                                .init(path: "settings:locked", kind: .property, readable: true, writable: false),
                            ],
                            execution: [:]
                        )

                        func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
                        }

                        func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
                            switch member {
                            case "volume":
                                codec._checkImplicitExecution(Self.self, "volume", #fileID)
                                return try codec.encode(self.volume)
                            case "isMuted":
                                codec._checkImplicitExecution(Self.self, "isMuted", #fileID)
                                return try codec.encode(self.muted)
                            case "observed":
                                codec._checkImplicitExecution(Self.self, "observed", #fileID)
                                return try codec.encode(self.observed)
                            case "computed":
                                codec._checkImplicitExecution(Self.self, "computed", #fileID)
                                return try codec.encode(self.computed)
                            case "remote":
                                codec._checkImplicitExecution(Self.self, "remote", #fileID)
                                return try codec.encode(await self.remote)
                            case "theme":
                                return try codec.encode(await self.theme)
                            case "locked":
                                codec._checkImplicitExecution(Self.self, "locked", #fileID)
                                return try codec.encode(self.locked)
                            default:
                                throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                            }
                        }

                        func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
                            switch member {
                            case "volume":
                                codec._checkImplicitExecution(Self.self, "volume", #fileID)
                                self.volume = try codec.decodeProperty(Double.self, value, name: "volume")
                            case "isMuted":
                                codec._checkImplicitExecution(Self.self, "isMuted", #fileID)
                                self.muted = try codec.decodeProperty(Bool.self, value, name: "isMuted")
                            case "observed":
                                codec._checkImplicitExecution(Self.self, "observed", #fileID)
                                self.observed = try codec.decodeProperty(Int32.self, value, name: "observed")
                            case "computed":
                                throw BridgeError.readOnly(property: "computed")
                            case "remote":
                                throw BridgeError.readOnly(property: "remote")
                            case "theme":
                                let newValue = try codec.decodeProperty(String.self, value, name: "theme")
                                await MainActor.run {
                                    self.theme = newValue
                                }
                            case "locked":
                                throw BridgeError.readOnly(property: "locked")
                            default:
                                throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                            }
                        }
                    }
                    """#
            )
        }

        @Test("Nested type, derived namespace, backticked names and type spellings")
        func namesAndTypes() {
            assertBridgeExpansion(
                #"""
                enum Container {
                    @JSBridge
                    final class NestedBridge: Sendable {
                        @JSMethod func `default`(`for` key: String) -> String { key }
                        @JSMethod func optional(value: Optional<Int32>, other: Int32? = 4) {}
                        @JSMethod func toString() -> String { "" }
                    }
                }
                """#,
                expandedSource: #"""
                    enum Container {
                        final class NestedBridge: Sendable {
                            func `default`(`for` key: String) -> String { key }
                            func optional(value: Optional<Int32>, other: Int32? = 4) {}
                            func toString() -> String { "" }
                        }
                    }

                    extension Container.NestedBridge: nonisolated JSBridgeExportable {
                        nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "nestedBridge",
                            isRoot: false,
                            capabilities: [
                                .init(path: "nestedBridge", kind: .namespace, readable: true, writable: false),
                                .init(path: "nestedBridge:default", kind: .function, readable: true, writable: false),
                                .init(path: "nestedBridge:optional", kind: .function, readable: true, writable: false),
                                .init(path: "nestedBridge:toString", kind: .function, readable: true, writable: false),
                            ],
                            execution: [:]
                        )

                        func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            switch member {
                            case "default":
                                codec._checkImplicitExecution(Self.self, "default", #fileID)
                                let a0 = try args.decode(String.self, at: 0, name: "key")
                                return try codec.result(self.`default`(for: a0))
                            case "optional":
                                codec._checkImplicitExecution(Self.self, "optional", #fileID)
                                let argc = args.effectiveCount(parameters: 2, nullMeansDefault: [false, false])
                                if argc > 1 {
                                    let a0 = try args.decode(Optional<Int32>.self, at: 0, name: "value")
                                    let a1 = try args.decode(Int32?.self, at: 1, name: "other")
                                    self.optional(value: a0, other: a1)
                                    return .void
                                }
                                let a0 = try args.decode(Optional<Int32>.self, at: 0, name: "value")
                                self.optional(value: a0)
                                return .void
                            case "toString":
                                codec._checkImplicitExecution(Self.self, "toString", #fileID)
                                return try codec.result(self.toString())
                            default:
                                throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
                            }
                        }

                        func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }

                        func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }
                    }
                    """#
            )
        }

        @Test("A bridge without members")
        func emptyBridge() {
            assertBridgeExpansion(
                #"""
                @JSBridge("empty")
                final class EmptyBridge: Sendable {
                    func notExported() {}
                }
                """#,
                expandedSource: #"""

                    final class EmptyBridge: Sendable {
                        func notExported() {}
                    }

                    extension EmptyBridge: nonisolated JSBridgeExportable {
                        nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "empty",
                            isRoot: false,
                            capabilities: [
                                .init(path: "empty", kind: .namespace, readable: true, writable: false),
                            ],
                            execution: [:]
                        )

                        func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
                        }

                        func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }

                        func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }
                    }
                    """#
            )
        }

        @Test("Redundant @JSRunOn warns and generates a plain call")
        func redundantRunOnStillExpands() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                @MainActor final class Panel {
                    @JSMethod @JSRunOn(.main) func show() {}
                    @JSMethod @JSRunOn(.main) @MainActor func hide() {}
                }
                """#,
                expandedSource: #"""

                    @MainActor final class Panel {
                        func show() {}
                        @MainActor func hide() {}
                    }

                    extension Panel: nonisolated JSBridgeExportable {
                        nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "panel",
                            isRoot: false,
                            capabilities: [
                                .init(path: "panel", kind: .namespace, readable: true, writable: false),
                                .init(path: "panel:show", kind: .function, readable: true, writable: false),
                                .init(path: "panel:hide", kind: .function, readable: true, writable: false),
                            ],
                            execution: ["show": .main, "hide": .main]
                        )

                        func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            switch member {
                            case "show":
                                self.show()
                                return .void
                            case "hide":
                                self.hide()
                                return .void
                            default:
                                throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
                            }
                        }

                        func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }

                        func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }
                    }
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "@JSRunOn(.main) on 'show' is redundant: Panel is @MainActor.",
                        line: 3,
                        column: 15,
                        severity: .warning,
                        fixIts: [FixItSpec(message: "Remove @JSRunOn(.main)")]
                    ),
                    DiagnosticSpec(
                        message: "@JSRunOn(.main) on 'hide' is redundant: it is already @MainActor.",
                        line: 4,
                        column: 15,
                        severity: .warning,
                        fixIts: [FixItSpec(message: "Remove @JSRunOn(.main)")]
                    ),
                ]
            )
        }
    }
#endif
