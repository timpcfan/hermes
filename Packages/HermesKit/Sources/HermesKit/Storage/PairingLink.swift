import Foundation

/// A Hermes connection as a link: what a pairing QR code holds.
///
/// Scanning it on another device connects that device to the same Hermes server (`v=2`):
/// the `hermes serve` backend URL, its sign-in mode, optional username (for `.password`), optional
/// session token (only when explicitly included for `.token`), and optional profile name. Never
/// contains a password or session cookies.
///
/// Older `v=1` codes (from the removed legacy API server) are rejected with
/// ``ParseError/legacyVersion`` so scanners and deep links can show an explicit upgrade guide.
///
/// The link is `https://hermesapp.dev/connect#…`, a universal link only the Hermes app opens (the
/// site's apple-app-site-association names it), with the details in the fragment, which a browser
/// never sends: on a phone without Hermes, Safari opens the site's page and secrets go nowhere.
public struct PairingLink: Equatable, Sendable {
    /// The scheme older pairing codes and the app's other links use; the App Store app opens it.
    public static let scheme = "hermesapp"
    /// The universal link pairing codes use.
    public static let universalHost = "hermesapp.dev"
    public static let universalPath = "/connect"
    /// Debug builds register their own scheme so they don't take links from the real app.
    public static let acceptedSchemes: Set<String> = [scheme, "hermesapp-dev"]

    /// Explicit parse errors for pairing links so invalid, legacy, or newer codes fail loudly.
    public enum ParseError: Error, LocalizedError, Equatable, Sendable {
        case notPairingLink
        case legacyVersion
        case unsupportedVersion(String?)
        case missingBackend
        case invalidSignIn(String?)

        public var errorDescription: String? {
            switch self {
            case .notPairingLink:
                "That isn't a Hermes pairing code."
            case .legacyVersion:
                "This pairing code is from an older version of Hermes that used the removed API server. Update Hermes on that computer, connect it to the Hermes backend, then generate a new pairing code."
            case .unsupportedVersion:
                "This code needs a newer Hermes. Update the app, then scan again."
            case .missingBackend:
                "This pairing code is missing a valid backend address."
            case .invalidSignIn:
                "This pairing code has an unsupported sign-in method."
            }
        }
    }

    /// Format version (`2`, backend-only).
    public var version: Int { 2 }

    public var name: String
    /// The `hermes serve` backend.
    public var backend: BackendLink
    /// The backend's session token, only when explicitly included for `.token` sign-in.
    public var backendToken: String?
    /// Optional Hermes profile name (`nil` for the primary profile).
    public var profile: String?

    /// Creates a `v=2` backend-only pairing link (no password or cookies).
    public init(
        name: String,
        backend: BackendLink,
        backendToken: String? = nil,
        profile: String? = nil
    ) {
        self.name = name
        self.backend = BackendLink(
            url: backend.url,
            signIn: backend.signIn,
            username: backend.signIn == .password ? Self.nonEmpty(backend.username) : nil
        )
        self.backendToken = backend.signIn == .token ? Self.nonEmpty(backendToken) : nil
        self.profile = Self.normalizedProfile(profile)
    }

    /// The server URL this code connects to.
    public var primaryURL: URL {
        backend.url
    }

    public var url: URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = Self.universalHost
        components.path = Self.universalPath
        var items: [URLQueryItem] = [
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

    /// Parses a pairing link (`https://hermesapp.dev/connect#…` or `hermesapp://connect?…`),
    /// throwing ``ParseError/legacyVersion`` for removed `v=1` codes and explicit errors for
    /// invalid or newer codes.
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
            throw ParseError.legacyVersion

        default:
            throw ParseError.unsupportedVersion(version)
        }
    }

    /// A pairing link. Returns `nil` when invalid or unsupported; call ``parse(_:)`` for the
    /// specific error (including ``ParseError/legacyVersion``).
    public init?(url: URL) {
        guard let parsed = try? Self.parse(url) else { return nil }
        self = parsed
    }

    /// False when the backend address only works on the machine it was set up on
    /// (`127.0.0.1`, `localhost`, `::1`): another device scanning the code couldn't reach it.
    public var isReachableFromOtherDevices: Bool {
        !Self.isLoopback(backend.url)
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
