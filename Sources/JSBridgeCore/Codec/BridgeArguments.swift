/// The positional arguments of an `invoke` request, with the Kotlin host's default-value rules.
///
/// * A missing or `null` argument for an optional parameter is `nil`.
/// * A missing or `null` argument for a non-optional parameter without a default is `INVALID_REQUEST`.
/// * Trailing missing arguments, and trailing `null`s for non-optional parameters that have a default, select
///   the default (see ``effectiveCount(parameters:nullMeansDefault:)``). A `null` in the middle never does.
/// * Extra arguments are ignored.
public struct BridgeArguments: Sendable {
    public let values: [JSONValue]
    let decoder: BridgeValueDecoder

    public init(_ values: [JSONValue], decoder: BridgeValueDecoder = BridgeValueDecoder()) {
        self.values = values
        self.decoder = decoder
    }

    public var count: Int { values.count }

    /// The argument at `index`, or `nil` when the array is too short.
    public subscript(index: Int) -> JSONValue? {
        values.indices.contains(index) ? values[index] : nil
    }

    /// Number of arguments that count as present for a member with `parameters` parameters. Extra arguments are
    /// dropped; then trailing `null`s are dropped while `nullMeansDefault[i]` is true (a non-optional parameter
    /// with a default value), so the default applies.
    public func effectiveCount(parameters: Int, nullMeansDefault: [Bool]) -> Int {
        var count = min(values.count, parameters)
        while count > 0, nullMeansDefault.indices.contains(count - 1), nullMeansDefault[count - 1],
            values[count - 1].isNull
        {
            count -= 1
        }
        return count
    }

    /// Decodes argument `index` (named `name` in error messages) as `type`.
    ///
    /// - Throws: ``BridgeError`` with code `INVALID_REQUEST`: `Missing required argument 'name' (#0) of type
    ///   String. …` or `Invalid argument 'name' (#0): …`.
    public func decode<T: Decodable>(_ type: T.Type, at index: Int, name: String) throws(BridgeError) -> T {
        try decoder.decodeRequired(type, self[index], what: "argument '\(name)' (#\(index))")
    }
}

extension BridgeValueDecoder {
    /// Decodes a required value: `nil`/`null` is `nil` for optional types and an error otherwise.
    func decodeRequired<T: Decodable>(_ type: T.Type, _ value: JSONValue?, what: String) throws(BridgeError) -> T {
        guard let value, !value.isNull else {
            if let none = (T.self as? any OptionalMarker.Type)?.noneValue as? T { return none }
            throw .invalidArgument(
                "Missing required \(what) of type \(String(describing: T.self)). "
                    + "(JS null/undefined selects a default value only for trailing arguments.)"
            )
        }
        do throws(BridgeError) {
            return try decode(type, from: value)
        } catch {
            throw BridgeError(code: error.code, message: "Invalid \(what): \(error.message)")
        }
    }
}
