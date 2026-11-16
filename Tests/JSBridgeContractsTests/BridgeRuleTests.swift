import Testing

@testable import JSBridgeContractsKit
@testable import JSBridgeCore

@Suite("Rules across bridge types")
struct CrossTypeRuleTests {
    @Test("Only one root bridge")
    func oneRoot() {
        let generation = generate(
            """
            @JSRootBridge final class First { @JSMethod func a() {} }
            @JSRootBridge actor Second { @JSMethod func b() {} }
            """)
        #expect(generation.output == nil)
        #expect(
            messages(generation.diagnostics, .error) == [
                "Multiple @JSRootBridge types found (First, Second). Only one root bridge is allowed per application."
            ])
        #expect(generation.diagnostics.first?.position == SourcePosition(path: "Bridges.swift", line: 2, column: 21))
    }

    @Test("Namespaces are unique, also when one is derived from the type name")
    func uniqueNamespaces() {
        let generation = generate(
            """
            @JSBridge final class Profile { @JSMethod func a() {} }
            enum V2 { @JSBridge("profile") final class Other { @JSMethod func a() {} } }
            """)
        #expect(
            messages(generation.diagnostics, .error) == [
                "Duplicate bridge namespace 'profile' declared in class V2.Other. It is already declared by class "
                    + "Profile."
            ])
        // At the explicit name.
        #expect(generation.diagnostics.first?.position == SourcePosition(path: "Bridges.swift", line: 2, column: 21))
    }

    @Test("A root member cannot have the name of a namespace")
    func pathEqualsNamespace() {
        let generation = generate(
            """
            @JSRootBridge final class Root {
                @JSMethod func user() {}
                @JSProperty("settings") var config: String = ""
            }
            @JSBridge("user") final class UserBridge { @JSMethod func name() -> String { "" } }
            @JSBridge final class Settings { @JSMethod func get() {} }
            """)
        #expect(
            messages(generation.diagnostics, .error) == [
                "Path collision: the path 'user' of method 'user' in Root equals the namespace of class UserBridge. A "
                    + "name cannot be both a root member and a namespace.",
                "Path collision: the path 'settings' of property 'config' in Root equals the namespace of class "
                    + "Settings. A name cannot be both a root member and a namespace.",
            ])
    }

    @Test("Paths are unique across bridges")
    func uniquePaths() {
        // With unique namespaces, paths of different bridges cannot collide; a second bridge with a taken namespace is
        // reported once, for the namespace, not again for each of its paths.
        let generation = generate(
            """
            @JSBridge("shared") final class A { @JSMethod func f() {} }
            @JSBridge("shared") final class B { @JSMethod func f() {} }
            """)
        #expect(messages(generation.diagnostics, .error).count == 1)
        #expect(
            messages(generation.diagnostics, .error).first?.hasPrefix("Duplicate bridge namespace 'shared'") == true)
    }

    @Test("Bridges in different files are checked together")
    func acrossFiles() {
        let generation = BridgeContracts.generate([
            ContractSource(path: "a/One.swift", text: "@JSRootBridge final class One {}"),
            ContractSource(path: "b/Two.swift", text: "@JSRootBridge final class Two {}"),
        ])
        #expect(generation.diagnostics.map(\.position?.path) == ["b/Two.swift"])
    }
}

@Suite("TypeScript name clashes")
struct NameClashTests {
    @Test("Two DTOs with the same simple name")
    func sameSimpleName() {
        let generation = generate(
            """
            enum A { struct Item: Codable { let a: Int } }
            enum B { struct Item: Codable { let b: Int } }
            @JSBridge final class X { @JSMethod func f(a: A.Item, b: B.Item) {} }
            """)
        #expect(
            messages(generation.diagnostics, .error) == [
                "'B.Item' and 'A.Item' both map to the TypeScript name 'Item'. TypeScript cannot declare both in "
                    + "native-bridge-contracts.d.ts; rename one of them."
            ])
    }

    @Test("An ambiguous unqualified name is an error")
    func ambiguousName() {
        let generation = generate(
            """
            enum A { struct Item: Codable { let a: Int } }
            enum B { struct Item: Codable { let b: Int } }
            @JSBridge final class X { @JSMethod func f(item: Item) {} }
            """)
        #expect(
            messages(generation.diagnostics, .error) == [
                "'A.Item' and 'B.Item' both map to the TypeScript name 'Item'. TypeScript cannot declare both in "
                    + "native-bridge-contracts.d.ts; rename one of them."
            ])
    }

    @Test("A DTO named like a contract interface")
    func namedLikeContract() {
        let generation = generate(
            """
            struct IUserContract: Codable { let a: Int }
            struct NativeBridgeContract: Codable { let a: Int }
            @JSBridge final class User { @JSMethod func f(a: IUserContract, b: NativeBridgeContract) {} }
            """)
        #expect(
            messages(generation.diagnostics, .error) == [
                "'IUserContract' and the contract interface generated for bridge User both map to the TypeScript name "
                    + "'IUserContract'. TypeScript cannot declare both in native-bridge-contracts.d.ts; rename one of "
                    + "them.",
                "'NativeBridgeContract' and a generated contract interface both map to the TypeScript name "
                    + "'NativeBridgeContract'. TypeScript cannot declare both in native-bridge-contracts.d.ts; rename "
                    + "one of them.",
            ])
    }

    @Test("A DTO named like a helper alias clashes only when that alias is written")
    func namedLikeHelper() {
        let clash = generate(
            """
            struct Primitives: Codable { let a: JSONValue }
            @JSBridge final class X { @JSMethod func f() -> Primitives { fatalError() } }
            """)
        #expect(
            messages(clash.diagnostics, .error) == [
                "Declaration 'Primitives' is named 'Primitives', which clashes with a generated helper type alias in "
                    + "native-bridge-contracts.d.ts. Rename the type."
            ])
        let noClash = generate(
            """
            struct Primitives: Codable { let a: Int }
            @JSBridge final class X { @JSMethod func f() -> Primitives { fatalError() } }
            """)
        #expect(noClash.diagnostics.isEmpty)
    }
}

@Suite("Per-type name rules in the tool")
struct PerTypeRuleTests {
    static let source = """
        @JSRootBridge final class Root {
            @JSMethod func then() {}
            @JSMethod("toJSON") func json() {}
            @JSMethod("bad-name") func bad() {}
            @JSMethod func load() {}
            @JSMethod("load") func reload() {}
            @JSProperty var state: String = ""
            @JSProperty("state") var other: String = ""
            @JSProperty("load") var loadState: String = ""
        }
        @JSBridge("dispose") final class Disposer {}
        @JSBridge(name) final class Named {}
        """

    @Test("generate reports invalid, reserved and duplicate names with the macros' messages")
    func generateChecksNames() {
        let generation = generate(Self.source)
        #expect(
            messages(generation.diagnostics, .error) == [
                "The name passed to @JSBridge must be a string literal.",
                "Name 'then' for method 'then' in Root is reserved by the JavaScript bridge client (at any level) and "
                    + "would be unreachable from JavaScript. Choose another name, e.g. @JSMethod(\"thenNative\").",
                "Name 'toJSON' for method 'json' in Root is reserved by the JavaScript bridge client (on the root "
                    + "bridge object) and would be unreachable from JavaScript. Choose another name, e.g. "
                    + "@JSMethod(\"toJSONNative\").",
                "Invalid identifier 'bad-name' for method 'bad' in Root. Identifiers must start with a letter or "
                    + "underscore and contain only alphanumeric characters and underscores. Characters like '$', '-' or "
                    + "spaces are not allowed.",
                "Duplicate method name or overload 'load' found in class Root. Overloads are not supported.",
                "Duplicate property name 'state' found in class Root.",
                "Duplicate protocol path 'load' found in property 'loadState' of Root. Collides with method 'load' in "
                    + "Root.",
                "Name 'dispose' for bridge namespace in Disposer is reserved by the JavaScript bridge client (on the "
                    + "root bridge object) and would be unreachable from JavaScript. Choose another name, e.g. "
                    + "@JSBridge(\"disposeNative\").",
            ])
    }

    @Test("validate leaves the per-type rules to the macros")
    func validateSkipsPerTypeRules() {
        let generation = BridgeContracts.validate([ContractSource(path: "Bridges.swift", text: Self.source)])
        // The macros report all of these, the non-literal name included, when the code compiles.
        #expect(generation.diagnostics.isEmpty)
        #expect(generation.output != nil)
    }
}

@Suite("Shared name rules")
struct SharedNameRuleTests {
    @Test(
        "Identifiers are ASCII letters, digits and underscores, not starting with a digit",
        arguments: [
            ("name", true), ("_x1", true), ("X", true), ("1x", false), ("", false), ("a-b", false), ("a$", false),
            ("a b", false), ("é", false),
        ]
    )
    func identifiers(name: String, valid: Bool) {
        #expect(BridgeNameRules.isValidIdentifier(name) == valid)
    }

    @Test("Reserved names: then and __proto__ everywhere, the root proxy's names at the root")
    func reservedNames() {
        #expect(BridgeNameRules.reservedPlace("then", atRoot: false) == "at any level")
        #expect(BridgeNameRules.reservedPlace("__proto__", atRoot: true) == "at any level")
        #expect(BridgeNameRules.reservedPlace("toString", atRoot: true) == "on the root bridge object")
        #expect(BridgeNameRules.reservedPlace("toString", atRoot: false) == nil)
        #expect(
            BridgeNameRules.checkName("onEvent", for: "x", atRoot: true, attribute: "@JSMethod")?.message.hasSuffix(
                "e.g. @JSMethod(\"onEventNative\").") == true)
        #expect(BridgeNameRules.checkName("bad name", for: "x", atRoot: true, attribute: "@JSMethod") != nil)
        #expect(BridgeNameRules.checkName("fine", for: "x", atRoot: true, attribute: "@JSMethod") == nil)
    }

    @Test("Duplicate members: later methods, later properties, and properties named like a method")
    func duplicates() {
        let member = { (name: String) in BridgeNameRules.Member(jsName: name, swiftName: name) }
        let duplicates = BridgeNameRules.duplicateMembers(
            methods: ["a", "b", "a", "a"].map(member),
            properties: ["c", "b", "c", "a"].map(member)
        )
        #expect(
            duplicates == [
                .method(index: 2), .method(index: 3), .path(propertyIndex: 1, methodIndex: 1), .property(index: 2),
                .path(propertyIndex: 3, methodIndex: 0),
            ])
    }

    @Test("The runtime's registration checks use the same reserved names and identifier rule")
    func runtimeMirrorsSharedRules() {
        #expect(NameRules.reservedEverywhere == BridgeNameRules.reservedAnywhere)
        #expect(NameRules.reservedAtRoot == BridgeNameRules.reservedAtRoot)
        for name in ["name", "_x1", "1x", "", "a-b", "a$", "é", "Z9_"] {
            #expect(NameRules.isIdentifier(name) == BridgeNameRules.isValidIdentifier(name), "\(name)")
        }
        #expect(BridgeNameRules.path(namespace: "user", member: "greet") == "user\(BridgeConstants.pathSeparator)greet")
    }
}
