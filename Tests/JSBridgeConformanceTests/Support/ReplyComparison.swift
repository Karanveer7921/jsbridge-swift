#if os(macOS)
    import Foundation
    import JSBridgeCore

    /// A known difference between the Kotlin host and the Swift host that is accepted. Every difference the
    /// comparison finds must be attributed to one of these; anything else fails the test.
    enum AcceptedDifference: String, CaseIterable, Comparable, Sendable {
        case envelopeStringFieldGivenNumberOrBoolean
        case dateOutsideGrammarOrBelowMilliseconds
        case javaOnlyNumericString
        case nonStandardJSON
        case integerBeyondDoublePrecision
        case numberText
        case loneSurrogate

        var explanation: String {
            switch self {
            case .envelopeStringFieldGivenNumberOrBoolean:
                "A number or boolean in an envelope string field (path, sessionId, bridgeName, clientVersion): "
                    + "Kotlin turns the literal text into a string, Swift answers INVALID_REQUEST."
            case .dateOutsideGrammarOrBelowMilliseconds:
                "Dates: a Kotlin Instant echoes sub-millisecond digits, a Swift Date keeps milliseconds. Forms "
                    + "outside the protocol's date grammar that Java accepts (a dot without digits, an offset with "
                    + "seconds) are rejected by Swift. JavaScript's toISOString() produces none of these."
            case .javaOnlyNumericString:
                "Numeric strings with surrounding whitespace, hex floats or d/f suffixes: Kotlin parses them with "
                    + "Java's grammar, Swift accepts only plain decimal numbers and answers INVALID_REQUEST."
            case .nonStandardJSON:
                "Unquoted tokens (not standard JSON): Kotlin reads them leniently, Swift does not accept the "
                    + "message."
            case .integerBeyondDoublePrecision:
                "Integers between 2^53 and 2^63: Swift keeps them exact, Kotlin rounds them through Double. "
                    + "JavaScript cannot send such numbers exactly."
            case .numberText:
                "Number text: Swift prints the shortest round-trip digits; the JVM server runs on Java 17, which "
                    + "prints longer digits for some doubles (9.999999999999999E22 for 1.0E23), and Kotlin writes "
                    + "whole Double results as 1.0. Compared by value."
            case .loneSurrogate:
                "Lone UTF-16 surrogates in strings: a Swift String cannot hold them and uses U+FFFD; Kotlin keeps "
                    + "them (the JVM server's UTF-8 output prints them as '?')."
            }
        }

        static func < (lhs: Self, rhs: Self) -> Bool {
            allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
        }
    }

    /// The outcome of comparing the replies of both hosts to one request.
    enum Verdict: Equatable {
        case same
        case accepted(Set<AcceptedDifference>)
        case mismatch(String)
    }

    /// Normalises and compares replies.
    ///
    /// Normalisation: `error.message` is ignored (its wording is informative, not part of the protocol), so is the
    /// `init` result's `bridgeVersion`. The `init` capability list is compared with the Swift expectation: the
    /// Kotlin list without the members the Swift sample cannot have (`typed:unserializable`, whose `Any` result has
    /// no Swift equivalent, and the thread demos the JVM server does not register).
    enum ReplyComparison {
        /// Capabilities of the Kotlin sample without a Swift equivalent.
        static func isKotlinOnly(path: String) -> Bool {
            path == "typed:unserializable" || path.hasPrefix("threadDemo") || path.hasPrefix("threadTest")
        }

        static func normalised(_ reply: JSONValue, fromKotlin: Bool) -> JSONValue {
            guard case .object(var object) = reply else { return reply }
            if case .object(var error)? = object["error"] {
                error["message"] = nil
                object["error"] = .object(error)
            }
            if case .object(var result)? = object["result"], case .array(let capabilities)? = result["capabilities"] {
                result["bridgeVersion"] = nil
                if fromKotlin {
                    result["capabilities"] = .array(
                        capabilities.filter { !isKotlinOnly(path: $0["path"]?.stringValue ?? "") })
                }
                object["result"] = .object(result)
            }
            return .object(object)
        }

        /// Compares the replies both hosts sent for one request id (normally zero or one each).
        static func compare(kotlin: [JSONValue], swift: [JSONValue], request: String?) -> Verdict {
            let traits = RequestTraits(request ?? "")
            guard kotlin.count == swift.count else {
                if traits.isNotStandardJSON, kotlin.count == 1, swift.isEmpty || swift.allSatisfy(isInvalidRequest) {
                    return .accepted([.nonStandardJSON])
                }
                return .mismatch("Kotlin sent \(kotlin.count) replies, Swift \(swift.count)")
            }
            var accepted: Set<AcceptedDifference> = []
            for (k, s) in zip(kotlin, swift) {
                switch compare(kotlin: k, swift: s, traits: traits) {
                case .same: continue
                case .accepted(let reasons): accepted.formUnion(reasons)
                case .mismatch(let message): return .mismatch(message)
                }
            }
            return accepted.isEmpty ? .same : .accepted(accepted)
        }

        static func compare(kotlin: JSONValue, swift: JSONValue, traits: RequestTraits) -> Verdict {
            let k = normalised(kotlin, fromKotlin: true)
            let s = normalised(swift, fromKotlin: false)
            if k == s { return .same }

            var notes: Set<AcceptedDifference> = []
            if ValueMatch(tolerance: []).matches(k, s, notes: &notes) { return .accepted(notes) }
            if traits.hasLoneSurrogate {
                notes = []
                if ValueMatch(tolerance: [.replacementCharacter]).matches(k, s, notes: &notes) {
                    return .accepted(notes.union([.loneSurrogate]))
                }
            }
            if traits.hasIntegerBeyondDoublePrecision {
                notes = []
                if ValueMatch(tolerance: [.doubleRounding]).matches(k, s, notes: &notes) {
                    return .accepted([.integerBeyondDoublePrecision])
                }
                // The rounded input then changes whatever the member computes from it (a date far beyond the
                // JavaScript range, for example): accepted when both hosts end the same way.
                if outcome(k) == outcome(s) { return .accepted([.integerBeyondDoublePrecision]) }
            }
            if traits.hasNumberOrBooleanInEnvelopeStringField, isInvalidRequest(s) {
                return .accepted([.envelopeStringFieldGivenNumberOrBoolean])
            }
            if traits.hasDateOutsideGrammar, isInvalidRequest(s), !isInvalidRequest(k) {
                return .accepted([.dateOutsideGrammarOrBelowMilliseconds])
            }
            if traits.hasDateBelowMilliseconds, let kDate = k["result"]?.stringValue,
                let sDate = s["result"]?.stringValue, truncatedToMilliseconds(kDate) == sDate,
                k["status"] == s["status"]
            {
                return .accepted([.dateOutsideGrammarOrBelowMilliseconds])
            }
            if traits.hasJavaOnlyNumericString, isInvalidRequest(s), !isInvalidRequest(k) {
                return .accepted([.javaOnlyNumericString])
            }
            return .mismatch("Kotlin \(k)\n  Swift \(s)")
        }

        static func isInvalidRequest(_ reply: JSONValue) -> Bool {
            reply["error"]?["code"]?.stringValue == BridgeErrorCode.invalidRequest
        }

        /// The status and, for errors, the code.
        private static func outcome(_ reply: JSONValue) -> [String?] {
            [reply["status"]?.stringValue, reply["error"]?["code"]?.stringValue]
        }

        /// A Kotlin `Instant` text cut to milliseconds the way a Swift `Date` prints it (`.123456Z` → `.123Z`,
        /// `.000Z` → `Z`).
        static func truncatedToMilliseconds(_ text: String) -> String {
            guard let match = text.firstMatch(of: /^(.*:\d\d)\.(\d+)Z$/) else { return text }
            let millis = String(match.2.prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0)
            return millis == "000" ? "\(match.1)Z" : "\(match.1).\(millis)Z"
        }
    }

    /// What a request contains that can make the hosts answer differently.
    struct RequestTraits {
        let isNotStandardJSON: Bool
        let hasNumberOrBooleanInEnvelopeStringField: Bool
        let hasLoneSurrogate: Bool
        let hasIntegerBeyondDoublePrecision: Bool
        let hasDateOutsideGrammar: Bool
        let hasDateBelowMilliseconds: Bool
        let hasJavaOnlyNumericString: Bool

        init(_ request: String) {
            let parsed = try? JSONValue.parse(request, maxDepth: 100_000)
            isNotStandardJSON = !request.isEmpty && parsed == nil
            hasLoneSurrogate = Self.containsLoneSurrogateEscape(request)
            var strings: [String] = []
            var integers: [Int64] = []
            if let parsed { Self.collect(parsed, strings: &strings, integers: &integers) }
            let envelopeStringFields = ["path", "sessionId", "bridgeName", "clientVersion"]
            hasNumberOrBooleanInEnvelopeStringField = envelopeStringFields.contains { field in
                switch parsed?["payload"]?[field] {
                case .int?, .double?, .bool?: true
                default: false
                }
            }
            hasIntegerBeyondDoublePrecision = integers.contains { $0.magnitude > 1 << 53 }
            let dates = strings.filter { $0.contains(/^\d{4}-\d\d-\d\d[Tt]/) }
            hasDateOutsideGrammar = dates.contains { $0.contains(/\.[Zz+-]|[+-]\d\d:\d\d:\d\d$/) }
            hasDateBelowMilliseconds = dates.contains { $0.contains(/\.\d{4,}/) }
            hasJavaOnlyNumericString = strings.contains(where: Self.isJavaOnlyNumber)
        }

        /// Strings (values and object keys) and integers anywhere in the request.
        private static func collect(_ value: JSONValue, strings: inout [String], integers: inout [Int64]) {
            switch value {
            case .string(let text): strings.append(text)
            case .int(let number): integers.append(number)
            case .array(let elements):
                for element in elements { collect(element, strings: &strings, integers: &integers) }
            case .object(let object):
                for (key, member) in object {
                    strings.append(key)
                    collect(member, strings: &strings, integers: &integers)
                }
            default: break
            }
        }

        /// A number Java's `Double.parseDouble` reads but the protocol's plain decimal grammar does not:
        /// surrounding whitespace, a hex float, or a `d`/`f` suffix.
        static func isJavaOnlyNumber(_ text: String) -> Bool {
            let decimal = /[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?/
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            if trimmed != text, trimmed.wholeMatch(of: decimal) != nil { return true }
            if trimmed.wholeMatch(of: /[+-]?0[xX][0-9a-fA-F]*\.?[0-9a-fA-F]*[pP][+-]?\d+[dDfF]?/) != nil {
                return true
            }
            return trimmed.wholeMatch(of: /[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?[dDfF]/) != nil
        }

        /// Whether the JSON text has a `\uD800`–`\uDFFF` escape that is not part of a surrogate pair.
        static func containsLoneSurrogateEscape(_ text: String) -> Bool {
            var pendingHigh = false
            var previousEnd: String.Index?
            for match in text.matches(of: /\\u([dD][89a-fA-F][0-9a-fA-F]{2})/) {
                let unit = UInt16(match.1, radix: 16) ?? 0
                let adjacent = previousEnd == match.range.lowerBound
                if unit < 0xDC00 {
                    if pendingHigh { return true }
                    pendingHigh = true
                } else {
                    if !(pendingHigh && adjacent) { return true }
                    pendingHigh = false
                }
                previousEnd = match.range.upperBound
            }
            return pendingHigh
        }
    }

    /// Structural comparison of two normalised replies with number and string tolerances.
    struct ValueMatch {
        struct Tolerance: OptionSet {
            let rawValue: Int
            /// Integers beyond 2^53 compare equal to their nearest `Double`.
            static let doubleRounding = Tolerance(rawValue: 1)
            /// U+FFFD in a Swift string compares equal to `?` in the Kotlin string.
            static let replacementCharacter = Tolerance(rawValue: 2)
        }

        let tolerance: Tolerance

        /// Numbers are always compared by value; a different text of the same number is noted as `numberText`.
        func matches(_ kotlin: JSONValue, _ swift: JSONValue, notes: inout Set<AcceptedDifference>) -> Bool {
            switch (kotlin, swift) {
            case (.int(let k), .int(let s)):
                return k == s || (tolerance.contains(.doubleRounding) && Double(k) == Double(s))
            case (.int(let i), .double(let d)), (.double(let d), .int(let i)):
                guard Double(i) == d else { return false }
                if i.magnitude <= 1 << 53 {
                    notes.insert(.numberText)
                    return true
                }
                return tolerance.contains(.doubleRounding)
            case (.double(let k), .double(let s)):
                return k == s
            case (.string(let k), .string(let s)):
                return k == s || stringsMatch(k, s, notes: &notes)
            case (.array(let k), .array(let s)):
                return k.count == s.count && zip(k, s).allSatisfy { matches($0, $1, notes: &notes) }
            case (.object(let k), .object(let s)):
                let swiftByKey = Dictionary(
                    s.map { (key: keyForComparison($0.key), value: $0.value) }, uniquingKeysWith: { first, _ in first })
                guard swiftByKey.count == k.count else { return false }
                for (key, value) in k {
                    guard let other = swiftByKey[key], matches(value, other, notes: &notes) else { return false }
                }
                if tolerance.contains(.replacementCharacter), s.keys.contains(where: { $0.contains("\u{FFFD}") }) {
                    notes.insert(.loneSurrogate)
                }
                return true
            default:
                return kotlin == swift
            }
        }

        private func keyForComparison(_ swiftKey: String) -> String {
            tolerance.contains(.replacementCharacter) ? swiftKey.replacing("\u{FFFD}", with: "?") : swiftKey
        }

        /// Strings that differ only in the text of numbers inside them (Java 17 digits), or in U+FFFD for `?`.
        private func stringsMatch(_ kotlin: String, _ swift: String, notes: inout Set<AcceptedDifference>) -> Bool {
            var swift = swift
            if tolerance.contains(.replacementCharacter), swift.contains("\u{FFFD}") {
                swift = swift.replacing("\u{FFFD}", with: "?")
                if kotlin == swift {
                    notes.insert(.loneSurrogate)
                    return true
                }
            }
            let number = /-?\d+(?:\.\d+)?(?:E-?\d+)?/
            let kParts = kotlin.split(separator: number, omittingEmptySubsequences: false)
            let sParts = swift.split(separator: number, omittingEmptySubsequences: false)
            let kNumbers = kotlin.matches(of: number).map { String($0.output) }
            let sNumbers = swift.matches(of: number).map { String($0.output) }
            guard kParts == sParts, kNumbers.count == sNumbers.count else { return false }
            var textDiffers = false
            for (k, s) in zip(kNumbers, sNumbers) where k != s {
                guard let kValue = Double(k), let sValue = Double(s) else { return false }
                if tolerance.contains(.doubleRounding), kValue == sValue { continue }
                // Java 17 may print a longer digit string; it still reads back as the same double, or as its
                // neighbour (one unit in the last place). Both texts must be double texts: an exact integer beyond
                // 2^53 on the Swift side is a different number, not a different text.
                let isDoubleText = { (text: String) in text.contains(".") || text.contains("E") }
                guard isDoubleText(k), isDoubleText(s) || sValue.magnitude <= 0x1p53,
                    kValue == sValue || kValue.nextUp == sValue || kValue.nextDown == sValue
                else { return false }
                textDiffers = true
            }
            if textDiffers { notes.insert(.numberText) }
            return true
        }
    }

    /// Per-difference counts of the requests that hit each accepted difference.
    struct DifferenceTally: CustomStringConvertible {
        private(set) var counts: [AcceptedDifference: [String]] = [:]

        mutating func record(_ differences: Set<AcceptedDifference>, for request: String) {
            for difference in differences { counts[difference, default: []].append(request) }
        }

        var description: String {
            guard !counts.isEmpty else { return "no accepted differences" }
            return counts.keys.sorted().map { difference in
                let cases = counts[difference] ?? []
                return "\(difference.rawValue): \(cases.count) case(s) (\(cases.joined(separator: "; ")))\n"
                    + "    \(difference.explanation)"
            }.joined(separator: "\n")
        }
    }
#endif
