import Foundation

/// JavaScript source fragments the endpoint generates. Both functions must match the JS client exactly.
enum JavaScriptText {
    /// The name of the global function the JS client installs for native-to-page messages:
    /// `__<sanitized name>_ios_receive__`.
    static func receiveCallbackName(forEndpointName name: String) -> String {
        "__\(sanitizeIdentifier(name))_ios_receive__"
    }

    /// The JS client's `name.replace(/[^a-zA-Z0-9_$]/g, ch => "_" + ch.charCodeAt(0).toString(16) + "_")`: works on
    /// UTF-16 code units, keeps `$`, writes lower-case hex without padding.
    static func sanitizeIdentifier(_ name: String) -> String {
        var out = ""
        for unit in name.utf16 {
            switch unit {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x5F, 0x24:
                out.unicodeScalars.append(Unicode.Scalar(UInt8(unit)))
            default:
                out += "_" + String(unit, radix: 16) + "_"
            }
        }
        return out
    }

    /// A double-quoted JavaScript string literal that evaluates to `text`.
    ///
    /// JSON string encoding is a valid JS string literal. U+2028 and U+2029 are escaped as well for older parsers,
    /// and `JSONSerialization` writes `/` as `\/`, so the literal never contains `</script>`.
    static func stringLiteral(_ text: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed]) else {
            return "\"\""
        }
        return String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    /// The body run by `callAsyncJavaScript` to deliver one message. Its arguments are `cb` (callback name), `msg`
    /// (the message string), `origin` (the origin the target document had when it connected) and `seq` (the
    /// message's sequence number, as text).
    ///
    /// * The origin check runs in the target document, so a frame that navigated elsewhere receives nothing; page
    ///   script cannot override `window.location`.
    /// * A frame is targeted by id, and one frame can be recorded twice (it connected again with a new document, and
    ///   WebKit gives no frame identity to compare). A per-document marker keyed by the callback name records the
    ///   last sequence number delivered, so each document gets each message once; the body then returns
    ///   ``duplicateResult`` and the endpoint drops that target.
    /// * Errors thrown by the callback stay in the page, so a failed call always means WebKit could not run the script.
    static let deliveryFunctionBody = """
        if (window.location.origin !== origin) return null; \
        const key = Symbol.for('in.karanxdev.jsbridge.delivered:' + cb); \
        const n = Number(seq); \
        if (window[key] >= n) return 'duplicate'; \
        const f = window[cb]; \
        if (typeof f !== 'function') return null; \
        window[key] = n; \
        try { f(msg); } catch (e) {} \
        return null;
        """

    /// What ``deliveryFunctionBody`` returns when the document already received the message.
    static let duplicateResult = "duplicate"

    /// The same delivery as a self-contained script for `evaluateJavaScript`, with every value passed as a literal.
    static func deliveryScript(callbackName: String, message: String, origin: String, sequence: UInt64) -> String {
        "(function(){if(window.location.origin!==\(stringLiteral(origin)))return;"
            + "var k=Symbol.for(\(stringLiteral("in.karanxdev.jsbridge.delivered:" + callbackName)));"
            + "if(window[k]>=\(sequence))return;"
            + "var f=window[\(stringLiteral(callbackName))];"
            + "if(typeof f!=='function')return;"
            + "window[k]=\(sequence);"
            + "try{f(\(stringLiteral(message)));}catch(e){}})();"
    }
}
