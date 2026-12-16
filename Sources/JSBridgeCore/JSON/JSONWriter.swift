/// Compact JSON writer. Containers are walked with an explicit stack, so deep values cannot overflow the
/// thread stack. Strings are escaped per RFC 8259: `"` and `\`, control characters (`\b \f \n \r \t`, others as
/// `\u00XX`); `/` and non-ASCII characters are written as they are.
enum JSONWriter {
    enum NonFiniteHandling {
        case fail
        case null
    }

    static func write(_ value: JSONValue) throws(BridgeError) -> String {
        var out: [UInt8] = []
        out.reserveCapacity(128)
        if let bad = write(value, into: &out, nonFinite: .fail) {
            throw BridgeError.nonFinite(bad)
        }
        return String(decoding: out, as: UTF8.self)
    }

    static func write(_ value: JSONValue, nonFinite: NonFiniteHandling) -> String {
        var out: [UInt8] = []
        _ = write(value, into: &out, nonFinite: nonFinite)
        return String(decoding: out, as: UTF8.self)
    }

    private enum Frame {
        case array([JSONValue], next: Int)
        case object(JSONObject, next: Int)
    }

    /// Returns the first non-finite double found when `nonFinite` is `.fail`, else `nil`.
    private static func write(_ root: JSONValue, into out: inout [UInt8], nonFinite: NonFiniteHandling) -> Double? {
        var stack: [Frame] = []
        var next = root
        outer: while true {
            switch next {
            case .null:
                out.append(contentsOf: "null".utf8)
            case .bool(let b):
                out.append(contentsOf: (b ? "true" : "false").utf8)
            case .int(let i):
                out.append(contentsOf: String(i).utf8)
            case .double(let d):
                if d.isFinite {
                    out.append(contentsOf: JavaNumberFormat.string(d).utf8)
                } else if nonFinite == .null {
                    out.append(contentsOf: "null".utf8)
                } else {
                    return d
                }
            case .string(let s):
                writeString(s, into: &out)
            case .array(let elements):
                if let first = elements.first {
                    out.append(UInt8(ascii: "["))
                    stack.append(.array(elements, next: 1))
                    next = first
                    continue outer
                }
                out.append(contentsOf: "[]".utf8)
            case .object(let members):
                if !members.isEmpty {
                    out.append(UInt8(ascii: "{"))
                    let first = members.member(at: 0)
                    writeString(first.key, into: &out)
                    out.append(UInt8(ascii: ":"))
                    stack.append(.object(members, next: 1))
                    next = first.value
                    continue outer
                }
                out.append(contentsOf: "{}".utf8)
            }

            // The current value is written: continue with the next sibling or close containers.
            while let frame = stack.popLast() {
                switch frame {
                case .array(let elements, let index):
                    if index < elements.count {
                        out.append(UInt8(ascii: ","))
                        stack.append(.array(elements, next: index + 1))
                        next = elements[index]
                        continue outer
                    }
                    out.append(UInt8(ascii: "]"))
                case .object(let members, let index):
                    if index < members.count {
                        out.append(UInt8(ascii: ","))
                        let member = members.member(at: index)
                        writeString(member.key, into: &out)
                        out.append(UInt8(ascii: ":"))
                        stack.append(.object(members, next: index + 1))
                        next = member.value
                        continue outer
                    }
                    out.append(UInt8(ascii: "}"))
                }
            }
            return nil
        }
    }

    private static let hexDigits = Array("0123456789abcdef".utf8)

    static func writeString(_ s: String, into out: inout [UInt8]) {
        out.append(UInt8(ascii: "\""))
        for byte in s.utf8 {
            switch byte {
            case UInt8(ascii: "\""): out.append(contentsOf: [0x5C, 0x22])
            case UInt8(ascii: "\\"): out.append(contentsOf: [0x5C, 0x5C])
            case 0x08: out.append(contentsOf: [0x5C, UInt8(ascii: "b")])
            case 0x0C: out.append(contentsOf: [0x5C, UInt8(ascii: "f")])
            case 0x0A: out.append(contentsOf: [0x5C, UInt8(ascii: "n")])
            case 0x0D: out.append(contentsOf: [0x5C, UInt8(ascii: "r")])
            case 0x09: out.append(contentsOf: [0x5C, UInt8(ascii: "t")])
            case 0x00..<0x20:
                out.append(contentsOf: [0x5C, UInt8(ascii: "u"), 0x30, 0x30])
                out.append(hexDigits[Int(byte >> 4)])
                out.append(hexDigits[Int(byte & 0x0F)])
            default:
                out.append(byte)
            }
        }
        out.append(UInt8(ascii: "\""))
    }
}
