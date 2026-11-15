import Foundation

/// How strictly scalar values are converted. All conversion rules live behind this one switch.
///
/// `lenient` reproduces the Kotlin host exactly and is the only mode used today. `strict` (each type accepts only
/// its own JSON type, enums only their wire names) is a planned protocol-wide change that must ship on both
/// platforms at once, so it is not public yet.
enum CoercionPolicy: Sendable {
    case lenient
    case strict
}

/// Where a value is being decoded. The Kotlin host decodes DTOs with a different code path, which accepts a few
/// forms less than top-level parameters, collection elements and map values do.
enum DecodingSite: Sendable {
    /// A parameter, `set` value, collection element or map value (and their map keys).
    case value
    /// A field of a DTO, or anything nested inside one.
    case field
}

/// The scalar conversion table. Every function returns the converted value or throws
/// ``BridgeError/invalidArgument(_:)`` with a Kotlin-shaped message.
struct Coercion: Sendable {
    let policy: CoercionPolicy

    static func mismatch(_ value: JSONValue, _ typeName: String) -> BridgeError {
        .invalidArgument("expected \(typeName) but got \(value.kindDescription)")
    }

    func string(_ value: JSONValue, _ typeName: String = "String") throws(BridgeError) -> String {
        switch (value, policy) {
        case (.string(let s), _): return s
        case (.int(let i), .lenient): return String(i)
        case (.double(let d), .lenient): return JavaNumberFormat.string(d)
        case (.bool(let b), .lenient): return b ? "true" : "false"
        default: throw Self.mismatch(value, typeName)
        }
    }

    func bool(_ value: JSONValue) throws(BridgeError) -> Bool {
        switch (value, policy) {
        case (.bool(let b), _):
            return b
        case (.string(let s), .lenient):
            let lowered = s.lowercased()
            if lowered == "true" { return true }
            if lowered == "false" { return false }
        default:
            break
        }
        throw Self.mismatch(value, "Bool")
    }

    func integer<T: FixedWidthInteger>(_ value: JSONValue, as type: T.Type, site: DecodingSite) throws(BridgeError)
        -> T
    {
        let typeName = String(describing: type)
        switch value {
        case .int(let i):
            guard let exact = T(exactly: i) else { throw Self.outOfRange(String(i), typeName) }
            return exact
        case .double(let d):
            return try Self.wholeInteger(d, text: JavaNumberFormat.string(d), typeName)
        case .string(let s) where policy == .lenient:
            let form = site == .value ? NumericString.classify(s) : NumericString.classifyFieldInteger(s)
            switch form {
            case .integer?:
                if let exact = T(s) { return exact }
                // Valid digits that do not fit (or "-0" for unsigned types): decide through the double value.
                return try Self.wholeInteger(Double(s) ?? .nan, text: s, typeName)
            case .decimal?:
                return try Self.wholeInteger(Double(s) ?? .nan, text: s, typeName)
            case nil:
                throw Self.mismatch(value, typeName)
            }
        default:
            throw Self.mismatch(value, typeName)
        }
    }

    func double(_ value: JSONValue, _ typeName: String = "Double") throws(BridgeError) -> Double {
        switch value {
        case .int(let i):
            return Double(i)
        case .double(let d):
            guard d.isFinite else { throw Self.mismatch(value, typeName) }
            return d
        case .string(let s) where policy == .lenient:
            guard NumericString.classify(s) != nil, let d = Double(s), d.isFinite else {
                throw Self.mismatch(value, typeName)
            }
            return d
        default:
            throw Self.mismatch(value, typeName)
        }
    }

    func float(_ value: JSONValue) throws(BridgeError) -> Float {
        Float(try double(value, "Float"))
    }

    func date(_ value: JSONValue) throws(BridgeError) -> Date {
        guard case .string(let s) = value else { throw Self.mismatch(value, "Date") }
        guard let date = ISO8601.parse(s) else {
            throw .invalidArgument("'\(s)' is not a valid ISO-8601 date-time for Date")
        }
        return date
    }

    /// The text an enum is looked up by. Lenient mode accepts numbers and booleans as their string form.
    func enumName(_ value: JSONValue, _ typeName: String) throws(BridgeError) -> String {
        if case .string(let s) = value { return s }
        guard policy == .lenient else { throw Self.mismatch(value, typeName) }
        switch value {
        case .int, .double, .bool: return try string(value, typeName)
        default: throw Self.mismatch(value, typeName)
        }
    }

    /// Whether enum case names are accepted in addition to wire names at this site.
    func acceptsCaseNames(at site: DecodingSite) -> Bool {
        policy == .lenient && site == .value
    }

    private static func outOfRange(_ text: String, _ typeName: String) -> BridgeError {
        .invalidArgument("\(text) is out of range for \(typeName)")
    }

    private static func wholeInteger<T: FixedWidthInteger>(_ d: Double, text: String, _ typeName: String)
        throws(BridgeError) -> T
    {
        guard d.isFinite, d.rounded(.towardZero) == d else {
            throw .invalidArgument("expected an integer for \(typeName) but got \(text)")
        }
        guard let exact = T(exactly: d) else { throw outOfRange(text, typeName) }
        return exact
    }
}
