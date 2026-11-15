/// Reads the top-level `type`, `id` and `operation` string fields of a wire message in one linear pass,
/// without building a tree and without recursion, and checks the nesting depth.
///
/// Nested values are skipped with an explicit heap stack, so page-supplied input of any depth cannot overflow
/// the thread stack. The last occurrence of a duplicate key wins, and a field whose value is not a string reads
/// as `nil`. Works on UTF-8 bytes: every structural character is ASCII, and bytes of multi-byte sequences are
/// never ASCII, so the result is the same as scanning UTF-16 code units. Behaviour matches the Kotlin host's
/// envelope scanner.
package enum EnvelopeScanner {
    package struct Envelope: Sendable, Equatable {
        package let type: String?
        package let id: String?
        package let operation: String?

        package init(type: String?, id: String?, operation: String?) {
            self.type = type
            self.id = id
            self.operation = operation
        }
    }

    /// `true` if any `{`/`[` is nested deeper than `maxDepth` (the outermost container is depth 1). Brackets
    /// inside double-quoted strings do not count. An unterminated string ends the scan with `false` (the parser
    /// rejects such input anyway).
    package static func exceedsNestingDepth(_ raw: String, maxDepth: Int) -> Bool {
        var raw = raw
        return raw.withUTF8 { s in
            var depth = 0
            var i = 0
            while i < s.count {
                switch s[i] {
                case UInt8(ascii: "\""):
                    guard let end = skipString(s, from: i) else { return false }
                    i = end
                    continue
                case UInt8(ascii: "{"), UInt8(ascii: "["):
                    depth += 1
                    if depth > maxDepth { return true }
                case UInt8(ascii: "}"), UInt8(ascii: "]"):
                    if depth > 0 { depth -= 1 }
                default:
                    break
                }
                i += 1
            }
            return false
        }
    }

    /// The envelope fields, or `nil` if `raw` is not a single JSON object.
    package static func scan(_ raw: String) -> Envelope? {
        var raw = raw
        return raw.withUTF8 { s in scan(s) }
    }

    private static func scan(_ s: UnsafeBufferPointer<UInt8>) -> Envelope? {
        let n = s.count
        var i = skipWhitespace(s, from: 0)
        guard i < n, s[i] == UInt8(ascii: "{") else { return nil }
        i = skipWhitespace(s, from: i + 1)

        var type: String?
        var id: String?
        var operation: String?

        if i < n, s[i] == UInt8(ascii: "}") {
            i += 1
        } else {
            while true {
                guard i < n, s[i] == UInt8(ascii: "\"") else { return nil }
                guard let keyEnd = skipString(s, from: i), let key = decodeString(s, start: i, end: keyEnd) else {
                    return nil
                }
                i = skipWhitespace(s, from: keyEnd)
                guard i < n, s[i] == UInt8(ascii: ":") else { return nil }
                i = skipWhitespace(s, from: i + 1)
                guard i < n else { return nil }

                let valueStart = i
                guard let valueEnd = skipValue(s, from: i) else { return nil }
                if key == "type" || key == "id" || key == "operation" {
                    var value: String?
                    if s[valueStart] == UInt8(ascii: "\"") {
                        guard let decoded = decodeString(s, start: valueStart, end: valueEnd) else { return nil }
                        value = decoded
                    }
                    switch key {
                    case "type": type = value
                    case "id": id = value
                    default: operation = value
                    }
                }

                i = skipWhitespace(s, from: valueEnd)
                guard i < n else { return nil }
                if s[i] == UInt8(ascii: ",") {
                    i = skipWhitespace(s, from: i + 1)
                } else if s[i] == UInt8(ascii: "}") {
                    i += 1
                    break
                } else {
                    return nil
                }
            }
        }
        return skipWhitespace(s, from: i) == n ? Envelope(type: type, id: id, operation: operation) : nil
    }

    private static func isWhitespace(_ c: UInt8) -> Bool {
        c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09
    }

    private static func skipWhitespace(_ s: UnsafeBufferPointer<UInt8>, from: Int) -> Int {
        var i = from
        while i < s.count, isWhitespace(s[i]) { i += 1 }
        return i
    }

    /// `from` is at an opening quote. Returns the index after the closing quote, or `nil`.
    private static func skipString(_ s: UnsafeBufferPointer<UInt8>, from: Int) -> Int? {
        var i = from + 1
        while i < s.count {
            switch s[i] {
            case UInt8(ascii: "\""): return i + 1
            case UInt8(ascii: "\\"): i += 2
            default: i += 1
            }
        }
        return nil
    }

    /// Skips one value starting at `from`. Returns the index after it, or `nil` if malformed.
    private static func skipValue(_ s: UnsafeBufferPointer<UInt8>, from: Int) -> Int? {
        let first = s[from]
        if first == UInt8(ascii: "\"") { return skipString(s, from: from) }
        if first != UInt8(ascii: "{") && first != UInt8(ascii: "[") {
            // Number or literal: validation is left to the parser.
            var i = from
            while i < s.count {
                let c = s[i]
                if c == UInt8(ascii: ",") || c == UInt8(ascii: "}") || c == UInt8(ascii: "]") || isWhitespace(c) {
                    break
                }
                i += 1
            }
            return i == from ? nil : i
        }
        // Container: explicit stack of expected closers (heap, not thread stack).
        var closers: [UInt8] = []
        var i = from
        while i < s.count {
            let c = s[i]
            switch c {
            case UInt8(ascii: "\""):
                guard let end = skipString(s, from: i) else { return nil }
                i = end
                continue
            case UInt8(ascii: "{"):
                closers.append(UInt8(ascii: "}"))
            case UInt8(ascii: "["):
                closers.append(UInt8(ascii: "]"))
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                guard closers.last == c else { return nil }
                closers.removeLast()
                if closers.isEmpty { return i + 1 }
            default:
                break
            }
            i += 1
        }
        return nil
    }

    /// Decodes the string literal from `start` (opening quote) to `end` (after the closing quote).
    private static func decodeString(_ s: UnsafeBufferPointer<UInt8>, start: Int, end: Int) -> String? {
        let contentEnd = end - 1
        guard contentEnd > start else { return nil }
        let content = UnsafeBufferPointer(rebasing: s[(start + 1)..<contentEnd])
        if !content.contains(UInt8(ascii: "\\")) {
            return String(decoding: content, as: UTF8.self)
        }
        // Escapes are decoded over UTF-16 so a `\uXXXX` surrogate pair combines exactly as in the Kotlin host.
        let utf16 = Array(String(decoding: content, as: UTF8.self).utf16)
        var units: [UInt16] = []
        units.reserveCapacity(utf16.count)
        var i = 0
        while i < utf16.count {
            let c = utf16[i]
            if c != 0x5C {
                units.append(c)
                i += 1
                continue
            }
            guard i + 1 < utf16.count else { return nil }
            switch utf16[i + 1] {
            case 0x22: units.append(0x22)
            case 0x5C: units.append(0x5C)
            case 0x2F: units.append(0x2F)
            case 0x62: units.append(0x08)
            case 0x66: units.append(0x0C)
            case 0x6E: units.append(0x0A)
            case 0x72: units.append(0x0D)
            case 0x74: units.append(0x09)
            case 0x75:
                guard i + 6 <= utf16.count, let code = hex4(utf16[(i + 2)..<(i + 6)]) else { return nil }
                units.append(code)
                i += 6
                continue
            default:
                return nil
            }
            i += 2
        }
        return String(decoding: units, as: UTF16.self)
    }

    private static func hex4(_ units: ArraySlice<UInt16>) -> UInt16? {
        var value: UInt16 = 0
        for u in units {
            let digit: UInt16
            switch u {
            case 0x30...0x39: digit = u - 0x30
            case 0x41...0x46: digit = u - 0x41 + 10
            case 0x61...0x66: digit = u - 0x61 + 10
            default: return nil
            }
            value = value << 4 | digit
        }
        return value
    }
}
