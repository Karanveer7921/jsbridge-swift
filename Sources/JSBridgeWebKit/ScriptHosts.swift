import Foundation
import WebKit

/// Where the endpoint registers its message handler. `WKUserContentController` in this version; a SwiftUI
/// `WebPage` exposes one through its configuration, so it needs no other conformance.
@MainActor
protocol ScriptMessageHost: AnyObject {
    func addReplyHandler(_ handler: any WKScriptMessageHandlerWithReply, name: String)
    func removeReplyHandler(name: String)
}

/// How the endpoint runs script in the page to deliver events.
///
/// `Frame` is an associated type because a SwiftUI `WebPage` targets frames with its own frame type, which cannot
/// be made from the `WKFrameInfo` of a script message. Such an evaluator returns `nil` from ``subframe(for:)`` and
/// delivers to the main frame only.
@MainActor
protocol ScriptEvaluator: AnyObject {
    associatedtype Frame

    /// The URL of the main frame's document.
    var currentURL: URL? { get }

    /// The frame to target for a subframe that sent a message, or `nil` if this evaluator cannot target it.
    func subframe(for info: WKFrameInfo) -> Frame?

    /// Whether two recorded frames are known to be the same frame. May answer `false` for the same frame when the
    /// frame type carries no identity; delivery then prunes the duplicate (see `JavaScriptText`).
    func isSameFrame(_ a: Frame, _ b: Frame) -> Bool

    /// Runs `body` as an async function with `arguments` in the page content world of `frame` (`nil`: the main
    /// frame). `completion` receives the function's result if it is a string, or the error.
    func callAsync(
        _ body: String,
        arguments: [String: String],
        in frame: Frame?,
        completion: @escaping @MainActor (Result<String?, any Error>) -> Void
    )

    /// Evaluates `script` in the page content world of `frame` (`nil`: the main frame).
    func evaluate(_ script: String, in frame: Frame?, completion: @escaping @MainActor (Error?) -> Void)
}

extension WKUserContentController: ScriptMessageHost {
    func addReplyHandler(_ handler: any WKScriptMessageHandlerWithReply, name: String) {
        addScriptMessageHandler(handler, contentWorld: .page, name: name)
    }

    func removeReplyHandler(name: String) {
        removeScriptMessageHandler(forName: name, contentWorld: .page)
    }
}

extension WKWebView: ScriptEvaluator {
    var currentURL: URL? { url }

    func subframe(for info: WKFrameInfo) -> WKFrameInfo? { info }

    func isSameFrame(_ a: WKFrameInfo, _ b: WKFrameInfo) -> Bool {
        // A frame info is a new object for every message and iOS 18 exposes no frame id, so only the recorded object
        // itself compares equal.
        a === b || a.isEqual(b)
    }

    func callAsync(
        _ body: String,
        arguments: [String: String],
        in frame: WKFrameInfo?,
        completion: @escaping @MainActor (Result<String?, any Error>) -> Void
    ) {
        callAsyncJavaScript(body, arguments: arguments, in: frame, in: .page) { result in
            completion(result.map { $0 as? String })
        }
    }

    func evaluate(_ script: String, in frame: WKFrameInfo?, completion: @escaping @MainActor (Error?) -> Void) {
        evaluateJavaScript(script, in: frame, in: .page) { result in
            if case .failure(let error) = result {
                completion(error)
            } else {
                completion(nil)
            }
        }
    }
}
