#if os(macOS)
    import Foundation
    import JSBridgeCore
    import Testing

    /// The comparison of every reply two hosts gave to one corpus file.
    struct DifferentialResult {
        var compared = 0
        var identical = 0
        var tally = DifferenceTally()
        var mismatches: [String] = []

        /// Compares the replies, sorted by request id. `kotlin` and `swift` are the replies each host sent, by id.
        init(entries: [CorpusEntry], kotlin: [String: [JSONValue]], swift: [String: [JSONValue]]) {
            var entriesByID: [String: CorpusEntry] = [:]
            for entry in entries {
                if let id = entry.id, entriesByID[id] == nil { entriesByID[id] = entry }
            }
            let ids = Set(kotlin.keys).union(swift.keys).union(entriesByID.keys).sorted()
            for id in ids {
                let entry = entriesByID[id]
                let kotlinReplies = kotlin[id] ?? []
                let swiftReplies = swift[id] ?? []
                guard entry != nil || (kotlinReplies.isEmpty && swiftReplies.isEmpty) else {
                    mismatches.append("reply with id \(id) that no request in the corpus has")
                    continue
                }
                compared += 1
                let location = entry?.location ?? id
                switch ReplyComparison.compare(kotlin: kotlinReplies, swift: swiftReplies, request: entry?.request) {
                case .same: identical += 1
                case .accepted(let differences): tally.record(differences, for: location)
                case .mismatch(let detail):
                    mismatches.append("\(location)\n  request \(entry?.request ?? "?")\n  \(detail)")
                }
            }
        }

        var summary: String {
            "\(compared) request ids compared: \(identical) identical after normalisation, "
                + "\(compared - identical - mismatches.count) with accepted differences, \(mismatches.count) mismatches\n"
                + tally.description
        }
    }
#endif
