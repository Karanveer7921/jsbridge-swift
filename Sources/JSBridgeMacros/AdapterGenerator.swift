/// Writes the `JSBridgeExportable` extension for a ``BridgeModel``.
///
/// The output follows the isolation rules for generated adapters:
/// - `bridgeDescriptor` is a `nonisolated static let`;
/// - the entry points take the type's isolation, except for a type written `nonisolated`, whose entry points are
///   `@concurrent nonisolated` (otherwise they would run on the main actor in a MainActor-by-default module);
/// - `await` only for `async` members and members isolated to a different global actor, `try` only where
///   something throws, so consumer builds get no "no async/throwing operations" warnings;
/// - all arguments are decoded before the call, and results are encoded inside the entry point (inside
///   `MainActor.run` or the `@concurrent` closure where one is used);
/// - `@JSRunOn(.main)` calls go through `MainActor.run`, `.background` / `.io` calls through an immediately
///   invoked `@concurrent` closure (`.io` under the I/O executor preference);
/// - members whose execution is implicit start with the default-execution check.
struct AdapterGenerator {
    let model: BridgeModel
    /// The extended type as written by the compiler (qualified for nested types).
    let typeName: String
    /// Whether to declare the conformance (the compiler omits it when the type already conforms).
    let declaresConformance: Bool

    private var out = Lines()

    init(model: BridgeModel, typeName: String, declaresConformance: Bool) {
        self.model = model
        self.typeName = typeName
        self.declaresConformance = declaresConformance
    }

    func source() -> String {
        var generator = self
        generator.writeExtension()
        return generator.out.text
    }

    /// The type's access level (capped at `public`), so a `public` or `package` type's members can witness the public
    /// protocol's requirements.
    private var access: String { model.accessModifier.map { "\($0) " } ?? "" }

    private var entryModifier: String {
        model.isolation == .nonisolated ? "@concurrent \(access)nonisolated " : access
    }

    private func path(_ jsName: String) -> String { model.isRoot ? jsName : "\(model.namespace):\(jsName)" }

    private mutating func writeExtension() {
        out.line(0, "extension \(typeName)\(declaresConformance ? ": nonisolated JSBridgeExportable" : "") {")
        writeDescriptor()
        out.blank()
        writeInvoke()
        out.blank()
        writeGet()
        out.blank()
        writeSet()
        out.line(0, "}")
    }

    // MARK: - Descriptor

    private mutating func writeDescriptor() {
        out.line(1, "\(access)nonisolated static let bridgeDescriptor = BridgeDescriptor(")
        out.line(2, "namespace: \(model.isRoot ? "\"\"" : model.namespace.swiftLiteral),")
        out.line(2, "isRoot: \(model.isRoot),")
        var capabilities: [String] = []
        if !model.isRoot {
            capabilities.append(capability(model.namespace, kind: "namespace", writable: false))
        }
        for method in model.methods {
            capabilities.append(capability(path(method.jsName), kind: "function", writable: false))
        }
        for property in model.properties {
            capabilities.append(capability(path(property.jsName), kind: "property", writable: property.writable))
        }
        if capabilities.isEmpty {
            out.line(2, "capabilities: [],")
        } else {
            out.line(2, "capabilities: [")
            for entry in capabilities { out.line(3, entry + ",") }
            out.line(2, "],")
        }
        let executions =
            model.methods.compactMap { method in method.execution.map { (method.jsName, $0) } }
            + model.properties.compactMap { property in property.execution.map { (property.jsName, $0) } }
        let executionText =
            executions.isEmpty
            ? "[:]" : "[" + executions.map { "\($0.0.swiftLiteral): .\($0.1.rawValue)" }.joined(separator: ", ") + "]"
        out.line(2, "execution: \(executionText)")
        out.line(1, ")")
    }

    private func capability(_ path: String, kind: String, writable: Bool) -> String {
        ".init(path: \(path.swiftLiteral), kind: .\(kind), readable: true, writable: \(writable))"
    }

    // MARK: - Invoke

    private mutating func writeInvoke() {
        out.line(
            1,
            "\(entryModifier)func _bridgeInvoke(_ member: String, _ args: BridgeArguments, _ codec: BridgeCodec) "
                + "async throws -> BridgeResult {"
        )
        writeSwitch(
            cases: model.methods.map { method in
                (method.jsName, { (out: inout Lines) in Self.writeMethod(method, &out) })
            },
            notFound:
                #"throw BridgeError(code: BridgeErrorCode.methodNotFound, message: "Method not found: \(member)")"#
        )
        out.line(1, "}")
    }

    private static func writeMethod(_ method: MethodModel, _ out: inout Lines) {
        if method.isImplicit { out.line(3, implicitCheck(method.jsName)) }
        let parameters = method.parameters
        // Parameters from `firstOmittable` on all have defaults and may be left out of the call.
        var firstOmittable = parameters.count
        while firstOmittable > 0 && parameters[firstOmittable - 1].hasDefault { firstOmittable -= 1 }
        guard firstOmittable < parameters.count else {
            writeCall(method, count: parameters.count, indent: 3, &out)
            return
        }
        let nullMeansDefault = parameters.map { $0.hasDefault && !$0.isOptional ? "true" : "false" }
        out.line(
            3,
            "let argc = args.effectiveCount(parameters: \(parameters.count), nullMeansDefault: ["
                + nullMeansDefault.joined(separator: ", ") + "])"
        )
        for count in stride(from: parameters.count, to: firstOmittable, by: -1) {
            out.line(3, "if argc > \(count - 1) {")
            writeCall(method, count: count, indent: 4, &out)
            out.line(3, "}")
        }
        writeCall(method, count: firstOmittable, indent: 3, &out)
    }

    /// Decodes the first `count` arguments and calls the method with them.
    private static func writeCall(_ method: MethodModel, count: Int, indent: Int, _ out: inout Lines) {
        for (index, parameter) in method.parameters.prefix(count).enumerated() {
            out.line(
                indent,
                "let a\(index) = try args.decode(\(parameter.typeText).self, at: \(index), name: "
                    + "\(parameter.name.swiftLiteral))"
            )
        }
        let arguments = method.parameters.prefix(count).enumerated().map { index, parameter in
            parameter.label.map { "\($0): a\(index)" } ?? "a\(index)"
        }
        let call = "self.\(method.swiftName)(\(arguments.joined(separator: ", ")))"
        let tryPrefix = method.isThrows ? "try " : ""
        let awaitPrefix = method.needsAwait ? "await " : ""
        let returnsValue = !method.returnsVoid

        switch method.shape {
        case .direct:
            if returnsValue {
                out.line(indent, "return try codec.result(\(awaitPrefix)\(call))")
            } else {
                out.line(indent, "\(tryPrefix)\(awaitPrefix)\(call)")
                out.line(indent, "return .void")
            }
        case .mainActor:
            // Only synchronous members are run in `MainActor.run`.
            if returnsValue {
                out.line(indent, "return try await MainActor.run { try codec.result(\(call)) }")
            } else {
                out.line(indent, "\(tryPrefix)await MainActor.run { \(tryPrefix)\(call) }")
                out.line(indent, "return .void")
            }
        case .concurrent(let io):
            let closureThrows = returnsValue || method.isThrows
            let body = returnsValue ? "try codec.result(\(awaitPrefix)\(call))" : "\(tryPrefix)\(awaitPrefix)\(call)"
            writeConcurrent(
                body: body,
                resultType: returnsValue ? "BridgeResult" : "Void",
                throwing: closureThrows,
                io: io,
                returns: returnsValue,
                indent: indent,
                &out
            )
            if !returnsValue { out.line(indent, "return .void") }
        }
    }

    // MARK: - Get / set

    private mutating func writeGet() {
        out.line(
            1, "\(entryModifier)func _bridgeGet(_ member: String, _ codec: BridgeCodec) async throws -> JSONValue {")
        writeSwitch(
            cases: model.properties.map { property in
                (property.jsName, { (out: inout Lines) in Self.writeGetter(property, &out) })
            },
            notFound: Self.propertyNotFound
        )
        out.line(1, "}")
    }

    private static func writeGetter(_ property: PropertyModel, _ out: inout Lines) {
        if property.isImplicit { out.line(3, implicitCheck(property.jsName)) }
        let read = "self.\(property.swiftName)"
        switch property.shape {
        case .direct:
            out.line(3, "return try codec.encode(\(property.needsAwait ? "await " : "")\(read))")
        case .mainActor:
            out.line(3, "return try await MainActor.run { try codec.encode(\(read)) }")
        case .concurrent(let io):
            writeConcurrent(
                body: "try codec.encode(\(property.needsAwait ? "await " : "")\(read))",
                resultType: "JSONValue",
                throwing: true,
                io: io,
                returns: true,
                indent: 3,
                &out
            )
        }
    }

    private mutating func writeSet() {
        out.line(
            1,
            "\(entryModifier)func _bridgeSet(_ member: String, _ value: JSONValue?, _ codec: BridgeCodec) async throws {"
        )
        writeSwitch(
            cases: model.properties.map { property in
                (property.jsName, { (out: inout Lines) in Self.writeSetter(property, &out) })
            },
            notFound: Self.propertyNotFound
        )
        out.line(1, "}")
    }

    private static func writeSetter(_ property: PropertyModel, _ out: inout Lines) {
        guard property.writable else {
            out.line(3, "throw BridgeError.readOnly(property: \(property.jsName.swiftLiteral))")
            return
        }
        if property.isImplicit { out.line(3, implicitCheck(property.jsName)) }
        let decode =
            "try codec.decodeProperty(\(property.typeText).self, value, name: \(property.jsName.swiftLiteral))"
        let target = "self.\(property.swiftName)"
        switch property.setShape {
        case .direct:
            out.line(3, "\(target) = \(decode)")
        case .mainActor:
            out.line(3, "let newValue = \(decode)")
            out.line(3, "await MainActor.run { \(target) = newValue }")
        case .concurrent(let io):
            out.line(3, "let newValue = \(decode)")
            writeConcurrent(
                body: "\(target) = newValue",
                resultType: "Void",
                throwing: false,
                io: io,
                returns: false,
                indent: 3,
                &out
            )
        }
    }

    // MARK: - Shared pieces

    private static let propertyNotFound =
        #"throw BridgeError(code: BridgeErrorCode.propertyNotFound, message: "Property not found: \(member)")"#

    private static func implicitCheck(_ jsName: String) -> String {
        "codec._checkImplicitExecution(Self.self, \(jsName.swiftLiteral), #fileID)"
    }

    private mutating func writeSwitch(cases: [(String, (inout Lines) -> Void)], notFound: String) {
        guard !cases.isEmpty else {
            out.line(2, notFound)
            return
        }
        out.line(2, "switch member {")
        for (name, body) in cases {
            out.line(2, "case \(name.swiftLiteral):")
            body(&out)
        }
        out.line(2, "default:")
        out.line(3, notFound)
        out.line(2, "}")
    }

    /// An immediately invoked `@concurrent` closure running `body`, under the I/O executor preference for `io`.
    private static func writeConcurrent(
        body: String,
        resultType: String,
        throwing: Bool,
        io: Bool,
        returns: Bool,
        indent: Int,
        _ out: inout Lines
    ) {
        let effects = throwing ? "async throws" : "async"
        let callPrefix = throwing ? "try await " : "await "
        let lead = returns ? "return " : ""
        var level = indent
        if io {
            out.line(level, "\(lead)\(callPrefix)withTaskExecutorPreference(codec.configuration.executors.io) {")
            level += 1
            out.line(level, "\(callPrefix){ @concurrent () \(effects) -> \(resultType) in")
        } else {
            out.line(level, "\(lead)\(callPrefix){ @concurrent () \(effects) -> \(resultType) in")
        }
        out.line(level + 1, body)
        out.line(level, "}()")
        if io { out.line(indent, "}") }
    }
}

/// Indented source lines.
struct Lines {
    private(set) var text = ""

    mutating func line(_ indent: Int, _ content: String) {
        text += String(repeating: "    ", count: indent) + content + "\n"
    }

    mutating func blank() { text += "\n" }
}
