import Foundation
import Synchronization
import WebKit

/// Numbers every delivered message, process-wide, so the per-document delivery marker only ever grows.
private let deliverySequence = Atomic<UInt64>(0)

/// Delivers native-to-page messages to the documents that connected, through one ``ScriptEvaluator``.
@MainActor
protocol EventDelivery: AnyObject {
    /// Whether `webView` is the web view this delivery is attached to.
    func isAttached(to webView: WKWebView?) -> Bool
    /// Remembers the sender of a message until the message is classified. Returns a token for
    /// ``resolveCandidate(_:connected:)``.
    func addCandidate(frame: WKFrameInfo, origin: String) -> UInt64
    /// Forgets a candidate; with `connected`, its frame becomes an event target.
    func resolveCandidate(_ token: UInt64, connected: Bool)
    /// Sends `message` to every target.
    func deliver(_ message: String, callbackName: String, rules: [OriginRule])
    /// Forgets every target and candidate.
    func forgetTargets()
    var targetCount: Int { get }
}

/// The frames that connected (sent a valid `init`), most recent last, at most ``maximumTargets``.
///
/// The main frame is recorded without its frame info: a cross-site navigation gives the main frame a new frame
/// id, and targeting `nil` always reaches the current main frame. Each target keeps the origin its document had
/// when it connected, and the delivery script checks it in the page, because a frame targeted by id runs the
/// script in whatever document it shows now.
@MainActor
final class FrameDelivery<Evaluator: ScriptEvaluator>: EventDelivery {
    struct Target {
        /// `nil`: the main frame.
        var frame: Evaluator.Frame?
        var origin: String
    }

    static var maximumTargets: Int { 16 }

    private weak var evaluator: Evaluator?
    private weak var webView: WKWebView?
    private var targets: [Target] = []
    private var candidates: [UInt64: Target] = [:]
    private var nextToken: UInt64 = 0

    init(evaluator: Evaluator, webView: WKWebView?) {
        self.evaluator = evaluator
        self.webView = webView
    }

    var targetCount: Int { targets.count }

    func isAttached(to webView: WKWebView?) -> Bool {
        guard let webView, let attached = self.webView else { return false }
        return webView === attached
    }

    func addCandidate(frame: WKFrameInfo, origin: String) -> UInt64 {
        let token = nextToken
        nextToken += 1
        if frame.isMainFrame {
            candidates[token] = Target(frame: nil, origin: origin)
        } else if let subframe = evaluator?.subframe(for: frame) {
            candidates[token] = Target(frame: subframe, origin: origin)
        }
        return token
    }

    func resolveCandidate(_ token: UInt64, connected: Bool) {
        guard let candidate = candidates.removeValue(forKey: token), connected else { return }
        targets.removeAll { isSame($0.frame, candidate.frame) }
        targets.append(candidate)
        if targets.count > Self.maximumTargets {
            targets.removeFirst(targets.count - Self.maximumTargets)
        }
    }

    func forgetTargets() {
        targets = []
        candidates = [:]
    }

    func deliver(_ message: String, callbackName: String, rules: [OriginRule]) {
        guard let evaluator else {
            logger.debug("Event dropped: the web view is gone")
            return
        }
        var deliveries = targets
        if deliveries.isEmpty {
            // No document has connected yet: the main frame, if its URL passes the origin rules.
            let origin = PageOrigin(url: evaluator.currentURL)
            guard rules.contains(where: { $0.matches(origin) }) else {
                logger.debug("Event dropped: no document has connected and the page origin is not allowed")
                return
            }
            deliveries = [Target(frame: nil, origin: origin.serialized)]
        }
        let sequence = deliverySequence.add(1, ordering: .relaxed).newValue
        for target in deliveries {
            let arguments = ["cb": callbackName, "msg": message, "origin": target.origin, "seq": String(sequence)]
            evaluator.callAsync(JavaScriptText.deliveryFunctionBody, arguments: arguments, in: target.frame) {
                [weak self] result in
                guard let self else { return }
                switch result {
                case .success(JavaScriptText.duplicateResult?):
                    // Another target is the same frame and already delivered: this one is redundant.
                    self.drop(target)
                case .success:
                    break
                case .failure(let error) where Self.isMissingFrame(error):
                    self.drop(target)
                case .failure:
                    // Not a missing frame: try once more as a plain script with literals.
                    let script = JavaScriptText.deliveryScript(
                        callbackName: callbackName,
                        message: message,
                        origin: target.origin,
                        sequence: sequence
                    )
                    self.evaluator?.evaluate(script, in: target.frame) { [weak self] error in
                        if let error, Self.isMissingFrame(error) { self?.drop(target) }
                    }
                }
            }
        }
    }

    /// Removes one recorded subframe target (the first with the same frame and origin). The main frame always
    /// exists and is recorded once.
    private func drop(_ target: Target) {
        guard target.frame != nil,
            let index = targets.firstIndex(where: { $0.origin == target.origin && isSame($0.frame, target.frame) })
        else { return }
        targets.remove(at: index)
    }

    private func isSame(_ a: Evaluator.Frame?, _ b: Evaluator.Frame?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case (let a?, let b?): evaluator?.isSameFrame(a, b) ?? false
        default: false
        }
    }

    static func isMissingFrame(_ error: any Error) -> Bool {
        let error = error as NSError
        return error.domain == WKError.errorDomain && error.code == WKError.Code.javaScriptInvalidFrameTarget.rawValue
    }
}
