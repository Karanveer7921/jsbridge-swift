import Testing

@testable import JSBridgeContractsKit

@Suite("Helper aliases")
struct HelperAliasTests {
    @Test("No helper is written when no member uses a date or KAny")
    func none() {
        let output = contract(
            """
            @JSBridge final class A { @JSMethod func f(x: Int) -> String { "" } }
            """)
        #expect(!output.contains("export type"))
        #expect(
            output.hasSuffix(
                """
                 */

                export interface IAContract {
                  f(x: number): Promise<string>;
                }

                export interface NativeBridgeContract {
                  readonly a: IAContract;
                }

                """))
    }

    @Test("A date alone writes NativeClass, BridgeType and KDate, and nothing for KAny")
    func dateOnly() {
        let document = ContractDocument(contract("@JSBridge final class A { @JSMethod func f() -> Date { .now } }"))
        #expect(
            document.names.filter(TypeScriptRenderer.helperNames.contains) == ["NativeClass", "BridgeType", "KDate"])
        #expect(
            document["KDate"] == "export type KDate = BridgeType<string, Date, NativeClass<\"Foundation\", \"Date\">>;")
    }

    @Test("KAny alone writes JSPrimitives, Primitives = JSPrimitives and KAny, without KPrimitives")
    func anyOnly() {
        let output = contract("@JSBridge final class A { @JSMethod func f(v: JSONValue) {} }")
        #expect(
            output.contains(
                """
                 */

                export type JSPrimitives = string | number | boolean | null | undefined;
                export type Primitives = JSPrimitives;

                export type KAny =
                  | Primitives
                  | Array<KAny>
                  | { [key: string]: KAny };

                export interface IAContract {
                """))
        #expect(!output.contains("KPrimitives") && !output.contains("NativeClass"))
    }

    @Test("A date and KAny write KPrimitives = KDate and Primitives = JSPrimitives | KPrimitives")
    func dateAndAny() {
        let document = ContractDocument(
            contract("@JSBridge final class A { @JSMethod func f(v: JSONObject) -> Date? { nil } }"))
        #expect(
            document.names.filter(TypeScriptRenderer.helperNames.contains) == [
                "NativeClass", "BridgeType", "KDate", "JSPrimitives", "KPrimitives", "Primitives", "KAny",
            ])
        #expect(document["KPrimitives"] == "export type KPrimitives = KDate;")
        #expect(document["Primitives"] == "export type Primitives = JSPrimitives | KPrimitives;")
        #expect(
            document["IAContract"]?.contains("f(v: { [key: string]: KAny }): Promise<KDate | null>;") == true)
    }

    @Test("A KAny used only inside a DTO still writes the helpers")
    func anyInsideDTO() {
        let output = contract(
            """
            struct Box: Codable { let value: JSONValue }
            @JSBridge final class A { @JSMethod func f() -> Box { fatalError() } }
            """)
        #expect(output.contains("export type KAny ="))
        #expect(output.contains("  value: KAny;"))
    }
}

@Suite("DTO order")
struct DeclarationOrderTests {
    @Test("DTOs are written in first-reference order, first in, first out")
    func breadthFirst() {
        let document = ContractDocument(
            contract(
                """
                struct A: Codable { let c: C }
                struct B: Codable { let d: D }
                struct C: Codable { let e: E }
                struct D: Codable { let x: Int }
                struct E: Codable { let x: Int }
                enum F: String, Codable { case one }
                @JSBridge final class First {
                    @JSMethod func a() -> A { fatalError() }
                }
                @JSBridge final class Second {
                    @JSMethod func b(b: B, again: A) -> F { .one }
                }
                """))
        // Bridge members queue A, B, F; rendering A queues C, B queues D, C queues E.
        #expect(Array(document.names.prefix(6)) == ["A", "B", "F", "C", "D", "E"])
    }

    @Test("A DTO used in several places is written once")
    func writtenOnce() {
        let document = ContractDocument(
            contract(
                """
                struct User: Codable { let friend: User?; let all: [User] }
                @JSBridge final class A {
                    @JSMethod func f(u: User) -> [User] { [] }
                    @JSProperty var current: User
                }
                """))
        #expect(document.names.filter { $0 == "User" }.count == 1)
        #expect(document["User"] == "export interface User {\n  friend?: User | null;\n  all: Array<User>;\n}")
    }
}

@Suite("Contract interface names")
struct InterfaceNameTests {
    static func name(_ namespace: String, used: Set<String> = []) -> String {
        var used = used.union(["NativeBridgeContract", "RootBridgeContract"])
        return TypeScriptRenderer.interfaceName(for: namespace, used: &used)
    }

    @Test(
        "I + PascalCase(namespace) + Contract",
        arguments: [
            ("user", "IUserContract"),
            ("storageUtils", "IStorageUtilsContract"),
            ("dataBridge", "IDataBridgeContract"),
            ("nestedBridge", "INestedBridgeContract"),
            ("snake_case_name", "ISnakeCaseNameContract"),
            ("kebab-name", "IKebabNameContract"),
            ("v2Api", "IV2ApiContract"),
            ("HTTPServer", "IHTTPServerContract"),
            ("a$b", "IAbContract"),
            ("_private", "IPrivateContract"),
            // Leading digits are dropped from the first token, after it is capitalised (as Kotlin does).
            ("3dModel", "IdModelContract"),
            ("2fa_code", "IfaCodeContract"),
            ("123", "IBridge123Contract"),
            ("", "IBridgeContract"),
            ("$$", "IBridgeContract"),
        ]
    )
    func pascalCase(namespace: String, expected: String) {
        #expect(Self.name(namespace) == expected)
    }

    @Test("Names taken by earlier bridges get 2, 3, … appended")
    func numericSuffixes() {
        var used: Set<String> = ["NativeBridgeContract", "RootBridgeContract"]
        let names = ["userProfile", "user_profile", "user-profile"].map {
            TypeScriptRenderer.interfaceName(for: $0, used: &used)
        }
        #expect(names == ["IUserProfileContract", "IUserProfileContract2", "IUserProfileContract3"])
    }

    @Test("Namespaces that spell the generated interfaces never collide with them")
    func apiContractFallback() {
        // The I prefix keeps a derived name from ever equalling NativeBridgeContract or RootBridgeContract, so the
        // `I<Name>ApiContract` fallback (kept from Kotlin) is not reached by any namespace.
        #expect(Self.name("nativeBridge") == "INativeBridgeContract")
        #expect(Self.name("rootBridge") == "IRootBridgeContract")
        #expect(Self.name("NativeBridgeContract") == "INativeBridgeContractContract")
    }

    @Test("Suffixed names in a generated contract")
    func inDocument() {
        let output = contract(
            """
            @JSBridge("userProfile") final class A { @JSMethod func f() {} }
            @JSBridge("user_profile") final class B { @JSMethod func f() {} }
            """)
        #expect(output.contains("export interface IUserProfileContract2 {"))
        #expect(output.contains("  readonly user_profile: IUserProfileContract2;"))
    }
}

@Suite("Methods and properties")
struct MemberTests {
    @Test("Parameter names are the internal names; TypeScript reserved words get a _ prefix")
    func parameterNames() {
        let output = contract(
            """
            @JSBridge final class A {
                @JSMethod func f(for key: String, _ value: Int, `default`: Int, in `class`: Bool, with new: Double) {}
            }
            """)
        #expect(
            output.contains(
                "  f(key: string, value: number, _default: number, _class: boolean, _new: number): Promise<void>;"))
    }

    @Test(
        "Parameter name cleaning",
        arguments: [
            ("name", "name"), ("delete", "_delete"), ("await", "_await"), ("yield", "_yield"), ("$x", "$x"),
            ("a-b", "a_b"), ("9lives", "_9lives"), ("", "_"), ("é", "_"),
        ]
    )
    func parameterNameCleaning(name: String, expected: String) {
        #expect(TypeScriptRenderer.parameterName(name) == expected)
    }

    @Test("Only a trailing run of defaulted or optional parameters is marked ?")
    func optionalParameters() {
        let output = contract(
            """
            @JSBridge final class A {
                @JSMethod func f(a: Int = 1, b: Int, c: Int? = nil, d: String?) {}
                @JSMethod func g(a: Int? , b: Int) {}
                @JSMethod func h(a: Optional<Int>, b: Int = 2) {}
            }
            """)
        #expect(output.contains("  f(a: number, b: number, c?: number | null, d?: string | null): Promise<void>;"))
        #expect(output.contains("  g(a: number | null, b: number): Promise<void>;"))
        #expect(output.contains("  h(a?: number | null, b?: number): Promise<void>;"))
    }

    @Test("Writable properties become a getter and a setter, and add the TypeScript 5.1 header line")
    func writableProperties() {
        let writable = contract(
            """
            @JSBridge final class A {
                @JSProperty(writable: true) var tags: [String] = []
                @JSProperty var count: Int = 0
            }
            """)
        #expect(
            writable.contains(
                """
                export interface IAContract {
                  get tags(): Promise<Array<string>>;
                  set tags(value: Array<string>);
                  readonly count: Promise<number>;
                }
                """))
        #expect(writable.contains(" * Requires TypeScript >= 5.1 "))
        let readOnly = contract("@JSBridge final class A { @JSProperty var count: Int = 0 }")
        #expect(!readOnly.contains("TypeScript >= 5.1"))
    }

    @Test("Date results, properties and DTO fields get the date comment; date parameters alone do not")
    func dateComment() {
        let document = ContractDocument(
            contract(
                """
                typealias Timestamp = Date
                struct Event: Codable { let at: Date; let maybe: Foundation.Date?; let all: [Date] }
                @JSBridge final class A {
                    @JSMethod func at() -> Date { .now }
                    @JSMethod func maybe() async throws -> Timestamp? { nil }
                    @JSMethod func takes(date: Date) {}
                    @JSMethod func list() -> [Date] { [] }
                    @JSMethod func event() -> Event { fatalError() }
                    @JSProperty var updated: Date = .now
                }
                """))
        let comment = "  /** ISO 8601 Date string for native Date */\n"
        #expect(
            document["IAContract"]
                == """
                export interface IAContract {
                \(comment)  at(): Promise<KDate>;
                \(comment)  maybe(): Promise<KDate | null>;
                  takes(date: KDate): Promise<void>;
                  list(): Promise<Array<KDate>>;
                  event(): Promise<Event>;
                \(comment)  readonly updated: Promise<KDate>;
                }
                """)
        #expect(
            document["Event"]
                == """
                export interface Event {
                \(comment)  at: KDate;
                \(comment)  maybe?: KDate | null;
                  all: Array<KDate>;
                }
                """)
    }

    @Test("Async and throwing members look like synchronous ones; members keep their explicit JS names")
    func effectsAndNames() {
        let output = contract(
            """
            @JSRootBridge final class Root {
                @JSMethod("version") func appVersion() async throws -> String { "" }
                @JSProperty("ready") var isReady: Bool { get async { true } }
                @JSMethod func reset() throws(MyError) {}
            }
            """)
        #expect(
            output.contains(
                """
                export interface RootBridgeContract {
                  version(): Promise<string>;
                  reset(): Promise<void>;
                  readonly ready: Promise<boolean>;
                }

                export interface NativeBridgeContract extends RootBridgeContract {
                }
                """))
    }
}

@Suite("DTO fields")
struct DTOFieldTests {
    @Test("CodingKeys rename fields and leave out properties they do not list")
    func codingKeys() {
        let document = ContractDocument(
            contract(
                """
                struct Profile: Codable {
                    let userId: String
                    var displayName: String?
                    let cache: [String]
                    static let shared = 1
                    var computed: Int { 1 }
                    var observed: Int = 0 { didSet {} }
                    enum CodingKeys: String, CodingKey {
                        case userId = "user_id"
                        case displayName = "display-name"
                        case observed
                    }
                }
                struct Extended: Codable { let a: Int; let b: Int }
                extension Extended {
                    enum CodingKeys: String, CodingKey { case b = "B" }
                }
                @JSBridge final class A {
                    @JSMethod func p() -> Profile { fatalError() }
                    @JSMethod func e() -> Extended { fatalError() }
                }
                """))
        #expect(
            document["Profile"]
                == """
                export interface Profile {
                  user_id: string;
                  "display-name"?: string | null;
                  observed: number;
                }
                """)
        #expect(document["Extended"] == "export interface Extended {\n  B: number;\n}")
    }

    @Test("Without CodingKeys every stored instance property is a field, in declaration order")
    func storedProperties() {
        let document = ContractDocument(
            contract(
                """
                final class Settings: Codable {
                    var a, b: Int
                    let `class`: String
                    lazy var cached: Int = 0
                    private(set) var flags: Set<String> = []
                    var c: Int { get { 1 } set {} }
                }
                @JSBridge final class A { @JSMethod func s() -> Settings { fatalError() } }
                """))
        #expect(
            document["Settings"]
                == """
                export interface Settings {
                  a: number;
                  b: number;
                  class: string;
                  flags: Array<string>;
                }
                """)
    }

    @Test("Untyped fields, hand-written encode(to:) and unsupported types warn and become KAny")
    func warnings() {
        let generation = generate(
            """
            struct Untyped: Codable { var count = 0; let name: String }
            struct Custom: Codable { let x: Int; func encode(to encoder: Encoder) throws {} }
            struct CustomInExtension: Codable { let x: Int }
            extension CustomInExtension { func encode(to encoder: any Encoder) throws {} }
            struct NotCodable { let x: Int }
            enum Shape: Codable { case circle(radius: Double) }
            enum Level: Int, Codable { case low = 1 }
            protocol Animal {}
            @JSBridge final class A {
                @JSMethod func untyped() -> Untyped { fatalError() }
                @JSMethod func custom(c: Custom, e: CustomInExtension) {}
                @JSMethod func data(d: Data, n: Decimal, t: (Int, Int), f: Any) {}
                @JSMethod func other(n: NotCodable, s: Shape, l: Level, a: any Animal, u: Unknown) {}
            }
            """)
        let output = generation.output ?? ""
        #expect(output.contains("export interface Untyped {\n  count: KAny;\n  name: string;\n}"))
        #expect(output.contains("  custom(c: KAny, e: KAny): Promise<void>;"))
        #expect(output.contains("  data(d: KAny, n: KAny, t: KAny, f: KAny): Promise<void>;"))
        #expect(output.contains("  other(n: KAny, s: KAny, l: KAny, a: KAny, u: KAny): Promise<void>;"))
        #expect(!output.contains("interface Custom") && !output.contains("type Shape"))
        let warnings = messages(generation.diagnostics, .warning)
        #expect(messages(generation.diagnostics, .error).isEmpty)
        #expect(
            warnings == [
                "Type 'Custom' used at A.custom(c) cannot be described in TypeScript (it has a hand-written "
                    + "encode(to:), so its JSON shape cannot be inferred; describe it in externalTypes); emitting KAny "
                    + "instead.",
                "Type 'CustomInExtension' used at A.custom(e) cannot be described in TypeScript (it has a hand-written "
                    + "encode(to:), so its JSON shape cannot be inferred; describe it in externalTypes); emitting KAny "
                    + "instead.",
                "Type 'Data' used at A.data(d) cannot be described in TypeScript (this platform type has no TypeScript "
                    + "mapping); emitting KAny instead.",
                "Type 'Decimal' used at A.data(n) cannot be described in TypeScript (this platform type has no "
                    + "TypeScript mapping); emitting KAny instead.",
                "Type '(Int, Int)' used at A.data(t) cannot be described in TypeScript (tuples are not supported); "
                    + "emitting KAny instead.",
                "Type 'Any' used at A.data(f) cannot be described in TypeScript (this platform type has no TypeScript "
                    + "mapping); emitting KAny instead.",
                "Type 'NotCodable' used at A.other(n) cannot be described in TypeScript (it does not conform to "
                    + "Codable, Encodable or Decodable); emitting KAny instead.",
                "Type 'Shape' used at A.other(s) cannot be described in TypeScript (enums with associated values are "
                    + "not supported); emitting KAny instead.",
                "Type 'Level' used at A.other(l) cannot be described in TypeScript (only enums with String raw values "
                    + "are supported); emitting KAny instead.",
                "Type 'any Animal' used at A.other(a) cannot be described in TypeScript (existential types are not "
                    + "supported); emitting KAny instead.",
                "Type 'Unknown' used at A.other(u) cannot be described in TypeScript (its declaration could not be "
                    + "resolved); emitting KAny instead.",
                // DTO fields are rendered after the bridge members.
                "Field 'count' of Untyped has no type annotation; emitting KAny instead.",
            ])
        // Warnings point at the member or field in the source.
        #expect(generation.diagnostics.first?.position == SourcePosition(path: "Bridges.swift", line: 11, column: 20))
        #expect(generation.diagnostics.last?.position == SourcePosition(path: "Bridges.swift", line: 1, column: 31))
    }

    @Test("externalTypes describe types the tool cannot see or infer")
    func externalTypes() {
        let output = contract(
            """
            struct Money: Codable { let cents: Int; func encode(to encoder: Encoder) throws {} }
            @JSBridge final class A { @JSMethod func f(m: Money, g: GeoPoint?) -> [Money] { [] } }
            """,
            externalTypes: ["Money": "string", "GeoPoint": "{ lat: number; lng: number }"])
        #expect(output.contains("  f(m: string, g?: { lat: number; lng: number } | null): Promise<Array<string>>;"))
    }

    @Test("Codable through a protocol that refines it counts as Codable")
    func codableProtocol() {
        let output = contract(
            """
            protocol Model: Codable, Sendable {}
            protocol Entity: Model {}
            struct Note: Entity { let id: UUID; let url: URL; let letter: Character }
            @JSBridge final class A { @JSMethod func f() -> Note { fatalError() } }
            """)
        #expect(output.contains("export interface Note {\n  id: string;\n  url: string;\n  letter: string;\n}"))
    }
}

@Suite("Enums, collections and dictionaries")
struct TypeMappingTests {
    @Test("String enums become unions of their raw values, escaped; an enum without cases is never")
    func enums() {
        let document = ContractDocument(
            contract(
                #"""
                enum Mode: String, Codable { case fast, slow = "SLOW" }
                enum Odd: String, Codable { case quote = "say \"hi\"", backslash = "a\\b", line = "x\ny" }
                enum Empty: String, Codable {}
                enum Letter: Character, Codable { case a = "A" }
                @JSBridge final class A { @JSMethod func f(m: Mode, o: Odd, e: Empty, l: Letter) {} }
                """#))
        #expect(document["Mode"] == "export type Mode =\n  | \"fast\" | \"SLOW\";")
        #expect(document["Odd"] == #"export type Odd =\#n  | "say \"hi\"" | "a\\b" | "x\ny";"#)
        #expect(document["Empty"] == "export type Empty =\n  never;")
        #expect(document["Letter"] == "export type Letter =\n  | \"A\";")
    }

    @Test("Control characters, U+2028 and U+2029 are escaped in string literals")
    func stringEscapes() {
        #expect(TypeScriptRenderer.typeScriptString("a\u{01}\t\r\u{2028}\u{2029}z") == #""a\u0001\t\r\u2028\u2029z""#)
    }

    @Test("Interface keys are bare identifiers or quoted strings")
    func memberKeys() {
        #expect(TypeScriptRenderer.memberKey("user_id") == "user_id")
        #expect(TypeScriptRenderer.memberKey("$ref") == "$ref")
        #expect(TypeScriptRenderer.memberKey("display-name") == "\"display-name\"")
        #expect(TypeScriptRenderer.memberKey("2d") == "\"2d\"")
    }

    @Test("Arrays, sets and dictionaries; enum keys keep their union")
    func collections() {
        let output = contract(
            """
            enum Mode: String, Codable { case fast }
            enum Level: Int, Codable { case low }
            @JSBridge final class A {
                @JSMethod func f(
                    a: [Int], s: Set<String>, c: ContiguousArray<Bool>, g: Array<Swift.Int>,
                    i: [Int: String], d: Dictionary<String, [Double]>, e: [Mode: Int], o: [Mode?: Int], l: [Level: Int]
                ) {}
            }
            """)
        #expect(
            output.contains(
                "  f(a: Array<number>, s: Array<string>, c: Array<boolean>, g: Array<number>, i: Record<string, string>, "
                    + "d: Record<string, Array<number>>, e: Partial<Record<Mode, number>>, o: Record<string, number>, "
                    + "l: Record<string, number>): Promise<void>;"))
    }

    @Test("BridgeOrderedDictionary maps exactly like a dictionary, enum keys included")
    func orderedDictionary() {
        let document = ContractDocument(
            contract(
                """
                enum Mode: String, Codable { case fast }
                struct Profile: Codable { let byMode: BridgeOrderedDictionary<Mode, Int> }
                typealias Lookup = JSBridgeCore.BridgeOrderedDictionary<String, [Profile]>
                @JSBridge final class A {
                    @JSMethod func f(
                        s: BridgeOrderedDictionary<String, Profile>, i: BridgeOrderedDictionary<Int32, String>,
                        u: JSBridge.BridgeOrderedDictionary<UInt8, Bool>, l: Lookup,
                        o: BridgeOrderedDictionary<String, Double>? = nil
                    ) -> BridgeOrderedDictionary<Mode, [String]> { [:] }
                }
                """))
        #expect(
            document["IAContract"]?.contains(
                "  f(s: Record<string, Profile>, i: Record<string, string>, u: Record<string, boolean>, "
                    + "l: Record<string, Array<Profile>>, o?: Record<string, number> | null): "
                    + "Promise<Partial<Record<Mode, Array<string>>>>;") == true)
        #expect(document["Profile"] == "export interface Profile {\n  byMode: Partial<Record<Mode, number>>;\n}")
        // A type of the same name from another module is not the bridge library's.
        let other = contract(
            "@JSBridge final class A { @JSMethod func f(x: Other.BridgeOrderedDictionary<String, Int>) {} }")
        #expect(other.contains("f(x: KAny)"))
    }

    @Test("Nested optionals collapse; Void, Never and all number types map")
    func scalars() {
        let output = contract(
            """
            @JSBridge final class A {
                @JSMethod func f(a: Int8, b: UInt64, c: Float, d: CGFloat, e: Int??, f: String!) -> Never { fatalError() }
                @JSMethod func g() -> Void {}
                @JSMethod func h() -> () {}
                @JSMethod func i() -> Swift.Void {}
            }
            """)
        #expect(
            output.contains(
                "  f(a: number, b: number, c: number, d: number, e?: number | null, f?: string | null): Promise<never>;"
            ))
        #expect(output.contains("  g(): Promise<void>;\n  h(): Promise<void>;\n  i(): Promise<void>;"))
    }

    @Test("Typealiases resolve to their targets, including generic and chained aliases")
    func typealiases() {
        let output = contract(
            """
            typealias ID = String
            typealias Identifier = ID
            typealias MaybeID = ID?
            typealias Pair<T> = [String: T]
            typealias Mapping = Pair<Int>
            struct Item: Codable { let id: Identifier; let parent: MaybeID }
            @JSBridge final class A {
                @JSMethod func f(id: Identifier, map: Mapping, items: Pair<Item>, last: MaybeID) -> ID { "" }
            }
            """)
        #expect(
            output.contains(
                "  f(id: string, map: Record<string, number>, items: Record<string, Item>, last?: string | null): "
                    + "Promise<string>;"))
        #expect(output.contains("export interface Item {\n  id: string;\n  parent?: string | null;\n}"))
    }

    @Test("Generic DTOs keep their type parameters; missing arguments become KAny")
    func genericDTOs() {
        let document = ContractDocument(
            contract(
                """
                struct Page<T: Codable>: Codable { let items: [T]; let total: Int; let next: T? }
                struct Pair<A: Codable, B: Codable>: Codable { let first: A; let second: B }
                struct User: Codable { let name: String }
                typealias UserPage = Page<User>
                @JSBridge final class A {
                    @JSMethod func f(p: Page<Page<User>>, q: Pair<String, [User]>) -> UserPage { fatalError() }
                    @JSMethod func g(raw: Page) {}
                }
                """))
        #expect(
            document["Page"]
                == "export interface Page<T> {\n  items: Array<T>;\n  total: number;\n  next?: T | null;\n}")
        #expect(document["Pair"] == "export interface Pair<A, B> {\n  first: A;\n  second: B;\n}")
        let contract = document["IAContract"] ?? ""
        #expect(contract.contains("  f(p: Page<Page<User>>, q: Pair<string, Array<User>>): Promise<Page<User>>;"))
        #expect(contract.contains("  g(raw: Page<KAny>): Promise<void>;"))
    }

    @Test("Nested and module-qualified type names resolve the way Swift scopes them")
    func scopedLookup() {
        let document = ContractDocument(
            contract(
                """
                enum Outer {
                    struct Item: Codable { let tag: Tag }
                    enum Tag: String, Codable { case inner }
                }
                @JSBridge final class A {
                    @JSMethod func f(i: Outer.Item, j: MyModule.Outer.Tag, d: Foundation.Date, o: Swift.Optional<Int>) {}
                }
                """))
        #expect(document["IAContract"]?.contains("f(i: Item, j: Tag, d: KDate, o?: number | null)") == true)
        #expect(document["Item"] == "export interface Item {\n  tag: Tag;\n}")
    }
}
