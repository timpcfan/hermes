import Foundation

/// A Hermes connection as a link: what a pairing QR code holds.
///
/// Scanning it on another device connects that device to the same Hermes:
/// - **v2 (backend-first, default):** the `hermes serve` backend URL, its sign-in mode, optional
///   username (for `.password`), optional session token (only when explicitly included for `.token`),
///   and optional profile name. Never contains an API server URL, `API_SERVER_KEY`, password or
///   session cookies.
/// - **v1 (legacy compatibility):** the API server URL and key, plus an optional Bot Mode backend.
///
/// The link is `https://hermesapp.dev/connect#…`, a universal link only the Hermes app opens (the
/// site's apple-app-site-association names it), with the details in the fragment, which a browser
/// never sends: on a phone without Hermes, Safari opens the site's page and secrets go nowhere.
/// A `hermesapp://connect?…` link, which codes from older builds hold and which still connects,
/// could be handed to any app that claims the scheme (security scan F10, F17).
public struct PairingLink: Equatable, Sendable {
    /// The scheme older pairing codes and the app's other links use; the App Store app opens it.
    public static let scheme = "hermesapp"
    /// The universal link pairing codes use.
    public static let universalHost = "hermesapp.dev"
    public static let universalPath = "/connect"
    /// Debug builds register their own scheme so they don't take links from the real app.
    public static let acceptedSchemes: Set<String> = [scheme, "hermesapp-dev"]

    /// Explicit parse errors for pairing links so invalid or newer codes fail loudly instead of silently.
    public enum ParseError: Error, LocalizedError, Equatable, Sendable {
        case notPairingLink
        case unsupportedVersion(String?)
        case missingBackend
        case invalidSignIn(String?)
        case missingGateway
        case missingAPIKey

        public var errorDescription: String? {
            switch self {
            case .notPairingLink:
                "That isn't a Hermes pairing code."
            case .unsupportedVersion:
                "This code needs a newer Hermes. Update the app, then scan again."
            case .missingBackend:
                "This pairing code is missing a valid backend address."
            case .invalidSignIn:
                "This pairing code has an unsupported sign-in method."
            case .missingGateway:
                "This pairing code is missing a valid gateway address."
            case .missingAPIKey:
                "This pairing code is missing its API key."
            }
        }
    }

    /// Format version: `2` for backend-only codes, `1` for legacy API-server codes.
    public var version: Int { isBackendOnly ? 2 : 1 }
    public var isBackendOnly: Bool { gateway == nil }

    public var name: String
    /// Legacy API server URL (`v=1` only; always `nil` on `v=2`).
    public var gateway: URL?
    /// Legacy API server key (`v=1` only; always `nil` on `v=2`).
    public var apiKey: String?
    /// The `hermes serve` backend (required on `v=2`, optional on `v=1`).
    public var backend: BackendLink?
    /// The backend's session token, only when explicitly included for `.token` sign-in.
    public var backendToken: String?
    /// Optional Hermes profile name (`v=2`; `nil` for the primary profile).
    public var profile: String?

    /// Creates a `v=2` backend-only pairing link (no gateway URL, API key, password or cookies).
    public init(
        name: String,
        backend: BackendLink,
        backendToken: String? = nil,
        profile: String? = nil
    ) {
        self.name = name
        self.gateway = nil
        self.apiKey = nil
        self.backend = BackendLink(
            url: backend.url,
            signIn: backend.signIn,
            username: backend.signIn == .password ? Self.nonEmpty(backend.username) : nil
        )
        self.backendToken = backend.signIn == .token ? Self.nonEmpty(backendToken) : nil
        self.profile = Self.normalizedProfile(profile)
    }

    /// Creates a `v=1` legacy pairing link carrying a gateway URL, API key and optional backend.
    public init(
        name: String,
        gateway: URL,
        apiKey: String,
        backend: BackendLink? = nil,
        backendToken: String? = nil,
        profile: String? = nil
    ) {
        self.name = name
        self.gateway = gateway
        self.apiKey = apiKey
        self.backend = backend.map {
            BackendLink(
                url: $0.url,
                signIn: $0.signIn,
                username: $0.signIn == .password ? Self.nonEmpty($0.username) : nil
            )
        }
        self.backendToken = backend?.signIn == .token ? Self.nonEmpty(backendToken) : nil
        self.profile = Self.normalizedProfile(profile)
    }

    /// The primary URL this code connects to: the backend URL first, falling back to the legacy gateway.
    public var primaryURL: URL? {
        backend?.url ?? gateway
    }

    public var url: URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = Self.universalHost
        components.path = Self.universalPath
        var items: [URLQueryItem] = []

        if let gateway, let apiKey {
            items = [
                URLQueryItem(name: "v", value: "1"),
                URLQueryItem(name: "name", value: name),
                URLQueryItem(name: "gateway", value: gateway.absoluteString),
                URLQueryItem(name: "key", value: apiKey),
            ]
            if let backend {
                items.append(URLQueryItem(name: "backend", value: backend.url.absoluteString))
                items.append(URLQueryItem(name: "signin", value: backend.signIn.rawValue))
                if backend.signIn == .password, let username = Self.nonEmpty(backend.username) {
                    items.append(URLQueryItem(name: "user", value: username))
                }
                if backend.signIn == .token, let backendToken = Self.nonEmpty(backendToken) {
                    items.append(URLQueryItem(name: "token", value: backendToken))
                }
            }
        } else if let backend {
            items = [
                URLQueryItem(name: "v", value: "2"),
                URLQueryItem(name: "name", value: name),
                URLQueryItem(name: "backend", value: backend.url.absoluteString),
                URLQueryItem(name: "signin", value: backend.signIn.rawValue),
            ]
            if backend.signIn == .password, let username = Self.nonEmpty(backend.username) {
                items.append(URLQueryItem(name: "user", value: username))
            }
            if backend.signIn == .token, let backendToken = Self.nonEmpty(backendToken) {
                items.append(URLQueryItem(name: "token", value: backendToken))
            }
            if let profile = Self.normalizedProfile(profile) {
                items.append(URLQueryItem(name: "profile", value: profile))
            }
        }

        // Only unreserved characters stay literal, so `&`, `=` and `+` in a value survive any parser.
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var details = URLComponents()
        details.percentEncodedQueryItems = items.map {
            URLQueryItem(name: $0.name, value: $0.value?.addingPercentEncoding(withAllowedCharacters: unreserved))
        }
        components.percentEncodedFragment = details.percentEncodedQuery
        return components.url!
    }

    /// True when `url` targets Hermes's pairing endpoint (`https://hermesapp.dev/connect` or
    /// `hermesapp://connect`), regardless of payload version or validity.
    public static func isConnectURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        if scheme == "https", url.host()?.lowercased() == Self.universalHost, url.path() == Self.universalPath {
            return true
        }
        if Self.acceptedSchemes.contains(scheme), url.host()?.lowercased() == "connect" {
            return true
        }
        return false
    }

    /// Parses a pairing link (`https://hermesapp.dev/connect#…` or legacy `hermesapp://connect?…`),
    /// throwing an explicit ``ParseError`` when a `v=2`, `v=1`, or newer link is invalid.
    public static func parse(_ url: URL) throws -> PairingLink {
        let scheme = url.scheme?.lowercased()
        let details: URLComponents
        if scheme == "https", url.host()?.lowercased() == Self.universalHost, url.path() == Self.universalPath {
            guard let fragment = url.fragment(percentEncoded: true), !fragment.isEmpty else {
                throw ParseError.notPairingLink
            }
            var parsed = URLComponents()
            parsed.percentEncodedQuery = fragment
            details = parsed
        } else if let scheme, Self.acceptedSchemes.contains(scheme), url.host()?.lowercased() == "connect" {
            guard let parsed = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                throw ParseError.notPairingLink
            }
            details = parsed
        } else {
            throw ParseError.notPairingLink
        }

        guard let items = details.queryItems, !items.isEmpty else {
            throw ParseError.notPairingLink
        }

        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value.flatMap(Self.nonEmpty)
        }

        let version = value("v")
        switch version {
        case "2":
            guard let backendURL = value("backend").flatMap(BackendLink.normalizedURL(from:)) else {
                throw ParseError.missingBackend
            }
            let rawSignIn = value("signin")
            guard let signIn = rawSignIn.flatMap(BackendLink.SignIn.init(rawValue:)) else {
                throw ParseError.invalidSignIn(rawSignIn)
            }
            let backend = BackendLink(
                url: backendURL,
                signIn: signIn,
                username: signIn == .password ? value("user") : nil
            )
            return PairingLink(
                name: value("name") ?? "Hermes",
                backend: backend,
                backendToken: signIn == .token ? value("token") : nil,
                profile: value("profile")
            )

        case "1":
            guard let gateway = value("gateway").flatMap(BotConfiguration.normalizedURL(from:)) else {
                throw ParseError.missingGateway
            }
            guard let apiKey = value("key") else {
                throw ParseError.missingAPIKey
            }
            var backend: BackendLink?
            if let backendURL = value("backend").flatMap(BackendLink.normalizedURL(from:)) {
                let signIn = value("signin").flatMap(BackendLink.SignIn.init(rawValue:)) ?? .password
                backend = BackendLink(url: backendURL, signIn: signIn, username: signIn == .password ? value("user") : nil)
            }
            return PairingLink(
                name: value("name") ?? "Hermes",
                gateway: gateway,
                apiKey: apiKey,
                backend: backend,
                backendToken: backend?.signIn == .token ? value("token") : nil,
                profile: value("profile")
            )

        default:
            throw ParseError.unsupportedVersion(version)
        }
    }

    /// A pairing link: the universal link with its details in the fragment, or an older code's
    /// `hermesapp://connect?…`. Returns `nil` when invalid; call ``parse(_:)`` for the specific error.
    public init?(url: URL) {
        guard let parsed = try? Self.parse(url) else { return nil }
        self = parsed
    }

    /// False when the primary address only works on the machine it was set up on
    /// (`127.0.0.1`, `localhost`, `::1`): another device scanning the code couldn't reach it.
    public var isReachableFromOtherDevices: Bool {
        if let gateway {
            return !Self.isLoopback(gateway)
        }
        if let backend {
            return !Self.isLoopback(backend.url)
        }
        return false
    }

    /// The link another device can use: on `v=1`, a Bot Mode backend on a local-only address is
    /// left out (the gateway still pairs; Bot Mode stays on this machine). On `v=2`, the link is
    /// returned as-is and ``isReachableFromOtherDevices`` decides whether it can be paired.
    public var forOtherDevices: PairingLink {
        guard let gateway, let apiKey, let backend, Self.isLoopback(backend.url) else { return self }
        return PairingLink(name: name, gateway: gateway, apiKey: apiKey, profile: profile)
    }

    public static func isLoopback(_ url: URL) -> Bool {
        let host = (url.host() ?? "").lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return host == "localhost" || host == "::1" || host.hasPrefix("127.")
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    private static func normalizedProfile(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
