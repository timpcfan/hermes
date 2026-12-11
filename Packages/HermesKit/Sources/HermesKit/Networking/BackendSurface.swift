import Foundation

/// Which web surface a Hermes backend serves at its root (`hermes_cli/web_server_surface.py`).
///
/// Only `webapp` (`ui_surface="webapp"`, serving `dist-webapp`) provides the official Web App.
/// `/api/status` does not report `ui_surface`, so the client probes `GET /` once per connection
/// and caches the result.
public enum BackendSurface: Sendable, Equatable, Hashable {
    /// The official Hermes Web App SPA is mounted on this backend.
    case webapp
    /// A headless `hermes serve` (or token-injecting legacy surface) with no official Web App.
    case headless
    /// Could not determine the surface (unreachable, access gateway intercepted, or unexpected).
    case unknown
}

/// Why the official Web App cannot be opened in-app and must fall back to copyable guidance.
public enum ServerWebUnavailableReason: Sendable, Equatable, Hashable {
    /// Backend is `hermes serve` headless (no SPA mounted).
    case headless
    /// Backend is gated with `session_token_auth` only (no browser cookie login; Web App refuses to send token header).
    case sessionTokenGated
    /// An access gateway in front uses a service token (`CF-Access-Client-Id` / secret), which WKWebView cannot attach to page fetches or WebSockets.
    case serviceTokenAccess
    /// iOS/iPadOS cannot reach a server's loopback address (`127.0.0.1`, `localhost`, `::1`).
    case iosLoopback
    /// Surface is `.webapp` but the app holds no usable session credential yet.
    case signInRequired
    /// Surface probe did not get a conclusive answer from Hermes.
    case unknownSurface
}

/// How the app opens the official Web App for a backend (`AGENT-DESIGN.md` §7.2).
public enum ServerWebAccessPlan: Sendable, Equatable {
    /// Tier A1: gated backend with session cookies injected into `WKHTTPCookieStore` before load.
    case gatedCookies
    /// Tier A2: ungated loopback Webapp with session token written to `sessionStorage` at document start.
    case loopbackSessionToken(String)
    /// Tier C: in-app Web App is unavailable; show plain guidance and a copyable command.
    case unavailable(ServerWebUnavailableReason)
}

/// A deep-link destination inside the official Hermes Web App (React Router `HashRouter`).
public struct ServerWebDestination: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let path: String
    public let query: [String: String]

    public init(title: String, path: String, query: [String: String] = [:]) {
        self.title = title
        self.path = path
        self.query = query
        let sorted = query.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
        self.id = sorted.isEmpty ? path : "\(path)?\(sorted)"
    }

    public static var home: ServerWebDestination {
        ServerWebDestination(title: String(localized: "Hermes Web"), path: "/settings")
    }

    public static func providers(profile: String? = nil) -> ServerWebDestination {
        if let profile, !profile.isEmpty {
            return ServerWebDestination(
                title: String(localized: "AI Providers & Keys"),
                path: "/settings",
                query: ["agentProfile": profile, "panel": "settings", "tab": "agent:providers"]
            )
        }
        return ServerWebDestination(
            title: String(localized: "AI Providers & Keys"),
            path: "/settings",
            query: ["tab": "providers"]
        )
    }

    public static func messaging(profile: String? = nil) -> ServerWebDestination {
        if let profile, !profile.isEmpty {
            return ServerWebDestination(
                title: String(localized: "Chat Apps"),
                path: "/settings",
                query: ["agentProfile": profile, "panel": "settings", "tab": "agent:messaging"]
            )
        }
        return ServerWebDestination(
            title: String(localized: "Chat Apps"),
            path: "/messaging"
        )
    }

    public static func safety(profile: String? = nil) -> ServerWebDestination {
        if let profile, !profile.isEmpty {
            return ServerWebDestination(
                title: String(localized: "Safety, Workspace & Limits"),
                path: "/settings",
                query: ["agentProfile": profile, "panel": "settings", "tab": "config:safety"]
            )
        }
        return ServerWebDestination(
            title: String(localized: "Safety, Workspace & Limits"),
            path: "/settings",
            query: ["tab": "config:safety"]
        )
    }

    public static func workspace(profile: String? = nil) -> ServerWebDestination {
        settings(tab: "config:workspace", agentProfile: profile, title: String(localized: "Workspace"))
    }

    public static func limits(profile: String? = nil) -> ServerWebDestination {
        settings(tab: "agent:limits", agentProfile: profile, title: String(localized: "Runtime Limits"))
    }

    public static var modelFallbacks: ServerWebDestination {
        ServerWebDestination(
            title: String(localized: "Model Fallbacks"),
            path: "/settings",
            query: ["tab": "config:model", "page": "fallbacks"]
        )
    }

    public static func settings(
        tab: String,
        page: String? = nil,
        agentProfile: String? = nil,
        full: Bool = false,
        title: String = "Server Settings",
        connection: String? = nil
    ) -> ServerWebDestination {
        var query: [String: String] = ["tab": tab]
        if let page, !page.isEmpty { query["page"] = page }
        if let agentProfile, !agentProfile.isEmpty {
            query["agentProfile"] = agentProfile
            query["panel"] = "settings"
            if full { query["full"] = "1" }
        }
        if let connection, !connection.isEmpty {
            query["connection"] = connection
        }
        return ServerWebDestination(title: title, path: "/settings", query: query)
    }

    public static func capabilities(
        tab: String,
        agentProfile: String? = nil,
        title: String = "Capabilities"
    ) -> ServerWebDestination {
        var query: [String: String] = ["tab": tab]
        if let agentProfile, !agentProfile.isEmpty { query["agentProfile"] = agentProfile }
        return ServerWebDestination(title: title, path: "/capabilities", query: query)
    }
}

/// Tier-C fallback copy and command shown when the official Web App cannot open in-app.
/// Never carries a dead 404 link.
public struct ServerWebFallback: Sendable, Equatable {
    public let reason: ServerWebUnavailableReason
    public let title: String
    public let message: String
    public let command: String?
    public let canRetry: Bool

    public init(
        reason: ServerWebUnavailableReason,
        title: String,
        message: String,
        command: String?,
        canRetry: Bool
    ) {
        self.reason = reason
        self.title = title
        self.message = message
        self.command = command
        self.canRetry = canRetry
    }

    public static func make(
        for reason: ServerWebUnavailableReason,
        serverName: String,
        baseURL: URL? = nil
    ) -> ServerWebFallback {
        let name = serverName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (baseURL?.host() ?? String(localized: "this server"))
            : serverName
        switch reason {
        case .headless:
            return ServerWebFallback(
                reason: .headless,
                title: String(localized: "Hermes Web isn't running on \(name)"),
                message: String(localized: "This server is running headless (`hermes serve`), which does not serve the web app. Run the Hermes web app on the server or edit its config directly."),
                command: "hermes webapp",
                canRetry: true
            )
        case .sessionTokenGated:
            return ServerWebFallback(
                reason: .sessionTokenGated,
                title: String(localized: "Hermes Web needs interactive sign-in"),
                message: String(localized: "\(name) only accepts a session token, which the web app cannot sign in with in a browser. Enable password sign-in (`basic`) or edit settings on the server."),
                command: "hermes config edit",
                canRetry: true
            )
        case .serviceTokenAccess:
            return ServerWebFallback(
                reason: .serviceTokenAccess,
                title: String(localized: "Service token access can't open Hermes Web here"),
                message: String(localized: "\(name) sits behind an access gateway using a service token. Switch Access to Browser sign-in to open Hermes Web in the app, or edit settings on the server."),
                command: "hermes webapp",
                canRetry: false
            )
        case .iosLoopback:
            return ServerWebFallback(
                reason: .iosLoopback,
                title: String(localized: "Open Hermes Web on the server itself"),
                message: String(localized: "\(name) uses a loopback address (`127.0.0.1`), which this device can't reach directly. Run Hermes Web on the computer hosting Hermes."),
                command: "hermes webapp",
                canRetry: false
            )
        case .signInRequired:
            return ServerWebFallback(
                reason: .signInRequired,
                title: String(localized: "Sign in to \(name) first"),
                message: String(localized: "Hermes Web is available on \(name), but this app doesn't have an active sign-in session yet. Sign in under Server Settings, or launch Hermes Web on the server."),
                command: "hermes webapp",
                canRetry: true
            )
        case .unknownSurface:
            return ServerWebFallback(
                reason: .unknownSurface,
                title: String(localized: "Couldn't reach Hermes Web on \(name)"),
                message: String(localized: "Check that \(name) is online and serving Hermes Web, or change server settings directly on the host."),
                command: "hermes webapp",
                canRetry: true
            )
        }
    }
}

/// Builds a HashRouter deep-link URL for the official Hermes Web App.
///
/// Format: `{base}/#<path>[?<sorted-query>]`
public func webappURL(base: URL, path: String, query: [String: String] = [:]) -> URL {
    BackendSurface.webappURL(base: base, path: path, query: query)
}

extension BackendSurface {
    /// The root URL probed by `detectSurface()` (`GET /` with trailing slash so reverse-proxy
    /// subpaths like `/hermes` don't burn the probe on a trailing-slash redirect).
    public static func probeURL(for baseURL: URL) -> URL {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return baseURL
        }
        components.query = nil
        components.fragment = nil
        if components.path.isEmpty {
            components.path = "/"
        } else if !components.path.hasSuffix("/") {
            components.path += "/"
        }
        return components.url ?? baseURL
    }

    /// Classifies an unauthenticated `GET /` (`Accept: text/html`) response from a Hermes backend.
    ///
    /// - `3xx` redirecting on the same origin to `/login` (or `/<prefix>/login`) -> `.webapp`
    /// - `404` (headless `hermes serve` JSON or unbuilt Webapp page) -> `.headless`
    /// - `200` containing `window.__HERMES_SESSION_TOKEN__` -> `.headless`
    /// - `200` with `window.__HERMES_UI_SURFACE__ = "webapp"` (ungated loopback Webapp) -> `.webapp`
    /// - Everything else (external access-gateway redirect, 5xx, non-Hermes) -> `.unknown`
    public static func classify(
        statusCode: Int,
        headers: [AnyHashable: Any],
        body: Data,
        finalURL: URL? = nil,
        baseURL: URL
    ) -> BackendSurface {
        if (300..<400).contains(statusCode) {
            if let location = headerValue("Location", in: headers),
               let resolved = URL(string: location, relativeTo: baseURL)?.absoluteURL,
               SameOriginRedirects.allows(from: baseURL, to: resolved),
               isWebappLoginPath(resolved.path) {
                return .webapp
            }
            return .unknown
        }

        if statusCode == 404 {
            return .headless
        }

        if statusCode == 200 {
            let html = String(decoding: body, as: UTF8.self)
            if html.contains("window.__HERMES_SESSION_TOKEN__") {
                return .headless
            }
            if let finalURL,
               SameOriginRedirects.allows(from: baseURL, to: finalURL),
               isWebappLoginPath(finalURL.path) {
                return .webapp
            }
            if hasWebappSurfaceBootstrap(inHTML: html) {
                return .webapp
            }
            return .unknown
        }

        return .unknown
    }

    /// Decides whether to open the official Web App via cookies (A1), loopback `sessionStorage`
    /// (A2), or fall back to Tier-C guidance.
    public static func accessPlan(
        surface: BackendSurface,
        baseURL: URL,
        credential: BackendCredential?,
        access: GatewayAccess?,
        authRequired: Bool?,
        isIOS: Bool
    ) -> ServerWebAccessPlan {
        if isIOS, BackendClient.isLoopbackURL(baseURL) {
            return .unavailable(.iosLoopback)
        }
        if access?.method == .serviceToken {
            return .unavailable(.serviceTokenAccess)
        }
        switch surface {
        case .headless:
            return .unavailable(.headless)
        case .unknown:
            return .unavailable(.unknownSurface)
        case .webapp:
            switch credential {
            case .cookies(let jar) where !jar.isEmpty:
                return .gatedCookies
            case .sessionToken(let token) where !token.isEmpty:
                if authRequired == true {
                    return .unavailable(.sessionTokenGated)
                }
                if BackendClient.isLoopbackURL(baseURL) {
                    return .loopbackSessionToken(token)
                }
                return .unavailable(.sessionTokenGated)
            case .cookies, .sessionToken, nil:
                return .unavailable(.signInRequired)
            }
        }
    }

    /// Reconstructs `HTTPCookie` instances for `WKHTTPCookieStore` injection from stored
    /// `BackendCredential.cookies` (and optional `GatewayAccess.browserSignIn` access cookies).
    ///
    /// Cookie prefix rules (`hermes_cli/dashboard_auth/cookies.py:58-79`):
    /// - `__Host-` -> `Path=/`, `Secure=true`, Host-Only (no leading dot on `Domain`)
    /// - `__Secure-` -> `Path=<normalized baseURL subpath>`, `Secure=true`, Host-Only
    /// - no prefix -> `Path=/`, `Secure=(baseURL.scheme == "https")`, Host-Only
    /// All cookies are `HttpOnly=true`, `SameSite=Lax`, session-scoped (no premature expiry).
    public static func webappCookies(
        from sessionCookies: [String: String],
        for baseURL: URL,
        accessCookies: [String: String] = [:]
    ) -> [HTTPCookie] {
        // Merge access cookies first so Hermes session cookies always take precedence if names ever collide.
        var combined = accessCookies
        for (name, value) in sessionCookies {
            combined[name] = value
        }
        return combined.keys.sorted().compactMap { name in
            guard let value = combined[name], !name.isEmpty, !value.isEmpty else { return nil }
            return webappCookie(name: name, value: value, for: baseURL)
        }
    }

    /// Constructs a single host-only `HTTPCookie` adapting `Path` and `Secure` from `name`'s prefix.
    public static func webappCookie(name: String, value: String, for baseURL: URL) -> HTTPCookie? {
        guard !name.isEmpty, !value.isEmpty,
              let host = baseURL.host()?.lowercased(), !host.isEmpty
        else { return nil }

        // Strip any accidental leading dot to guarantee a Host-Only cookie (`__Host-` forbids Domain).
        let hostOnlyDomain = host.hasPrefix(".") ? String(host.dropFirst()) : host
        guard !hostOnlyDomain.isEmpty else { return nil }

        let path: String
        let isSecure: Bool
        if name.hasPrefix("__Host-") {
            path = "/"
            isSecure = true
        } else if name.hasPrefix("__Secure-") {
            path = normalizedSubpath(of: baseURL)
            isSecure = true
        } else {
            // Bare name over HTTP (or non-prefixed access cookie): default Path=/ prevents
            // RFC 6265 longer-path shadowing when the server refreshes cookies with Path=/.
            path = "/"
            isSecure = baseURL.scheme?.lowercased() == "https"
        }

        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: name,
            .value: value,
            .domain: hostOnlyDomain,
            .path: path,
            .sameSitePolicy: HTTPCookieStringPolicy.sameSiteLax,
            HTTPCookiePropertyKey("HttpOnly"): "TRUE",
        ]
        // CFNetwork treats any value for `.secure` as true, so include it only when secure.
        if isSecure {
            properties[.secure] = "TRUE"
        }
        return HTTPCookie(properties: properties)
    }

    /// Normalized cookie `Path` for `__Secure-` cookies behind a reverse-proxy prefix:
    /// `"/"` for root, or `"/hermes"` (no trailing slash) for a subpath.
    public static func normalizedSubpath(of baseURL: URL) -> String {
        var path = baseURL.path
        while path.hasSuffix("/") { path.removeLast() }
        if path.isEmpty { return "/" }
        return path.hasPrefix("/") ? path : "/" + path
    }

    /// Normalized Web App `basePath` used by `apps/desktop/src/lib/browser-launch-session.ts`:
    /// `""` at root, or `"/hermes"` (no trailing slash) behind a subpath.
    public static func normalizedBasePath(of baseURL: URL) -> String {
        var path = baseURL.path
        while path.hasSuffix("/") { path.removeLast() }
        if path.isEmpty { return "" }
        return path.hasPrefix("/") ? path : "/" + path
    }

    /// RFC 6454 origin string (`scheme://host[:port]`) matching `window.location.origin`.
    public static func originString(for baseURL: URL) -> String? {
        guard let scheme = baseURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let rawHost = baseURL.host()?.lowercased(), !rawHost.isEmpty
        else { return nil }
        let host = rawHost.contains(":") && !rawHost.hasPrefix("[") ? "[\(rawHost)]" : rawHost
        let defaultPort = scheme == "https" ? 443 : 80
        if let port = baseURL.port, port != defaultPort {
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }

    /// The `sessionStorage` key read by the official Web App in loopback mode
    /// (`apps/desktop/src/lib/browser-launch-session.ts:14-16`).
    public static func loopbackSessionStorageKey(for baseURL: URL) -> String? {
        guard let origin = originString(for: baseURL) else { return nil }
        let basePath = normalizedBasePath(of: baseURL)
        guard let encoded = jsonString([origin, basePath]) else { return nil }
        return "hermes.webapp.session.v1:\(encoded)"
    }

    /// JavaScript injected at `.atDocumentStart` (main frame only) to populate `sessionStorage`
    /// for loopback Webapp sessions. Strictly verifies `window.location.origin` before writing so
    /// the token can never leak to another origin.
    public static func loopbackSessionScript(baseURL: URL, token: String) -> String? {
        guard !token.isEmpty,
              let origin = originString(for: baseURL),
              let key = loopbackSessionStorageKey(for: baseURL),
              let originJS = jsonString(origin),
              let keyJS = jsonString(key),
              let tokenJS = jsonString(token)
        else { return nil }
        return """
        (() => {
          try {
            if (window.location.origin === \(originJS)) {
              window.sessionStorage.setItem(\(keyJS), \(tokenJS));
            }
          } catch (_) {}
        })();
        """
    }

    /// Builds a HashRouter deep-link URL for the official Web App:
    /// `{base}/#<routePath>[?<sortedQuery>]`.
    public static func webappURL(base: URL, path: String, query: [String: String] = [:]) -> URL {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            return base
        }
        components.query = nil
        components.fragment = nil

        var basePath = components.path
        while basePath.hasSuffix("/") { basePath.removeLast() }
        components.path = basePath + "/"

        var trimmedRoute = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedRoute.hasPrefix("#") { trimmedRoute.removeFirst() }
        if !trimmedRoute.hasPrefix("/") { trimmedRoute = "/" + trimmedRoute }

        var routeComponents = URLComponents()
        routeComponents.path = trimmedRoute
        let encodedPath = routeComponents.percentEncodedPath

        if query.isEmpty {
            components.percentEncodedFragment = encodedPath
        } else {
            var queryComponents = URLComponents()
            queryComponents.queryItems = query.keys.sorted().map { URLQueryItem(name: $0, value: query[$0]) }
            let encodedQuery = queryComponents.percentEncodedQuery ?? ""
            components.percentEncodedFragment = encodedQuery.isEmpty ? encodedPath : "\(encodedPath)?\(encodedQuery)"
        }
        return components.url ?? base
    }

    /// Builds the `/webapp/launch#ticket=<ticket>` URL for one-time ticket launch (A2 alternate).
    public static func webappLaunchURL(base: URL, ticket: String) -> URL {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            return base
        }
        components.query = nil
        components.fragment = nil
        var basePath = components.path
        while basePath.hasSuffix("/") { basePath.removeLast() }
        components.path = basePath + "/webapp/launch"
        var ticketQuery = URLComponents()
        ticketQuery.queryItems = [URLQueryItem(name: "ticket", value: ticket)]
        components.percentEncodedFragment = ticketQuery.percentEncodedQuery ?? "ticket=\(ticket)"
        return components.url ?? base
    }

    /// Whether two URLs share exact scheme, host and effective port (RFC 6454 origin match).
    public static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        guard let oa = originString(for: a), let ob = originString(for: b) else { return false }
        return oa == ob
    }

    // MARK: - Helpers

    private static func isWebappLoginPath(_ path: String) -> Bool {
        var normalized = path
        while normalized.count > 1 && normalized.hasSuffix("/") { normalized.removeLast() }
        return normalized == "/login" || normalized.hasSuffix("/login")
            || normalized == "/webapp/launch" || normalized.hasSuffix("/webapp/launch")
    }

    private static func hasWebappSurfaceBootstrap(inHTML html: String) -> Bool {
        html.range(of: #"window\.__HERMES_UI_SURFACE__\s*=\s*["']webapp["']"#, options: .regularExpression) != nil
    }

    private static func headerValue(_ name: String, in headers: [AnyHashable: Any]) -> String? {
        let target = name.lowercased()
        for (key, value) in headers {
            if let keyString = key as? String, keyString.lowercased() == target {
                return value as? String
            }
        }
        return nil
    }

    private static func jsonString<T: Encodable>(_ value: T) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(value) else { return nil }
        return String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }
}

/// Stops HTTP redirects during a surface probe so `GET /` returning `302 -> /login` is classified
/// directly instead of being followed by `SameOriginRedirects`, while keeping client-certificate
/// and debug-trust handling intact.
final class SurfaceProbeDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    static let shared = SurfaceProbeDelegate()

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let (disposition, credential) = SameOriginRedirects.answer(challenge, for: task)
        completionHandler(disposition, credential)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        didFinishCollecting metrics: URLSessionTaskMetrics
    ) {
        SameOriginRedirects.noteAnswers(metrics)
    }
}
