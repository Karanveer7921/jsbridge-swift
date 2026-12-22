#if os(macOS)
    import SwiftSyntaxMacrosGenericTestSupport
    import Testing

    // Expansion snapshots for the access level of the generated members: they take the bridge type's own access level,
    // capped at public, so a public or package bridge type compiles against the public `JSBridgeExportable` protocol.

    @Suite("Adapter access level")
    struct AccessLevelExpansionTests {
        @Test("@JSBridge on a public class: descriptor and entry points are public")
        func publicBridge() {
            assertBridgeExpansion(
                #"""
                @JSBridge("files")
                public final class FileBridge: Sendable {
                    @JSMethod public func read(path: String) -> String { path }
                    @JSProperty var size: Int { 0 }
                }
                """#,
                expandedSource: #"""

                    public final class FileBridge: Sendable {
                        public func read(path: String) -> String { path }
                        var size: Int { 0 }
                    }

                    extension FileBridge: nonisolated JSBridgeExportable {
                        public nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "files",
                            isRoot: false,
                            capabilities: [
                                .init(path: "files", kind: .namespace, readable: true, writable: false),
                                .init(path: "files:read", kind: .function, readable: true, writable: false),
                                .init(path: "files:size", kind: .property, readable: true, writable: false),
                            ],
                            execution: [:]
                        )

                        public func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            switch member {
                            case "read":
                                codec._checkImplicitExecution(Self.self, "read", #fileID)
                                let a0 = try args.decode(String.self, at: 0, name: "path")
                                return try codec.result(self.read(path: a0))
                            default:
                                throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
                            }
                        }

                        public func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
                            switch member {
                            case "size":
                                codec._checkImplicitExecution(Self.self, "size", #fileID)
                                return try codec.encode(self.size)
                            default:
                                throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                            }
                        }

                        public func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
                            switch member {
                            case "size":
                                throw BridgeError.readOnly(property: "size")
                            default:
                                throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                            }
                        }
                    }
                    """#
            )
        }

        @Test("@JSBridge on a package class: descriptor and entry points are package")
        func packageBridge() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                package final class Settings: Sendable {
                    @JSMethod func theme() -> String { "dark" }
                }
                """#,
                expandedSource: #"""

                    package final class Settings: Sendable {
                        func theme() -> String { "dark" }
                    }

                    extension Settings: nonisolated JSBridgeExportable {
                        package nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "settings",
                            isRoot: false,
                            capabilities: [
                                .init(path: "settings", kind: .namespace, readable: true, writable: false),
                                .init(path: "settings:theme", kind: .function, readable: true, writable: false),
                            ],
                            execution: [:]
                        )

                        package func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            switch member {
                            case "theme":
                                codec._checkImplicitExecution(Self.self, "theme", #fileID)
                                return try codec.result(self.theme())
                            default:
                                throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
                            }
                        }

                        package func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }

                        package func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }
                    }
                    """#
            )
        }

        @Test("@JSBridge on an open class: generated members are public")
        func openBridge() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                open class OpenBridge: @unchecked Sendable {
                    @JSMethod open func ping() -> String { "pong" }
                }
                """#,
                expandedSource: #"""

                    open class OpenBridge: @unchecked Sendable {
                        open func ping() -> String { "pong" }
                    }

                    extension OpenBridge: nonisolated JSBridgeExportable {
                        public nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "openBridge",
                            isRoot: false,
                            capabilities: [
                                .init(path: "openBridge", kind: .namespace, readable: true, writable: false),
                                .init(path: "openBridge:ping", kind: .function, readable: true, writable: false),
                            ],
                            execution: [:]
                        )

                        public func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            switch member {
                            case "ping":
                                codec._checkImplicitExecution(Self.self, "ping", #fileID)
                                return try codec.result(self.ping())
                            default:
                                throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
                            }
                        }

                        public func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }

                        public func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }
                    }
                    """#
            )
        }

        @Test("@JSBridge on a class written internal: no access modifier is generated")
        func internalBridge() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                internal final class Plain: Sendable {
                    @JSMethod func f() {}
                }
                """#,
                expandedSource: #"""

                    internal final class Plain: Sendable {
                        func f() {}
                    }

                    extension Plain: nonisolated JSBridgeExportable {
                        nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "plain",
                            isRoot: false,
                            capabilities: [
                                .init(path: "plain", kind: .namespace, readable: true, writable: false),
                                .init(path: "plain:f", kind: .function, readable: true, writable: false),
                            ],
                            execution: [:]
                        )

                        func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            switch member {
                            case "f":
                                codec._checkImplicitExecution(Self.self, "f", #fileID)
                                self.f()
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
                    """#
            )
        }

        @Test("Public nonisolated class: the access modifier follows @concurrent")
        func publicNonisolatedBridge() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                public nonisolated final class Worker: Sendable {
                    @JSMethod func run() -> Int { 1 }
                }
                """#,
                expandedSource: #"""

                    public nonisolated final class Worker: Sendable {
                        func run() -> Int { 1 }
                    }

                    extension Worker: nonisolated JSBridgeExportable {
                        public nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "worker",
                            isRoot: false,
                            capabilities: [
                                .init(path: "worker", kind: .namespace, readable: true, writable: false),
                                .init(path: "worker:run", kind: .function, readable: true, writable: false),
                            ],
                            execution: [:]
                        )

                        @concurrent public nonisolated func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            switch member {
                            case "run":
                                return try codec.result(self.run())
                            default:
                                throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
                            }
                        }

                        @concurrent public nonisolated func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }

                        @concurrent public nonisolated func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }
                    }
                    """#
            )
        }

        @Test("@JSRootBridge on a public actor: descriptor and entry points are public")
        func publicRootActor() {
            assertBridgeExpansion(
                #"""
                @JSRootBridge
                public actor RootActor {
                    @JSMethod func tick() -> Int { 1 }
                }
                """#,
                expandedSource: #"""

                    public actor RootActor {
                        func tick() -> Int { 1 }
                    }

                    extension RootActor: nonisolated JSBridgeExportable {
                        public nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "",
                            isRoot: true,
                            capabilities: [
                                .init(path: "tick", kind: .function, readable: true, writable: false),
                            ],
                            execution: [:]
                        )

                        public func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            switch member {
                            case "tick":
                                return try codec.result(self.tick())
                            default:
                                throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
                            }
                        }

                        public func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }

                        public func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }
                    }
                    """#
            )
        }

        @Test("@JSRootBridge on a package @MainActor class: descriptor and entry points are package")
        func packageRootBridge() {
            assertBridgeExpansion(
                #"""
                @JSRootBridge
                @MainActor package final class AppRoot {
                    @JSMethod func version() -> String { "1" }
                }
                """#,
                expandedSource: #"""

                    @MainActor package final class AppRoot {
                        func version() -> String { "1" }
                    }

                    extension AppRoot: nonisolated JSBridgeExportable {
                        package nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "",
                            isRoot: true,
                            capabilities: [
                                .init(path: "version", kind: .function, readable: true, writable: false),
                            ],
                            execution: [:]
                        )

                        package func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            switch member {
                            case "version":
                                return try codec.result(self.version())
                            default:
                                throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
                            }
                        }

                        package func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }

                        package func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }
                    }
                    """#
            )
        }

        @Test("@JSRootBridge on an open class: generated members are public")
        func openRootBridge() {
            assertBridgeExpansion(
                #"""
                @JSRootBridge
                open class OpenRoot: @unchecked Sendable {
                    @JSMethod func platform() -> String { "ios" }
                }
                """#,
                expandedSource: #"""

                    open class OpenRoot: @unchecked Sendable {
                        func platform() -> String { "ios" }
                    }

                    extension OpenRoot: nonisolated JSBridgeExportable {
                        public nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "",
                            isRoot: true,
                            capabilities: [
                                .init(path: "platform", kind: .function, readable: true, writable: false),
                            ],
                            execution: [:]
                        )

                        public func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            switch member {
                            case "platform":
                                codec._checkImplicitExecution(Self.self, "platform", #fileID)
                                return try codec.result(self.platform())
                            default:
                                throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")
                            }
                        }

                        public func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }

                        public func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {
                            throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")
                        }
                    }
                    """#
            )
        }

        @Test("@JSRootBridge on a class written internal: no access modifier is generated")
        func internalRootBridge() {
            assertBridgeExpansion(
                #"""
                @JSRootBridge
                internal final class InternalRoot: Sendable {
                    @JSMethod func platform() -> String { "ios" }
                }
                """#,
                expandedSource: #"""

                    internal final class InternalRoot: Sendable {
                        func platform() -> String { "ios" }
                    }

                    extension InternalRoot: nonisolated JSBridgeExportable {
                        nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "",
                            isRoot: true,
                            capabilities: [
                                .init(path: "platform", kind: .function, readable: true, writable: false),
                            ],
                            execution: [:]
                        )

                        func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            switch member {
                            case "platform":
                                codec._checkImplicitExecution(Self.self, "platform", #fileID)
                                return try codec.result(self.platform())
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
    }
#endif
