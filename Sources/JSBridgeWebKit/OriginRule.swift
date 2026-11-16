import Foundation

/// Which page origins may talk to a ``WebKitEndpoint``.
///
/// Rules are mandatory: the endpoint refuses to start without at least one. Every message is checked against them,
/// because the message handler is visible to every page the web view navigates to. Scheme and host compare
/// case-insensitively; a missing port means the scheme's default port.
///
/// Opaque origins (sandboxed frames, `about:blank`, `srcdoc` and `data:` documents) match only ``allowAll``.
public struct OriginRule: Sendable, Hashable, CustomStringConvertible {
    enum Kind: Sendable, Hashable {
        case exact(scheme: String, host: String, port: Int?)
        /// The host itself and every subdomain of it, as Android's `https://*.example.com` rules match.
        case subdomains(scheme: String, host: String, port: Int?)
        case allowAll
        case invalid(String)
    }

    let kind: Kind

    /// One origin, written as `window.location.origin` shows it: `scheme://host[:port]`, for example
    /// `https://app.example.com` or `http://localhost:8080`. A trailing `/` is accepted; a path is not.
    public static func exact(_ origin: String) -> OriginRule {
        guard let parts = OriginParts(parsing: origin, allowsWildcard: false) else {
            return OriginRule(kind: .invalid(origin))
        }
        return OriginRule(kind: .exact(scheme: parts.scheme, host: parts.host, port: parts.port))
    }

    /// A domain and all of its subdomains, written `https://*.example.com[:port]`. It matches
    /// `https://example.com`, `https://a.example.com` and `https://b.a.example.com`, like the subdomain rules of
    /// Android's `addWebMessageListener`.
    public static func subdomains(of origin: String) -> OriginRule {
        guard let parts = OriginParts(parsing: origin, allowsWildcard: true), parts.wildcard else {
            return OriginRule(kind: .invalid(origin))
        }
        return OriginRule(kind: .subdomains(scheme: parts.scheme, host: parts.host, port: parts.port))
    }

    /// Content served by a custom `WKURLSchemeHandler`, for example `.scheme("app", host: "local")` for
    /// `app://local/index.html`. Pass an empty host for `file://` content.
    public static func scheme(_ scheme: String, host: String) -> OriginRule {
        let scheme = scheme.lowercased()
        let host = host.lowercased()
        guard OriginParts.isValidScheme(scheme), host.isEmpty ? scheme == "file" : OriginParts.isValidHost(host)
        else { return OriginRule(kind: .invalid("\(scheme)://\(host)")) }
        return OriginRule(kind: .exact(scheme: scheme, host: host, port: nil))
    }

    /// Every origin, including opaque ones. Explicit and discouraged, like Android's `ALLOW_ALL_ORIGINS`.
    public static let allowAll = OriginRule(kind: .allowAll)

    public var description: String {
        switch kind {
        case .exact(let scheme, let host, let port): OriginParts.text(scheme: scheme, host: host, port: port)
        case .subdomains(let scheme, let host, let port):
            OriginParts.text(scheme: scheme, host: "*." + host, port: port)
        case .allowAll: "*"
        case .invalid(let text): "invalid(\(text))"
        }
    }

    var isValid: Bool {
        if case .invalid = kind { return false }
        return true
    }

    func matches(_ origin: PageOrigin) -> Bool {
        switch kind {
        case .allowAll:
            return true
        case .invalid:
            return false
        case .exact(let scheme, let host, let port):
            guard !origin.isOpaque, origin.scheme == scheme, origin.host == host else { return false }
            return Self.effectivePort(port, scheme: scheme) == Self.effectivePort(origin.port, scheme: scheme)
        case .subdomains(let scheme, let host, let port):
            guard !origin.isOpaque, origin.scheme == scheme,
                origin.host == host || origin.host.hasSuffix("." + host)
            else { return false }
            return Self.effectivePort(port, scheme: scheme) == Self.effectivePort(origin.port, scheme: scheme)
        }
    }

    static func effectivePort(_ port: Int?, scheme: String) -> Int? {
        if let port, port != 0 { return port }
        switch scheme {
        case "http", "ws": return 80
        case "https", "wss": return 443
        default: return nil
        }
    }
}

/// The origin of a document, read from `WKSecurityOrigin` or from a URL.
struct PageOrigin: Sendable, Hashable {
    /// Lower-cased scheme, empty for an opaque origin.
    let scheme: String
    /// Lower-cased host.
    let host: String
    /// `nil` or `0` for the scheme's default port.
    let port: Int?

    init(scheme: String, host: String, port: Int?) {
        self.scheme = scheme.lowercased()
        self.host = Self.unbracketed(host.lowercased())
        self.port = port == 0 ? nil : port
    }

    /// The origin of a URL (scheme, host and explicit port), or an opaque origin.
    init(url: URL?) {
        guard let url, let scheme = url.scheme else {
            self.init(scheme: "", host: "", port: nil)
            return
        }
        self.init(scheme: scheme, host: url.host(percentEncoded: false) ?? "", port: url.port)
    }

    /// An IPv6 literal without its brackets, so `[::1]` and `::1` compare equal.
    static func unbracketed(_ host: String) -> String {
        host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
    }

    /// No scheme, or no host for a scheme other than `file`.
    var isOpaque: Bool {
        scheme.isEmpty || (host.isEmpty && scheme != "file")
    }

    /// The text `window.location.origin` shows for this origin: `scheme://host[:port]`, the port only when it is
    /// not the scheme's default, and `null` for an opaque origin.
    var serialized: String {
        if isOpaque { return "null" }
        let port = port == OriginRule.effectivePort(nil, scheme: scheme) ? nil : port
        return OriginParts.text(scheme: scheme, host: host, port: port)
    }
}

private struct OriginParts {
    var scheme: String
    var host: String
    var port: Int?
    var wildcard: Bool

    init?(parsing text: String, allowsWildcard: Bool) {
        var rest = Substring(text.trimmingCharacters(in: .whitespaces).lowercased())
        if rest.hasSuffix("/") { rest.removeLast() }
        guard let separator = rest.range(of: "://") else { return nil }
        scheme = String(rest[..<separator.lowerBound])
        rest = rest[separator.upperBound...]
        guard Self.isValidScheme(scheme), !rest.contains("/"), !rest.contains("?"), !rest.contains("#"),
            !rest.contains("@")
        else { return nil }

        // An IPv6 literal keeps its brackets in the host, as `window.location.origin` shows it.
        var hostPart = rest
        port = nil
        if let colon = rest.lastIndex(of: ":"), !rest[colon...].contains("]") {
            hostPart = rest[..<colon]
            guard let value = Int(rest[rest.index(after: colon)...]), (1...65535).contains(value) else { return nil }
            port = value
        }
        wildcard = hostPart.hasPrefix("*.")
        if wildcard {
            guard allowsWildcard else { return nil }
            hostPart = hostPart.dropFirst(2)
        }
        host = PageOrigin.unbracketed(String(hostPart))
        if host.isEmpty {
            guard scheme == "file", !wildcard, port == nil else { return nil }
        } else {
            guard Self.isValidHost(host) else { return nil }
        }
    }

    static func isValidScheme(_ scheme: String) -> Bool {
        guard let first = scheme.unicodeScalars.first, first.isASCIILetter else { return false }
        return scheme.unicodeScalars.allSatisfy {
            $0.isASCIILetter || $0.isASCIIDigit || "+-.".unicodeScalars.contains($0)
        }
    }

    static func isValidHost(_ host: String) -> Bool {
        !host.isEmpty && !host.contains("*")
            && host.unicodeScalars.allSatisfy { !$0.properties.isWhitespace && $0 != "/" && $0 != "\\" }
    }

    static func text(scheme: String, host: String, port: Int?) -> String {
        let host = host.contains(":") ? "[\(host)]" : host
        return port.map { "\(scheme)://\(host):\($0)" } ?? "\(scheme)://\(host)"
    }
}

extension Unicode.Scalar {
    fileprivate var isASCIILetter: Bool { ("a"..."z").contains(self) || ("A"..."Z").contains(self) }
    fileprivate var isASCIIDigit: Bool { ("0"..."9").contains(self) }
}
