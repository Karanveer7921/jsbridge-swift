/// The plain decimal grammar for numeric strings.
///
/// A numeric string is an integer `[+-]?\d+` or a decimal `[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?`. Surrounding
/// whitespace, hex floats, `d`/`f` suffixes, `NaN` and `Infinity` are rejected (Java's parser accepts some of
/// those; this host deliberately does not).
enum NumericString {
    enum Form {
        /// Only digits after an optional sign: parse exactly as an integer.
        case integer
        /// Has a fraction or an exponent: parse as a double.
        case decimal
    }

    static func classify(_ text: String) -> Form? {
        let b = Array(text.utf8)
        var i = 0
        if i < b.count, b[i] == UInt8(ascii: "+") || b[i] == UInt8(ascii: "-") { i += 1 }
        let intStart = i
        while i < b.count, b[i].isASCIIDigit { i += 1 }
        let intDigits = i - intStart
        var fractionDigits = 0
        var hasPoint = false
        if i < b.count, b[i] == UInt8(ascii: ".") {
            hasPoint = true
            i += 1
            let fracStart = i
            while i < b.count, b[i].isASCIIDigit { i += 1 }
            fractionDigits = i - fracStart
        }
        guard intDigits > 0 || fractionDigits > 0 else { return nil }
        var hasExponent = false
        if i < b.count, b[i] == UInt8(ascii: "e") || b[i] == UInt8(ascii: "E") {
            hasExponent = true
            i += 1
            if i < b.count, b[i] == UInt8(ascii: "+") || b[i] == UInt8(ascii: "-") { i += 1 }
            let expStart = i
            while i < b.count, b[i].isASCIIDigit { i += 1 }
            guard i > expStart else { return nil }
        }
        guard i == b.count else { return nil }
        return hasPoint || hasExponent ? .decimal : .integer
    }

    /// The narrower grammar the Kotlin host applies to integer fields inside DTOs and envelope fields:
    /// `-?\d+([eE][+-]?\d+)?` (no `+` sign, no decimal point).
    static func classifyFieldInteger(_ text: String) -> Form? {
        guard let first = text.utf8.first, first != UInt8(ascii: "+"), !text.utf8.contains(UInt8(ascii: ".")) else {
            return nil
        }
        return classify(text)
    }
}
