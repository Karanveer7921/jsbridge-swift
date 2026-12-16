import Foundation

/// Number text exactly as the Kotlin host produces it.
///
/// Whole values in the 64-bit range are written as integers (`1.0` → `1`, `-0.0` → `0`). Other values use the
/// layout of Java's `Double.toString` with the shortest round-trip digits: plain decimal when
/// 10⁻³ ≤ |v| < 10⁷ (`2.5`, `0.001`), otherwise `d.ddd…E[-]n` with at least one fraction digit
/// (`1.0E21`, `1.0E-4`, `1.23456785E7`). Swift's `Double.description` already yields the shortest digits, so
/// only the layout is rebuilt here.
package enum JavaNumberFormat {
    /// 2^63 as a `Double`.
    static let twoTo63 = 9_223_372_036_854_775_808.0

    /// Text for a finite double. Non-finite values return `Double.description` (callers reject them first).
    static func string(_ value: Double) -> String {
        guard value.isFinite else { return value.description }
        if value.rounded(.towardZero) == value, value >= -twoTo63, value < twoTo63 {
            return String(Int64(value))
        }
        return javaDoubleString(value)
    }

    /// Java `Double.toString` layout of a finite, non-zero value.
    package static func javaDoubleString(_ value: Double) -> String {
        let (negative, digits, exponent) = decompose(value)
        var out = negative ? "-" : ""
        let magnitude = value.magnitude
        if magnitude >= 1e-3, magnitude < 1e7 {
            if exponent >= 0 {
                let intCount = exponent + 1
                if digits.count <= intCount {
                    out += String(digits) + String(repeating: "0", count: intCount - digits.count) + ".0"
                } else {
                    out += String(digits[..<intCount]) + "." + String(digits[intCount...])
                }
            } else {
                out += "0." + String(repeating: "0", count: -exponent - 1) + String(digits)
            }
        } else {
            var (sciDigits, sciExponent) = (digits, exponent)
            if digits.count == 1 {
                // Java always prints two significant digits here and picks the two-digit decimal closest to the
                // exact value, which differs from "d.0" only for imprecise subnormals (`4.9E-324`).
                (_, sciDigits, sciExponent) = decompose(String(format: "%.1e", value))
            }
            out.append(sciDigits[0])
            out += "."
            out += sciDigits.count > 1 ? String(sciDigits[1...]) : "0"
            out += "E" + String(sciExponent)
        }
        return out
    }

    /// Shortest digits (no leading or trailing zeros) and the decimal exponent of the first digit.
    private static func decompose(_ value: Double) -> (negative: Bool, digits: [Character], exponent: Int) {
        decompose(value.description)
    }

    /// Digits and exponent of a decimal text such as `1.25e-07`, `0.0001` or `-12.5`.
    private static func decompose(_ description: String) -> (negative: Bool, digits: [Character], exponent: Int) {
        var text = description[...]
        var negative = false
        if text.first == "-" {
            negative = true
            text = text.dropFirst()
        }
        var exponentPart = 0
        if let e = text.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            exponentPart = Int(text[text.index(after: e)...]) ?? 0
            text = text[..<e]
        }
        var all: [Character] = []
        var pointPosition = text.count
        for (offset, c) in text.enumerated() {
            if c == "." {
                pointPosition = offset
            } else {
                all.append(c)
            }
        }
        let leadingZeros = all.prefix(while: { $0 == "0" }).count
        var digits = Array(all.dropFirst(leadingZeros))
        while digits.count > 1, digits.last == "0" { digits.removeLast() }
        if digits.isEmpty { digits = ["0"] }
        let exponent = pointPosition - leadingZeros - 1 + exponentPart
        return (negative, digits, exponent)
    }
}
