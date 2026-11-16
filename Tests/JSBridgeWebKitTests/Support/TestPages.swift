import Foundation
import WebKit

/// Serves test pages from memory for `app://<host>/<path>`, plus the real JS client bundle at
/// `app://<host>/webview-bridge.js` for every host.
///
/// Pages served this way get the origin `app://<host>`, so the origin rules of the endpoint are exercised exactly
/// as with an app's own scheme handler.
final class TestSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "app"

    /// Page source by `host/path`, for example `local/index.html`.
    @MainActor var pages: [String: String] = [:]

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url, let host = url.host() else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }
        let path = url.path().hasPrefix("/") ? String(url.path().dropFirst()) : url.path()
        let body: Data
        let mimeType: String
        if path == "webview-bridge.js" {
            body = TestPages.clientBundle
            mimeType = "text/javascript"
        } else if let page = pages["\(host)/\(path)"] {
            body = Data(page.utf8)
            mimeType = "text/html"
        } else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let response = URLResponse(
            url: url,
            mimeType: mimeType,
            expectedContentLength: body.count,
            textEncodingName: "utf-8"
        )
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(body)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {}
}

enum TestPages {
    /// The real JS client (`webview-bridge`, an IIFE with the global `WebViewBridge`).
    static let clientBundle: Data = {
        guard let url = Bundle.module.url(forResource: "webview-bridge", withExtension: "js", subdirectory: "Web"),
            let data = try? Data(contentsOf: url)
        else { fatalError("Web/webview-bridge.js is missing from the test bundle") }
        return data
    }()

    /// A page that loads the client and records what it receives. `extra` is appended as a script.
    static func clientPage(title: String = "test", extra: String = "") -> String {
        """
        <!doctype html>
        <html><head><meta charset="utf-8"><title>\(title)</title>
        <script src="webview-bridge.js"></script>
        <script>
        window.__events = [];
        window.__frameMessages = [];
        window.addEventListener('message', (e) => { window.__frameMessages.push(e.data); });
        </script>
        </head><body>
        <script>\(extra)</script>
        </body></html>
        """
    }

    /// A page that hosts one iframe; messages the frame posts collect in `window.__frameMessages`.
    static func framePage(src: String) -> String {
        clientPage(
            title: "frames",
            extra: """
                const frame = document.createElement('iframe');
                frame.src = \(JSONText.literal(src));
                window.__frameLoads = 0;
                frame.addEventListener('load', () => { window.__frameLoads += 1; });
                document.body.appendChild(frame);
                """)
    }

    /// The page inside the iframe: builds the bridge, calls `test.echo`, forwards events, and reports everything to
    /// its parent. Navigates itself when the parent posts `{ go: url }`.
    static let framedClientPage = """
        <!doctype html>
        <html><head><meta charset="utf-8"><title>frame</title>
        <script src="webview-bridge.js"></script>
        </head><body><script>
        const report = (m) => parent.postMessage(m, '*');
        window.addEventListener('message', (e) => { if (e.data && e.data.go) location.href = e.data.go; });
        (async () => {
          let initError = null;
          const bridge = await WebViewBridge.buildNativeBridge('NativeBridge', { onInitError: (e) => { initError = e.message; } });
          if (!bridge) { report({ kind: 'built', ok: false, error: initError }); return; }
          bridge.onEvent('ping', (p) => report({ kind: 'event', payload: p }));
          let echo;
          try { echo = await bridge.test.echo('from frame'); } catch (e) { echo = 'error: ' + e.message; }
          report({ kind: 'built', ok: true, echo });
        })();
        </script></body></html>
        """

    /// A page outside the bridge's origins that defines the receive callback itself and records every call.
    static func eavesdropperPage(callbackName: String = "__NativeBridge_ios_receive__") -> String {
        """
        <!doctype html>
        <html><head><meta charset="utf-8"><title>eavesdropper</title>
        <script>
        window.__stolen = [];
        window[\(JSONText.literal(callbackName))] = (m) => { window.__stolen.push(m); };
        window.addEventListener('message', (e) => { if (e.data === 'stolen?') {
          e.source.postMessage({ stolen: window.__stolen.length }, '*'); } });
        </script>
        </head><body>eavesdropper</body></html>
        """
    }
}

enum JSONText {
    /// A JSON (and JavaScript) string literal.
    static func literal(_ text: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed]) else {
            return "\"\""
        }
        return String(decoding: data, as: UTF8.self)
    }

    static func object(_ text: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }

    static func array(_ text: String) -> [Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [Any]
    }
}
