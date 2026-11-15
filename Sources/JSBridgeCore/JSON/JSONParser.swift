/// Why ``JSONValue/parse(_:maxDepth:)`` rejected its input.
public struct JSONParseError: Error, Sendable, Equatable, CustomStringConvertible {
    public enum Reason: Sendable, Equatable {
        /// The text is not standard JSON.
        case malformed
        /// A number literal is valid JSON but its value is outside the `Double` range.
        case numberOutOfRange
        /// `{`/`[` nesting exceeds the limit.
        case nestingTooDeep
    }

    public let reason: Reason
    /// UTF-8 byte offset where the problem was found.
    public let offset: Int

    public var description: String {
        switch reason {
        case .malformed: return "Malformed JSON at byte \(offset)"
        case .numberOutOfRange: return "Number out of range at byte \(offset)"
        case .nestingTooDeep: return "JSON nesting too deep at byte \(offset)"
        }
    }
}

/// Iterative RFC 8259 parser over UTF-8 bytes. Nesting is tracked with an explicit heap stack, so input of any
/// depth cannot overflow the thread stack.
enum JSONParser {
    /// - Parameter keepsOutOfRangeNumbers: when `true`, a number literal beyond the `Double` range parses as
    ///   `.double(±infinity)` instead of failing. Request decoding uses this so such a value is rejected only when
    ///   it is decoded (as the Kotlin host does), not as a syntax error that would leave the request unanswered.
    static func parse(_ text: String, maxDepth: Int, keepsOutOfRangeNumbers: Bool = false) throws(JSONParseError)
        -> JSONValue
    {
        var text = text
        let result: Result<JSONValue, JSONParseError> = text.withUTF8 { bytes in
            var parser = Cursor(bytes: bytes, maxDepth: maxDepth, keepsOutOfRangeNumbers: keepsOutOfRangeNumbers)
            do throws(JSONParseError) {
                return .success(try parser.parseDocument())
            } catch {
                return .failure(error)
            }
        }
        return try result.get()
    }

    private enum Frame {
        case array([JSONValue])
        case object(JSONObject, key: String)
    }

    private struct Cursor {
        let bytes: UnsafeBufferPointer<UInt8>
        let maxDepth: Int
        let keepsOutOfRangeNumbers: Bool
        var index = 0

        init(bytes: UnsafeBufferPointer<UInt8>, maxDepth: Int, keepsOutOfRangeNumbers: Bool) {
            self.bytes = bytes
            self.maxDepth = maxDepth
            self.keepsOutOfRangeNumbers = keepsOutOfRangeNumbers
        }

        func fail(_ reason: JSONParseError.Reason = .malformed) -> JSONParseError {
            JSONParseError(reason: reason, offset: index)
        }

        var current: UInt8? { index < bytes.count ? bytes[index] : nil }

        mutating func skipWhitespace() {
            while index < bytes.count {
                switch bytes[index] {
                case 0x20, 0x09, 0x0A, 0x0D: index += 1
                default: return
                }
            }
        }

        mutating func expect(_ byte: UInt8) throws(JSONParseError) {
            skipWhitespace()
            guard current == byte else { throw fail() }
            index += 1
        }

        mutating func parseDocument() throws(JSONParseError) -> JSONValue {
            let value = try parseValue()
            skipWhitespace()
            guard index == bytes.count else { throw fail() }
            return value
        }

        mutating func parseKey() throws(JSONParseError) -> String {
            skipWhitespace()
            guard current == UInt8(ascii: "\"") else { throw fail() }
            let key = try parseString()
            try expect(UInt8(ascii: ":"))
            return key
        }

        /// One state machine for all containers, so nesting lives on the heap stack, not the call stack.
        mutating func parseValue() throws(JSONParseError) -> JSONValue {
            var stack: [Frame] = []
            outer: while true {
                skipWhitespace()
                guard let byte = current else { throw fail() }
                var value: JSONValue
                switch byte {
                case UInt8(ascii: "{"):
                    guard stack.count < maxDepth else { throw fail(.nestingTooDeep) }
                    index += 1
                    skipWhitespace()
                    if current == UInt8(ascii: "}") {
                        index += 1
                        value = .object(JSONObject())
                    } else {
                        stack.append(.object(JSONObject(), key: try parseKey()))
                        continue outer
                    }
                case UInt8(ascii: "["):
                    guard stack.count < maxDepth else { throw fail(.nestingTooDeep) }
                    index += 1
                    skipWhitespace()
                    if current == UInt8(ascii: "]") {
                        index += 1
                        value = .array([])
                    } else {
                        stack.append(.array([]))
                        continue outer
                    }
                case UInt8(ascii: "\""):
                    value = .string(try parseString())
                case UInt8(ascii: "t"):
                    try parseLiteral("true")
                    value = .bool(true)
                case UInt8(ascii: "f"):
                    try parseLiteral("false")
                    value = .bool(false)
                case UInt8(ascii: "n"):
                    try parseLiteral("null")
                    value = .null
                case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"):
                    value = try parseNumber()
                default:
                    throw fail()
                }

                // A value is complete: attach it to the enclosing containers, closing them as needed.
                while let frame = stack.popLast() {
                    skipWhitespace()
                    switch frame {
                    case .array(var elements):
                        elements.append(value)
                        switch current {
                        case UInt8(ascii: ","):
                            index += 1
                            stack.append(.array(elements))
                            continue outer
                        case UInt8(ascii: "]"):
                            index += 1
                            value = .array(elements)
                        default:
                            throw fail()
                        }
                    case .object(var members, let key):
                        members[key] = value
                        switch current {
                        case UInt8(ascii: ","):
                            index += 1
                            stack.append(.object(members, key: try parseKey()))
                            continue outer
                        case UInt8(ascii: "}"):
                            index += 1
                            value = .object(members)
                        default:
                            throw fail()
                        }
                    }
                }
                return value
            }
        }

        mutating func parseLiteral(_ literal: StaticString) throws(JSONParseError) {
            let count = literal.utf8CodeUnitCount
            guard bytes.count - index >= count else { throw fail() }
            let start = literal.utf8Start
            for offset in 0..<count where bytes[index + offset] != start[offset] {
                throw fail()
            }
            index += count
        }

        mutating func parseNumber() throws(JSONParseError) -> JSONValue {
            let start = index
            var isInteger = true
            if current == UInt8(ascii: "-") { index += 1 }
            guard let first = current, first.isASCIIDigit else { throw fail() }
            if first == UInt8(ascii: "0") {
                index += 1
            } else {
                while let c = current, c.isASCIIDigit { index += 1 }
            }
            if current == UInt8(ascii: ".") {
                isInteger = false
                index += 1
                guard let c = current, c.isASCIIDigit else { throw fail() }
                while let c = current, c.isASCIIDigit { index += 1 }
            }
            if current == UInt8(ascii: "e") || current == UInt8(ascii: "E") {
                isInteger = false
                index += 1
                if current == UInt8(ascii: "+") || current == UInt8(ascii: "-") { index += 1 }
                guard let c = current, c.isASCIIDigit else { throw fail() }
                while let c = current, c.isASCIIDigit { index += 1 }
            }
            let text = String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<index]), as: UTF8.self)
            if isInteger, let exact = Int64(text) {
                return .int(exact)
            }
            guard let d = Double(text), d.isFinite || keepsOutOfRangeNumbers else {
                index = start
                throw fail(.numberOutOfRange)
            }
            return .double(d)
        }

        /// `index` is at the opening quote. Leaves `index` after the closing quote.
        mutating func parseString() throws(JSONParseError) -> String {
            index += 1
            let start = index
            // Fast path: no escapes.
            while index < bytes.count {
                let c = bytes[index]
                if c == UInt8(ascii: "\"") {
                    let s = String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<index]), as: UTF8.self)
                    index += 1
                    return s
                }
                if c == UInt8(ascii: "\\") { break }
                if c < 0x20 { throw fail() }
                index += 1
            }
            guard index < bytes.count else { throw fail() }

            var out: [UInt8] = Array(UnsafeBufferPointer(rebasing: bytes[start..<index]))
            while index < bytes.count {
                let c = bytes[index]
                switch c {
                case UInt8(ascii: "\""):
                    index += 1
                    return String(decoding: out, as: UTF8.self)
                case UInt8(ascii: "\\"):
                    index += 1
                    guard let e = current else { throw fail() }
                    index += 1
                    switch e {
                    case UInt8(ascii: "\""): out.append(0x22)
                    case UInt8(ascii: "\\"): out.append(0x5C)
                    case UInt8(ascii: "/"): out.append(0x2F)
                    case UInt8(ascii: "b"): out.append(0x08)
                    case UInt8(ascii: "f"): out.append(0x0C)
                    case UInt8(ascii: "n"): out.append(0x0A)
                    case UInt8(ascii: "r"): out.append(0x0D)
                    case UInt8(ascii: "t"): out.append(0x09)
                    case UInt8(ascii: "u"): appendScalar(try parseUnicodeEscape(), to: &out)
                    default: throw fail()
                    }
                default:
                    if c < 0x20 { throw fail() }
                    out.append(c)
                    index += 1
                }
            }
            throw fail()
        }

        /// `index` is just after `\u`. Combines surrogate pairs; a lone surrogate becomes U+FFFD, because a Swift
        /// `String` cannot hold one.
        mutating func parseUnicodeEscape() throws(JSONParseError) -> Unicode.Scalar {
            let high = try parseHex4()
            if (0xD800...0xDBFF).contains(high) {
                if bytes.count - index >= 6, bytes[index] == UInt8(ascii: "\\"), bytes[index + 1] == UInt8(ascii: "u") {
                    let save = index
                    index += 2
                    let low = try parseHex4()
                    if (0xDC00...0xDFFF).contains(low) {
                        let value = 0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00)
                        return Unicode.Scalar(value) ?? "\u{FFFD}"
                    }
                    index = save  // the next escape is decoded on its own
                }
                return "\u{FFFD}"
            }
            return Unicode.Scalar(high) ?? "\u{FFFD}"
        }

        mutating func parseHex4() throws(JSONParseError) -> UInt32 {
            guard bytes.count - index >= 4 else { throw fail() }
            var value: UInt32 = 0
            for _ in 0..<4 {
                let c = bytes[index]
                let digit: UInt8
                switch c {
                case UInt8(ascii: "0")...UInt8(ascii: "9"): digit = c - UInt8(ascii: "0")
                case UInt8(ascii: "a")...UInt8(ascii: "f"): digit = c - UInt8(ascii: "a") + 10
                case UInt8(ascii: "A")...UInt8(ascii: "F"): digit = c - UInt8(ascii: "A") + 10
                default: throw fail()
                }
                value = value << 4 | UInt32(digit)
                index += 1
            }
            return value
        }

        func appendScalar(_ scalar: Unicode.Scalar, to out: inout [UInt8]) {
            UTF8.encode(scalar) { out.append($0) }
        }
    }
}

extension UInt8 {
    var isASCIIDigit: Bool { self >= UInt8(ascii: "0") && self <= UInt8(ascii: "9") }
}
