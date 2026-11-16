import Synchronization

/// One WebKit reply handler, called at most once.
///
/// Calling a WebKit reply handler twice raises an Objective-C exception that Swift cannot catch, so every handler
/// the endpoint receives is wrapped in a slot. Callers also remove a slot from the pending table before answering
/// through it, so two paths never race for the same slot.
final class ReplySlot: Sendable {
    typealias Handler = @MainActor @Sendable (Any?, String?) -> Void

    private let handler: Mutex<Handler?>
    private let statistics: ReplyStatistics?

    init(_ handler: @escaping Handler, statistics: ReplyStatistics? = nil) {
        self.handler = Mutex(handler)
        self.statistics = statistics
    }

    /// Resolves the page's promise with `message`. Returns `false` if the slot was already used.
    @MainActor @discardableResult
    func reply(_ message: String) -> Bool {
        call(message, nil)
    }

    /// Rejects the page's promise with `reason`. Returns `false` if the slot was already used.
    @MainActor @discardableResult
    func fail(_ reason: String) -> Bool {
        call(nil, reason)
    }

    var isAnswered: Bool {
        handler.withLock { $0 == nil }
    }

    @MainActor
    private func call(_ reply: String?, _ error: String?) -> Bool {
        let taken = handler.withLock { handler in
            defer { handler = nil }
            return handler
        }
        guard let taken else {
            statistics?.recordSwallowed()
            return false
        }
        statistics?.recordCall()
        taken(reply, error)
        return true
    }
}

/// Counts reply-handler calls, for tests.
final class ReplyStatistics: Sendable {
    private let counts = Mutex((calls: 0, swallowed: 0))

    /// Reply handlers called.
    var calls: Int { counts.withLock { $0.calls } }
    /// Second calls stopped by a slot.
    var swallowed: Int { counts.withLock { $0.swallowed } }

    func recordCall() { counts.withLock { $0.calls += 1 } }
    func recordSwallowed() { counts.withLock { $0.swallowed += 1 } }
}

/// The reply slots of requests that wait for their reply, by request id, in arrival order and bounded.
///
/// A WebKit reply handler cannot be dropped silently (the page would see a generic failure only when it is
/// released), so a slot that leaves the table without a reply is returned to the caller, which fails it.
struct PendingReplies: ~Copyable {
    let capacity: Int
    private var slots: [String: (order: UInt64, slot: ReplySlot)] = [:]
    /// Arrival order of ids. Entries whose slot has left the table are skipped lazily.
    private var order: [(order: UInt64, id: String)] = []
    private var head = 0
    private var nextOrder: UInt64 = 0

    init(capacity: Int) {
        self.capacity = max(1, capacity)
    }

    var count: Int { slots.count }

    /// Stores `slot` under `id`. Returns the slots that must be failed: an earlier slot with the same id, and the
    /// oldest slot when the table is full.
    mutating func insert(_ slot: ReplySlot, id: String) -> [ReplySlot] {
        var displaced: [ReplySlot] = []
        if let previous = slots.removeValue(forKey: id) {
            displaced.append(previous.slot)
        }
        while slots.count >= capacity, let oldest = popOldest() {
            displaced.append(oldest)
        }
        slots[id] = (nextOrder, slot)
        order.append((nextOrder, id))
        nextOrder += 1
        compactIfNeeded()
        return displaced
    }

    /// Removes and returns the slot for `id`.
    mutating func take(_ id: String) -> ReplySlot? {
        slots.removeValue(forKey: id)?.slot
    }

    /// The slot for `id`, left in the table.
    func peek(_ id: String) -> ReplySlot? {
        slots[id]?.slot
    }

    /// Removes and returns every slot, oldest first.
    mutating func takeAll() -> [ReplySlot] {
        var all: [ReplySlot] = []
        all.reserveCapacity(slots.count)
        while let oldest = popOldest() { all.append(oldest) }
        slots = [:]
        order = []
        head = 0
        return all
    }

    private mutating func popOldest() -> ReplySlot? {
        while head < order.count {
            let entry = order[head]
            head += 1
            if let live = slots[entry.id], live.order == entry.order {
                slots[entry.id] = nil
                return live.slot
            }
        }
        return nil
    }

    private mutating func compactIfNeeded() {
        // Keep the order list proportional to the live entries (amortised: it at least halves each time).
        guard order.count > max(64, slots.count * 2) else { return }
        order = order[head...].filter { slots[$0.id]?.order == $0.order }
        head = 0
    }
}
