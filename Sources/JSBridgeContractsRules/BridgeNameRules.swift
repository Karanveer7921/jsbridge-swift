/// The name rules of bridge declarations: JavaScript identifiers, names reserved by the JavaScript client, and
/// duplicate members within one bridge type.
///
/// This is the one implementation of these rules. The bridge macros report them as inline diagnostics, and the
/// contracts tool reports them when it reads sources that have not been compiled. The runtime repeats the same checks
/// when a bridge is registered. The messages keep the wording of the Kotlin processor.
public enum BridgeNameRules {
    /// Names the JavaScript client's proxy intercepts at every level (promise detection and prototype access).
    public static let reservedAnywhere: Set<String> = ["then", "__proto__"]

    /// Names the JavaScript client's root proxy intercepts: not allowed as root members or as namespaces.
    public static let reservedAtRoot: Set<String> = ["toString", "toJSON", "onEvent", "dispose"]

    /// Whether `name` matches `^[a-zA-Z_][a-zA-Z0-9_]*$` (ASCII only).
    public static func isValidIdentifier(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, isIdentifierStart(first) else { return false }
        return name.unicodeScalars.allSatisfy { isIdentifierStart($0) || ("0"..."9").contains($0) }
    }

    private static func isIdentifierStart(_ scalar: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || scalar == "_"
    }

    /// The message for an invalid identifier. `target` describes the name, e.g. `method 'f' in Bridge`.
    public static func invalidIdentifierMessage(_ name: String, for target: String) -> String {
        "Invalid identifier '\(name)' for \(target). Identifiers must start with a letter or underscore and contain "
            + "only alphanumeric characters and underscores. Characters like '$', '-' or spaces are not allowed."
    }

    /// Where `name` is reserved (`at any level` or `on the root bridge object`), or `nil` when it is not.
    ///
    /// `atRoot` is `true` for members of the root bridge and for namespaces (namespaces are root properties).
    public static func reservedPlace(_ name: String, atRoot: Bool) -> String? {
        if reservedAnywhere.contains(name) { return "at any level" }
        if atRoot && reservedAtRoot.contains(name) { return "on the root bridge object" }
        return nil
    }

    /// The message for a reserved name. `suggestion` is the declaration to write instead, e.g.
    /// `@JSMethod("thenNative")`.
    public static func reservedNameMessage(
        _ name: String,
        for target: String,
        place: String,
        suggestion: String
    ) -> String {
        "Name '\(name)' for \(target) is reserved by the JavaScript bridge client (\(place)) and would be "
            + "unreachable from JavaScript. Choose another name, e.g. \(suggestion)."
    }

    /// The message for a name argument that is not a string literal. `attribute` is e.g. `@JSMethod`.
    public static func nonLiteralNameMessage(attribute: String) -> String {
        "The name passed to \(attribute) must be a string literal."
    }

    /// The name that replaces a reserved name in fix-its and suggestions.
    public static func replacementName(for name: String) -> String { "\(name)Native" }

    /// A problem with a namespace or member name.
    public enum NameIssue: Sendable, Equatable {
        /// The name is not a valid identifier.
        case invalid(message: String)
        /// The name is reserved by the JavaScript client; `replacement` is the suggested name.
        case reserved(message: String, replacement: String)

        public var message: String {
            switch self {
            case .invalid(let message), .reserved(let message, _): message
            }
        }
    }

    /// Checks a namespace or member name: first that it is an identifier, then that it is not reserved.
    ///
    /// - Parameters:
    ///   - target: What the name names, e.g. `method 'then' in Bridge` or `bridge namespace in Bridge`.
    ///   - atRoot: `true` for namespaces and for members of the root bridge.
    ///   - attribute: The attribute the suggestion is written with, e.g. `@JSMethod`.
    public static func checkName(_ name: String, for target: String, atRoot: Bool, attribute: String) -> NameIssue? {
        if !isValidIdentifier(name) {
            return .invalid(message: invalidIdentifierMessage(name, for: target))
        }
        guard let place = reservedPlace(name, atRoot: atRoot) else { return nil }
        // A reserved name is an identifier, so its replacement needs no escaping inside the string literal.
        let replacement = replacementName(for: name)
        return .reserved(
            message: reservedNameMessage(
                name, for: target, place: place, suggestion: "\(attribute)(\"\(replacement)\")"),
            replacement: replacement
        )
    }

    /// The namespace derived from a bridge type's name: the name with its first character lower-cased.
    public static func derivedNamespace(typeName: String) -> String {
        guard let first = typeName.first else { return "" }
        return first.lowercased() + typeName.dropFirst()
    }

    /// The protocol path of a member: `namespace:member`, or the bare member name on the root bridge.
    public static func path(namespace: String?, member: String) -> String {
        guard let namespace else { return member }
        return "\(namespace):\(member)"
    }

    // MARK: - Duplicate members within one type

    /// A member of one bridge type, as the duplicate rules see it.
    public struct Member: Sendable, Equatable {
        /// The JavaScript name.
        public var jsName: String
        /// The Swift name, without backticks, used in messages.
        public var swiftName: String

        public init(jsName: String, swiftName: String) {
            self.jsName = jsName
            self.swiftName = swiftName
        }
    }

    /// A duplicate member found by ``duplicateMembers(methods:properties:)``.
    public enum Duplicate: Sendable, Equatable {
        /// The method at `index` has the JavaScript name of an earlier method (Swift overloads collapse to one name).
        case method(index: Int)
        /// The property at `index` has the JavaScript name of an earlier property.
        case property(index: Int)
        /// The property at `index` has the name of the method at `methodIndex`, so both have the same path.
        case path(propertyIndex: Int, methodIndex: Int)
    }

    /// The duplicate members of one bridge type, in declaration order: methods first, then properties.
    ///
    /// The first member with a name is kept; every later member with that name is a duplicate. A property that
    /// duplicates an earlier property is reported as such, not also as a path collision.
    public static func duplicateMembers(methods: [Member], properties: [Member]) -> [Duplicate] {
        var duplicates: [Duplicate] = []
        var methodIndexByName: [String: Int] = [:]
        for (index, method) in methods.enumerated() {
            if methodIndexByName[method.jsName] != nil {
                duplicates.append(.method(index: index))
            } else {
                methodIndexByName[method.jsName] = index
            }
        }
        var propertyNames: Set<String> = []
        for (index, property) in properties.enumerated() {
            if !propertyNames.insert(property.jsName).inserted {
                duplicates.append(.property(index: index))
            } else if let methodIndex = methodIndexByName[property.jsName] {
                duplicates.append(.path(propertyIndex: index, methodIndex: methodIndex))
            }
        }
        return duplicates
    }

    /// The message for ``Duplicate/method(index:)``. `kind` is `class` or `actor`.
    public static func duplicateMethodMessage(_ jsName: String, kind: String, typeName: String) -> String {
        "Duplicate method name or overload '\(jsName)' found in \(kind) \(typeName). Overloads are not supported."
    }

    /// The message for ``Duplicate/property(index:)``. `kind` is `class` or `actor`.
    public static func duplicatePropertyMessage(_ jsName: String, kind: String, typeName: String) -> String {
        "Duplicate property name '\(jsName)' found in \(kind) \(typeName)."
    }

    /// The message for ``Duplicate/path(propertyIndex:methodIndex:)``.
    public static func duplicateMemberPathMessage(
        path: String,
        property: String,
        method: String,
        typeName: String
    ) -> String {
        "Duplicate protocol path '\(path)' found in property '\(property)' of \(typeName). "
            + "Collides with method '\(method)' in \(typeName)."
    }
}
