import Foundation
import WebKit

/// The handler registered on the user content controller. It holds its endpoint weakly.
///
/// `WKUserContentController` retains its handlers strongly, and the controller lives as long as the web view's
/// configuration, so registering the endpoint itself would keep it (and everything it owns) alive as long as the
/// web view. Through this trampoline the endpoint is released as soon as its owner releases it.
@MainActor
final class WeakReplyHandler: NSObject, WKScriptMessageHandlerWithReply {
    weak var target: WebKitEndpoint?

    init(_ target: WebKitEndpoint) {
        self.target = target
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void
    ) {
        guard let target else {
            replyHandler(nil, "Bridge endpoint is gone")
            return
        }
        target.receive(message, replyHandler: replyHandler)
    }
}

/// The endpoint names registered per message host, so a second registration of a name throws a Swift error
/// instead of the Objective-C exception WebKit raises.
@MainActor
enum HandlerRegistry {
    private static let table = NSMapTable<AnyObject, NSMutableDictionary>.weakToStrongObjects()

    /// Registers `handler` under `name`. Returns `false` if a live endpoint already uses the name on this host. A
    /// handler whose endpoint was released without being disposed is replaced.
    static func register(_ handler: WeakReplyHandler, name: String, on host: any ScriptMessageHost) -> Bool {
        let names: NSMutableDictionary
        if let existing = table.object(forKey: host) {
            names = existing
        } else {
            names = NSMutableDictionary()
            table.setObject(names, forKey: host)
        }
        if let previous = names[name] as? WeakReplyHandler {
            guard previous.target == nil else { return false }
            host.removeReplyHandler(name: name)
        }
        host.addReplyHandler(handler, name: name)
        names[name] = handler
        return true
    }

    static func unregister(_ handler: WeakReplyHandler, name: String, on host: any ScriptMessageHost) {
        guard let names = table.object(forKey: host), names[name] as? WeakReplyHandler === handler else { return }
        host.removeReplyHandler(name: name)
        names.removeObject(forKey: name)
    }
}
