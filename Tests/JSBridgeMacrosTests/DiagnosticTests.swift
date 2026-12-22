#if os(macOS)
    import SwiftSyntaxMacrosGenericTestSupport
    import Testing

    // One test per validation rule of the bridge macros, with the exact message, position and fix-it. A declaration
    // with an error gets no adapter, so the expanded source is the declaration without its marker attributes.

    @Suite("Bridge diagnostics")
    struct DiagnosticTests {
        @Test("A struct cannot be a bridge")
        func structIsRejected() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                struct Settings {}
                """#,
                expandedSource: #"""

                    struct Settings {}
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "@JSBridge / @JSRootBridge can only be applied to classes or actors. Found on "
                            + "struct Settings.",
                        line: 1,
                        column: 1
                    )
                ]
            )
        }

        @Test("Enums and protocols cannot be bridges")
        func enumAndProtocolAreRejected() {
            assertBridgeExpansion(
                #"""
                @JSRootBridge
                enum Root {}

                @JSBridge
                protocol Service {}
                """#,
                expandedSource: #"""

                    enum Root {}
                    protocol Service {}
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "@JSBridge / @JSRootBridge can only be applied to classes or actors. Found on "
                            + "enum Root.",
                        line: 1,
                        column: 1
                    ),
                    DiagnosticSpec(
                        message: "@JSBridge / @JSRootBridge can only be applied to classes or actors. Found on "
                            + "protocol Service.",
                        line: 4,
                        column: 1
                    ),
                ]
            )
        }

        @Test("@JSBridge and @JSRootBridge together")
        func bothBridgeAttributes() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                @JSRootBridge
                final class Both: Sendable {}
                """#,
                expandedSource: #"""

                    final class Both: Sendable {}
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "Class Both cannot have both @JSBridge and @JSRootBridge.",
                        line: 1,
                        column: 1
                    )
                ]
            )
        }

        @Test("A generic bridge type")
        func genericBridge() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                final class Box<Value>: Sendable {}
                """#,
                expandedSource: #"""

                    final class Box<Value>: Sendable {}
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "Bridge class Box must not declare type parameters.",
                        line: 2,
                        column: 16
                    )
                ]
            )
        }

        @Test("A private bridge type and a private enclosing type")
        func privateBridge() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                private final class Hidden: Sendable {}

                private enum Outer {
                    @JSBridge
                    final class Inner: Sendable {}
                }
                """#,
                expandedSource: #"""

                    private final class Hidden: Sendable {}

                    private enum Outer {
                        final class Inner: Sendable {}
                    }
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "Bridge class Hidden must be internal, package or public so the generated "
                            + "adapter can access it.",
                        line: 2,
                        column: 21
                    ),
                    DiagnosticSpec(
                        message: "Enum Outer enclosing bridge class Inner must be internal, package or public "
                            + "so the generated adapter can access it.",
                        line: 6,
                        column: 17
                    ),
                ]
            )
        }

        @Test("A namespace that is not an identifier")
        func invalidNamespace() {
            assertBridgeExpansion(
                #"""
                @JSBridge("user-profile")
                final class Profile: Sendable {}
                """#,
                expandedSource: #"""

                    final class Profile: Sendable {}
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "Invalid identifier 'user-profile' for bridge namespace in Profile. "
                            + "Identifiers must start with a letter or underscore and contain only "
                            + "alphanumeric characters and underscores. Characters like '$', '-' or spaces "
                            + "are not allowed.",
                        line: 1,
                        column: 11
                    )
                ]
            )
        }

        @Test("A reserved namespace, with a rename fix-it")
        func reservedNamespace() {
            assertBridgeExpansion(
                #"""
                @JSBridge("dispose")
                final class Disposer: Sendable {}

                @JSBridge
                final class Then: Sendable {}
                """#,
                expandedSource: #"""

                    final class Disposer: Sendable {}
                    final class Then: Sendable {}
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "Name 'dispose' for bridge namespace in Disposer is reserved by the "
                            + "JavaScript bridge client (on the root bridge object) and would be "
                            + "unreachable from JavaScript. Choose another name, e.g. "
                            + #"@JSBridge("disposeNative")."#,
                        line: 1,
                        column: 11,
                        fixIts: [FixItSpec(message: "Rename to 'disposeNative'")]
                    ),
                    DiagnosticSpec(
                        message: "Name 'then' for bridge namespace in Then is reserved by the JavaScript "
                            + "bridge client (at any level) and would be unreachable from JavaScript. "
                            + #"Choose another name, e.g. @JSBridge("thenNative")."#,
                        line: 5,
                        column: 13,
                        fixIts: [FixItSpec(message: "Rename to 'thenNative'")]
                    ),
                ],
                fixedSource: #"""
                    @JSBridge("disposeNative")
                    final class Disposer: Sendable {}

                    @JSBridge("thenNative")
                    final class Then: Sendable {}
                    """#
            )
        }

        @Test("Explicit names must be string literals")
        func nonLiteralNames() {
            assertBridgeExpansion(
                #"""
                let name = "user"

                @JSBridge(name)
                final class Named: Sendable {
                    @JSMethod(name) func a() {}
                    @JSProperty(name) let b: Int32 = 0
                    @JSProperty(writable: isWritable) var c: Int32 = 0
                    @JSMethod @JSRunOn(execution) func d() {}
                }
                """#,
                expandedSource: #"""
                    let name = "user"
                    final class Named: Sendable {
                        func a() {}
                        let b: Int32 = 0
                        var c: Int32 = 0
                        func d() {}
                    }
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "The name passed to @JSBridge must be a string literal.",
                        line: 3,
                        column: 11
                    ),
                    DiagnosticSpec(
                        message: "The name passed to @JSMethod must be a string literal.",
                        line: 5,
                        column: 15
                    ),
                    DiagnosticSpec(
                        message: "The name passed to @JSProperty must be a string literal.",
                        line: 6,
                        column: 17
                    ),
                    DiagnosticSpec(
                        message: "The writable argument of @JSProperty must be written as true or false.",
                        line: 7,
                        column: 27
                    ),
                    DiagnosticSpec(
                        message: "@JSRunOn takes .main, .background or .io, written directly.",
                        line: 8,
                        column: 15
                    ),
                ]
            )
        }

        @Test("Static members, initializers and subscripts cannot be methods")
        func methodShapes() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                final class Shapes: Sendable {
                    @JSMethod static func make() {}
                    @JSMethod class func build() {}
                    @JSMethod init() {}
                    @JSMethod subscript(index: Int) -> Int { index }
                    @JSMethod var value: Int32 { 0 }
                }
                """#,
                expandedSource: #"""

                    final class Shapes: Sendable {
                        static func make() {}
                        class func build() {}
                        init() {}
                        subscript(index: Int) -> Int { index }
                        var value: Int32 { 0 }
                    }
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "@JSMethod 'make' in Shapes must be an instance method; static and class "
                            + "methods are unsupported.",
                        line: 3,
                        column: 27
                    ),
                    DiagnosticSpec(
                        message: "@JSMethod 'build' in Shapes must be an instance method; static and class "
                            + "methods are unsupported.",
                        line: 4,
                        column: 26
                    ),
                    DiagnosticSpec(
                        message: "@JSMethod can only be applied to instance methods; found on an initializer.",
                        line: 5,
                        column: 5
                    ),
                    DiagnosticSpec(
                        message: "@JSMethod can only be applied to instance methods; found on a subscript.",
                        line: 6,
                        column: 5
                    ),
                    DiagnosticSpec(
                        message: "@JSMethod can only be applied to instance methods; use @JSProperty for "
                            + "properties.",
                        line: 7,
                        column: 5
                    ),
                ]
            )
        }

        @Test("Generic methods, variadic, inout and function-typed parameters and results")
        func unsupportedSignatures() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                final class Signatures: Sendable {
                    @JSMethod func generic<T: Codable>(value: T) {}
                    @JSMethod func opaque(value: some Codable) {}
                    @JSMethod func variadic(values: String...) {}
                    @JSMethod func mutate(value: inout Int32) {}
                    @JSMethod func callback(done: @escaping @Sendable () -> Void) {}
                    @JSMethod func optionalCallback(done: (() -> Void)?) {}
                    @JSMethod func factory() -> () -> Void { {} }
                }
                """#,
                expandedSource: #"""

                    final class Signatures: Sendable {
                        func generic<T: Codable>(value: T) {}
                        func opaque(value: some Codable) {}
                        func variadic(values: String...) {}
                        func mutate(value: inout Int32) {}
                        func callback(done: @escaping @Sendable () -> Void) {}
                        func optionalCallback(done: (() -> Void)?) {}
                        func factory() -> () -> Void { {} }
                    }
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "@JSMethod 'generic' in Signatures must not declare type parameters (generic "
                            + "methods are unsupported).",
                        line: 3,
                        column: 27
                    ),
                    DiagnosticSpec(
                        message: "@JSMethod 'opaque' in Signatures must not declare type parameters (generic "
                            + "methods are unsupported).",
                        line: 4,
                        column: 27
                    ),
                    DiagnosticSpec(
                        message: "@JSMethod 'variadic' in Signatures: variadic parameter 'values' is "
                            + "unsupported; use an array parameter instead.",
                        line: 5,
                        column: 29
                    ),
                    DiagnosticSpec(
                        message: "@JSMethod 'mutate' in Signatures: inout parameter 'value' is unsupported.",
                        line: 6,
                        column: 27
                    ),
                    DiagnosticSpec(
                        message: "@JSMethod 'callback' in Signatures: parameter 'done' has a function type; "
                            + "callbacks are unsupported.",
                        line: 7,
                        column: 29
                    ),
                    DiagnosticSpec(
                        message: "@JSMethod 'optionalCallback' in Signatures: parameter 'done' has a function "
                            + "type; callbacks are unsupported.",
                        line: 8,
                        column: 37
                    ),
                    DiagnosticSpec(
                        message: "@JSMethod 'factory' in Signatures must not return a function type; callbacks "
                            + "are unsupported.",
                        line: 9,
                        column: 33
                    ),
                ]
            )
        }

        @Test("Implicitly unwrapped optional parameters, with a fix-it")
        func implicitlyUnwrappedParameter() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                final class Unwrapped: Sendable {
                    @JSMethod func set(name: String!) {}
                }
                """#,
                expandedSource: #"""

                    final class Unwrapped: Sendable {
                        func set(name: String!) {}
                    }
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "@JSMethod 'set' in Unwrapped: parameter 'name' is an implicitly unwrapped "
                            + "optional; declare it 'String?' instead.",
                        line: 3,
                        column: 30,
                        fixIts: [FixItSpec(message: "Use 'String?'")]
                    )
                ],
                fixedSource: #"""
                    @JSBridge
                    final class Unwrapped: Sendable {
                        @JSMethod func set(name: String?) {}
                    }
                    """#
            )
        }

        @Test("Private and fileprivate members")
        func privateMembers() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                final class Secrets: Sendable {
                    @JSMethod private func hidden() {}
                    @JSMethod fileprivate func alsoHidden() {}
                    @JSProperty private let token: String = ""
                    @JSMethod public func visible() {}
                    @JSMethod package func packageVisible() {}
                }
                """#,
                expandedSource: #"""

                    final class Secrets: Sendable {
                        private func hidden() {}
                        fileprivate func alsoHidden() {}
                        private let token: String = ""
                        public func visible() {}
                        package func packageVisible() {}
                    }
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "@JSMethod 'hidden' in Secrets must be internal, package or public so the "
                            + "generated adapter can access it.",
                        line: 3,
                        column: 28
                    ),
                    DiagnosticSpec(
                        message: "@JSMethod 'alsoHidden' in Secrets must be internal, package or public so the "
                            + "generated adapter can access it.",
                        line: 4,
                        column: 32
                    ),
                    DiagnosticSpec(
                        message: "@JSProperty 'token' in Secrets must be internal, package or public so the "
                            + "generated adapter can access it.",
                        line: 5,
                        column: 29
                    ),
                ]
            )
        }

        @Test("Member names that are not identifiers")
        func invalidMemberNames() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                final class Names: Sendable {
                    @JSMethod("do-it") func doIt() {}
                    @JSProperty("1st") let first: Int32 = 1
                }
                """#,
                expandedSource: #"""

                    final class Names: Sendable {
                        func doIt() {}
                        let first: Int32 = 1
                    }
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "Invalid identifier 'do-it' for method 'doIt' in Names. Identifiers must "
                            + "start with a letter or underscore and contain only alphanumeric characters "
                            + "and underscores. Characters like '$', '-' or spaces are not allowed.",
                        line: 3,
                        column: 15
                    ),
                    DiagnosticSpec(
                        message: "Invalid identifier '1st' for property 'first' in Names. Identifiers must "
                            + "start with a letter or underscore and contain only alphanumeric characters "
                            + "and underscores. Characters like '$', '-' or spaces are not allowed.",
                        line: 4,
                        column: 17
                    ),
                ]
            )
        }

        @Test("Reserved member names, with rename fix-its")
        func reservedMemberNames() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                final class Promise: Sendable {
                    @JSMethod func then() {}
                    @JSProperty("__proto__") let proto: String = ""
                    @JSMethod func dispose() {}
                }

                @JSRootBridge
                final class Root: Sendable {
                    @JSMethod func toString() -> String { "" }
                    @JSProperty(writable: false) let onEvent: String = ""
                }
                """#,
                expandedSource: #"""

                    final class Promise: Sendable {
                        func then() {}
                        let proto: String = ""
                        func dispose() {}
                    }
                    final class Root: Sendable {
                        func toString() -> String { "" }
                        let onEvent: String = ""
                    }
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "Name 'then' for method 'then' in Promise is reserved by the JavaScript "
                            + "bridge client (at any level) and would be unreachable from JavaScript. "
                            + #"Choose another name, e.g. @JSMethod("thenNative")."#,
                        line: 3,
                        column: 20,
                        fixIts: [FixItSpec(message: "Rename to 'thenNative'")]
                    ),
                    DiagnosticSpec(
                        message: "Name '__proto__' for property 'proto' in Promise is reserved by the "
                            + "JavaScript bridge client (at any level) and would be unreachable from "
                            + #"JavaScript. Choose another name, e.g. @JSProperty("__proto__Native")."#,
                        line: 4,
                        column: 17,
                        fixIts: [FixItSpec(message: "Rename to '__proto__Native'")]
                    ),
                    DiagnosticSpec(
                        message: "Name 'toString' for method 'toString' in Root is reserved by the JavaScript "
                            + "bridge client (on the root bridge object) and would be unreachable from "
                            + #"JavaScript. Choose another name, e.g. @JSMethod("toStringNative")."#,
                        line: 10,
                        column: 20,
                        fixIts: [FixItSpec(message: "Rename to 'toStringNative'")]
                    ),
                    DiagnosticSpec(
                        message: "Name 'onEvent' for property 'onEvent' in Root is reserved by the JavaScript "
                            + "bridge client (on the root bridge object) and would be unreachable from "
                            + #"JavaScript. Choose another name, e.g. @JSProperty("onEventNative")."#,
                        line: 11,
                        column: 38,
                        fixIts: [FixItSpec(message: "Rename to 'onEventNative'")]
                    ),
                ],
                fixedSource: #"""
                    @JSBridge
                    final class Promise: Sendable {
                        @JSMethod("thenNative") func then() {}
                        @JSProperty("__proto__Native") let proto: String = ""
                        @JSMethod func dispose() {}
                    }

                    @JSRootBridge
                    final class Root: Sendable {
                        @JSMethod("toStringNative") func toString() -> String { "" }
                        @JSProperty("onEventNative", writable: false) let onEvent: String = ""
                    }
                    """#
            )
        }

        @Test("Overloads and explicit names collide on one JavaScript name")
        func duplicateMethods() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                final class Overloads: Sendable {
                    @JSMethod func load(id: String) {}
                    @JSMethod func load(ids: [String]) {}
                    @JSMethod("load") func fetch() {}
                }
                """#,
                expandedSource: #"""

                    final class Overloads: Sendable {
                        func load(id: String) {}
                        func load(ids: [String]) {}
                        func fetch() {}
                    }
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "Duplicate method name or overload 'load' found in class Overloads. Overloads "
                            + "are not supported.",
                        line: 4,
                        column: 20
                    ),
                    DiagnosticSpec(
                        message: "Duplicate method name or overload 'load' found in class Overloads. Overloads "
                            + "are not supported.",
                        line: 5,
                        column: 28
                    ),
                ]
            )
        }

        @Test("@JSProperty on methods and static properties, and multiple bindings")
        func propertyShapes() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                final class Props: Sendable {
                    @JSProperty func value() -> Int32 { 0 }
                    @JSProperty static let shared: Int32 = 0
                    @JSProperty let a: Int32 = 0, b: Int32 = 1
                }
                """#,
                expandedSource: #"""

                    final class Props: Sendable {
                        func value() -> Int32 { 0 }
                        static let shared: Int32 = 0
                        let a: Int32 = 0, b: Int32 = 1
                    }
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "peer macro can only be applied to a single variable",
                        line: 5,
                        column: 5
                    ),
                    DiagnosticSpec(
                        message: "@JSProperty can only be applied to instance properties; use @JSMethod for "
                            + "methods.",
                        line: 3,
                        column: 5
                    ),
                    DiagnosticSpec(
                        message: "@JSProperty 'shared' in Props must be an instance property; static and class "
                            + "properties are unsupported.",
                        line: 4,
                        column: 28
                    ),
                    DiagnosticSpec(
                        message: "@JSProperty must be applied to a single named property.",
                        line: 5,
                        column: 5
                    ),
                ]
            )
        }

        @Test("Two properties with one JavaScript name")
        func duplicateProperties() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                final class Props: Sendable {
                    @JSProperty let mode: String = ""
                    @JSProperty("mode") let otherMode: String = ""
                }
                """#,
                expandedSource: #"""

                    final class Props: Sendable {
                        let mode: String = ""
                        let otherMode: String = ""
                    }
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "Duplicate property name 'mode' found in class Props.",
                        line: 4,
                        column: 29
                    )
                ]
            )
        }

        @Test("writable: true on a let, with a fix-it")
        func writableLet() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                @MainActor final class Props {
                    @JSProperty(writable: true) let mode: String = ""
                }
                """#,
                expandedSource: #"""

                    @MainActor final class Props {
                        let mode: String = ""
                    }
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "@JSProperty on 'mode' in Props requests writable access, but the property is "
                            + "declared as 'let'. A writable JavaScript property must be declared as 'var'.",
                        line: 3,
                        column: 33,
                        fixIts: [FixItSpec(message: "Replace 'let' with 'var'")]
                    )
                ],
                fixedSource: #"""
                    @JSBridge
                    @MainActor final class Props {
                        @JSProperty(writable: true) var mode: String = ""
                    }
                    """#
            )
        }

        @Test("writable: true on get-only and privately settable properties")
        func writableWithoutSetter() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                @MainActor final class Props {
                    @JSProperty(writable: true) var computed: String { "" }
                    @JSProperty(writable: true) var explicitGet: String { get { "" } }
                    @JSProperty(writable: true) private(set) var count: Int32 = 0
                    @JSProperty(writable: true) fileprivate(set) var other: Int32 = 0
                    @JSProperty(writable: true) public internal(set) var fine: Int32 = 0
                }
                """#,
                expandedSource: #"""

                    @MainActor final class Props {
                        var computed: String { "" }
                        var explicitGet: String { get { "" } }
                        private(set) var count: Int32 = 0
                        fileprivate(set) var other: Int32 = 0
                        public internal(set) var fine: Int32 = 0
                    }
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "@JSProperty on 'computed' in Props requests writable access, but the "
                            + "property has no setter.",
                        line: 3,
                        column: 37
                    ),
                    DiagnosticSpec(
                        message: "@JSProperty on 'explicitGet' in Props requests writable access, but the "
                            + "property has no setter.",
                        line: 4,
                        column: 37
                    ),
                    DiagnosticSpec(
                        message: "@JSProperty(writable: true) on 'count' in Props requires a setter that is "
                            + "not private or fileprivate.",
                        line: 5,
                        column: 33
                    ),
                    DiagnosticSpec(
                        message: "@JSProperty(writable: true) on 'other' in Props requires a setter that is "
                            + "not private or fileprivate.",
                        line: 6,
                        column: 33
                    ),
                ]
            )
        }

        @Test("A method and a property with the same path")
        func methodAndPropertyPath() {
            assertBridgeExpansion(
                #"""
                @JSBridge("api")
                final class Paths: Sendable {
                    @JSMethod func status() -> String { "" }
                    @JSProperty("status") let currentStatus: String = ""
                }
                """#,
                expandedSource: #"""

                    final class Paths: Sendable {
                        func status() -> String { "" }
                        let currentStatus: String = ""
                    }
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "Duplicate protocol path 'api:status' found in property 'currentStatus' of "
                            + "Paths. Collides with method 'status' in Paths.",
                        line: 4,
                        column: 31
                    )
                ]
            )
        }

        @Test("Properties need an explicit type annotation")
        func missingTypeAnnotation() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                @MainActor final class Props {
                    @JSProperty var theme = "light"
                }
                """#,
                expandedSource: #"""

                    @MainActor final class Props {
                        var theme = "light"
                    }
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "@JSProperty 'theme' in Props needs an explicit type annotation.",
                        line: 3,
                        column: 21
                    )
                ]
            )
        }

        @Test("@JSRunOn(.background) / .io require nonisolated, with a fix-it")
        func backgroundRequiresNonisolated() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                @MainActor final class Work {
                    @JSMethod @JSRunOn(.background)
                    func crunch() -> Int32 { 0 }

                    @JSMethod @JSRunOn(.io) public func read() {}

                    @JSProperty @JSRunOn(.background) var size: Int64 { 0 }
                }

                @JSBridge
                actor Store {
                    @JSMethod @JSRunOn(.background) func compact() {}
                }
                """#,
                expandedSource: #"""

                    @MainActor final class Work {

                        func crunch() -> Int32 { 0 }

                        public func read() {}

                        var size: Int64 { 0 }
                    }
                    actor Store {
                        func compact() {}
                    }
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "@JSRunOn(.background) requires 'crunch' to be nonisolated.",
                        line: 3,
                        column: 15,
                        fixIts: [FixItSpec(message: "Add 'nonisolated'")]
                    ),
                    DiagnosticSpec(
                        message: "@JSRunOn(.io) requires 'read' to be nonisolated.",
                        line: 6,
                        column: 15,
                        fixIts: [FixItSpec(message: "Add 'nonisolated'")]
                    ),
                    DiagnosticSpec(
                        message: "@JSRunOn(.background) requires 'size' to be nonisolated.",
                        line: 8,
                        column: 17,
                        fixIts: [FixItSpec(message: "Add 'nonisolated'")]
                    ),
                    DiagnosticSpec(
                        message: "@JSRunOn(.background) requires 'compact' to be nonisolated.",
                        line: 13,
                        column: 15,
                        fixIts: [FixItSpec(message: "Add 'nonisolated'")]
                    ),
                ],
                fixedSource: #"""
                    @JSBridge
                    @MainActor final class Work {
                        @JSMethod @JSRunOn(.background)
                        nonisolated func crunch() -> Int32 { 0 }

                        @JSMethod @JSRunOn(.io) public nonisolated func read() {}

                        @JSProperty @JSRunOn(.background) nonisolated var size: Int64 { 0 }
                    }

                    @JSBridge
                    actor Store {
                        @JSMethod @JSRunOn(.background) nonisolated func compact() {}
                    }
                    """#
            )
        }

        @Test("@JSRunOn(.background) cannot move a @MainActor member")
        func backgroundOnMainActorMember() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                final class Work: Sendable {
                    @JSMethod @JSRunOn(.background) @MainActor func crunch() {}
                }
                """#,
                expandedSource: #"""

                    final class Work: Sendable {
                        @MainActor func crunch() {}
                    }
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "@JSRunOn(.background) cannot be applied to 'crunch', which is @MainActor; "
                            + "remove @MainActor and write it nonisolated.",
                        line: 3,
                        column: 15
                    )
                ]
            )
        }

        @Test("@JSRunOn(.background) in a nonisolated class is redundant")
        func redundantBackgroundInNonisolatedClass() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                nonisolated final class Work: Sendable {
                    @JSMethod @JSRunOn(.background) func crunch() {}
                    @JSMethod @JSRunOn(.io) func read() {}
                }
                """#,
                expandedSource: #"""

                    nonisolated final class Work: Sendable {
                        func crunch() {}
                        func read() {}
                    }

                    extension Work: nonisolated JSBridgeExportable {
                        nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "work",
                            isRoot: false,
                            capabilities: [
                                .init(path: "work", kind: .namespace, readable: true, writable: false),
                                .init(path: "work:crunch", kind: .function, readable: true, writable: false),
                                .init(path: "work:read", kind: .function, readable: true, writable: false),
                            ],
                            execution: ["crunch": .background, "read": .io]
                        )

                        @concurrent nonisolated func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            switch member {
                            case "crunch":
                                self.crunch()
                                return .void
                            case "read":
                                await withTaskExecutorPreference(codec.configuration.executors.io) {
                                    await { @concurrent () async -> Void in
                                        self.read()
                                    }()
                                }
                                return .void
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
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "@JSRunOn(.background) on 'crunch' is redundant: Work is nonisolated, so its "
                            + "members already run off the main thread.",
                        line: 3,
                        column: 15,
                        severity: .warning,
                        fixIts: [FixItSpec(message: "Remove @JSRunOn(.background)")]
                    )
                ],
                fixedSource: #"""
                    @JSBridge
                    nonisolated final class Work: Sendable {
                        @JSMethod func crunch() {}
                        @JSMethod @JSRunOn(.io) func read() {}
                    }
                    """#
            )
        }

        @Test("@JSRunOn(.main) on an async member, with a fix-it")
        func mainOnAsyncMember() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                final class Work: Sendable {
                    @JSMethod @JSRunOn(.main) func refresh() async {}
                }
                """#,
                expandedSource: #"""

                    final class Work: Sendable {
                        func refresh() async {}
                    }
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "@JSRunOn(.main) cannot be applied to async member 'refresh'; declare it "
                            + "@MainActor instead.",
                        line: 3,
                        column: 15,
                        fixIts: [FixItSpec(message: "Replace with @MainActor")]
                    )
                ],
                fixedSource: #"""
                    @JSBridge
                    final class Work: Sendable {
                        @JSMethod @MainActor func refresh() async {}
                    }
                    """#
            )
        }

        @Test("@JSRunOn(.main) in a @MainActor class or on a @MainActor member is redundant")
        func redundantMainInMainActorClass() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                @MainActor final class Panel {
                    @JSMethod @JSRunOn(.main) func show() {}
                }

                @JSBridge
                final class Other: Sendable {
                    @JSMethod @MainActor @JSRunOn(.main) func hide() {}
                }
                """#,
                expandedSource: #"""

                    @MainActor final class Panel {
                        func show() {}
                    }
                    final class Other: Sendable {
                        @MainActor func hide() {}
                    }

                    extension Panel: nonisolated JSBridgeExportable {
                        nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "panel",
                            isRoot: false,
                            capabilities: [
                                .init(path: "panel", kind: .namespace, readable: true, writable: false),
                                .init(path: "panel:show", kind: .function, readable: true, writable: false),
                            ],
                            execution: ["show": .main]
                        )

                        func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            switch member {
                            case "show":
                                self.show()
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

                    extension Other: nonisolated JSBridgeExportable {
                        nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "other",
                            isRoot: false,
                            capabilities: [
                                .init(path: "other", kind: .namespace, readable: true, writable: false),
                                .init(path: "other:hide", kind: .function, readable: true, writable: false),
                            ],
                            execution: ["hide": .main]
                        )

                        func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) async throws -> BridgeResult {
                            switch member {
                            case "hide":
                                await self.hide()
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
                        line: 8,
                        column: 26,
                        severity: .warning,
                        fixIts: [FixItSpec(message: "Remove @JSRunOn(.main)")]
                    ),
                ],
                fixedSource: #"""
                    @JSBridge
                    @MainActor final class Panel {
                        @JSMethod func show() {}
                    }

                    @JSBridge
                    final class Other: Sendable {
                        @JSMethod @MainActor func hide() {}
                    }
                    """#
            )
        }

        @Test("@JSRunOn(.main) cannot move an actor-isolated member, with a fix-it")
        func mainOnActorMember() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                actor Store {
                    @JSMethod @JSRunOn(.main) func showPanel() {}
                }
                """#,
                expandedSource: #"""

                    actor Store {
                        func showPanel() {}
                    }
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "@JSRunOn(.main) cannot move actor-isolated member 'showPanel' to the main "
                            + "thread; write it nonisolated.",
                        line: 3,
                        column: 15,
                        fixIts: [FixItSpec(message: "Add 'nonisolated'")]
                    )
                ],
                fixedSource: #"""
                    @JSBridge
                    actor Store {
                        @JSMethod @JSRunOn(.main) nonisolated func showPanel() {}
                    }
                    """#
            )
        }

        @Test("Markers outside a bridge type have no effect")
        func markersOutsideBridge() {
            assertBridgeExpansion(
                #"""
                final class Plain {
                    @JSMethod func a() {}
                    @JSProperty let b: Int32 = 0
                }

                @JSBridge
                final class Bridge: Sendable {}

                extension Bridge {
                    @JSMethod @JSRunOn(.main) func later() {}
                }
                """#,
                expandedSource: #"""
                    final class Plain {
                        func a() {}
                        let b: Int32 = 0
                    }
                    final class Bridge: Sendable {}

                    extension Bridge {
                        func later() {}
                    }

                    extension Bridge: nonisolated JSBridgeExportable {
                        nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "bridge",
                            isRoot: false,
                            capabilities: [
                                .init(path: "bridge", kind: .namespace, readable: true, writable: false),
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
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "@JSMethod has no effect outside a @JSBridge or @JSRootBridge type.",
                        line: 2,
                        column: 5,
                        severity: .warning
                    ),
                    DiagnosticSpec(
                        message: "@JSProperty has no effect outside a @JSBridge or @JSRootBridge type.",
                        line: 3,
                        column: 5,
                        severity: .warning
                    ),
                    DiagnosticSpec(
                        message: "@JSMethod has no effect outside a @JSBridge or @JSRootBridge type.",
                        line: 10,
                        column: 5,
                        severity: .warning
                    ),
                    DiagnosticSpec(
                        message: "@JSRunOn has no effect outside a @JSBridge or @JSRootBridge type.",
                        line: 10,
                        column: 15,
                        severity: .warning
                    ),
                ]
            )
        }

        @Test("Conflicting and stray markers inside a bridge type")
        func markerMisuseInsideBridge() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                final class Bridge: Sendable {
                    @JSMethod @JSProperty func both() {}
                    @JSRunOn(.main) func notExported() {}
                    #if DEBUG
                    @JSMethod func debugOnly() {}
                    #endif
                }
                """#,
                expandedSource: #"""

                    final class Bridge: Sendable {
                        func both() {}
                        func notExported() {}
                        #if DEBUG
                        func debugOnly() {}
                        #endif
                    }
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "A member cannot have both @JSMethod and @JSProperty.",
                        line: 3,
                        column: 15
                    ),
                    DiagnosticSpec(
                        message: "@JSRunOn has no effect on a member without @JSMethod or @JSProperty.",
                        line: 4,
                        column: 5,
                        severity: .warning
                    ),
                    DiagnosticSpec(
                        message: "Bridge members cannot be declared inside '#if'; move the condition into the "
                            + "member's body.",
                        line: 6,
                        column: 5
                    ),
                ]
            )
        }

        @Test("@JSRunOn on a bridge type")
        func runOnOnType() {
            assertBridgeExpansion(
                #"""
                @JSBridge
                @JSRunOn(.background)
                final class Bridge: Sendable {}
                """#,
                expandedSource: #"""

                    final class Bridge: Sendable {}

                    extension Bridge: nonisolated JSBridgeExportable {
                        nonisolated static let bridgeDescriptor = BridgeDescriptor(
                            namespace: "bridge",
                            isRoot: false,
                            capabilities: [
                                .init(path: "bridge", kind: .namespace, readable: true, writable: false),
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
                    """#,
                diagnostics: [
                    DiagnosticSpec(
                        message: "@JSRunOn applies to members. To choose where all members of a bridge run, "
                            + "write the type @MainActor or nonisolated, or make it an actor.",
                        line: 2,
                        column: 1
                    )
                ]
            )
        }
    }
#endif
