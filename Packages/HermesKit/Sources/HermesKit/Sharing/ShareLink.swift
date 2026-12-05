import Foundation

/// `<scheme>://share?inbox=<uuid>`: the link the share extension opens the app with after it has
/// put a share in the App Group's inbox (`docs/share.md` §2). The extension builds it; the app
/// reads it.
///
/// It names an inbox and nothing else: no gateway, profile, chat, file name or note. Any app or
/// page can send it, so opening it only looks at what the extension left in the App Group, and
/// never sends, answers or starts anything.
public struct ShareLink: Equatable, Sendable {
    public var inbox: String

    public init(inbox: String) {
        self.inbox = inbox
    }

    /// The link in the scheme this build answers.
    public func url(scheme: String) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "share"
        // Encoded by hand: `URLQueryItem` leaves `&`, `=` and `+` in a value as they are, and the
        // inbox id is read back from a manifest the extension wrote, so only unreserved characters
        // go unencoded.
        let encoded = inbox.addingPercentEncoding(withAllowedCharacters: Self.valueCharacters) ?? ""
        components.percentEncodedQuery = "inbox=\(encoded)"
        // Every part is valid by construction, so the components always make a URL.
        return components.url!
    }

    /// Reads a link in one of `acceptedSchemes` (the app passes `PairingLink.acceptedSchemes`).
    /// Anything else, or a link without an inbox id, is nil; items it doesn't know are ignored.
    public init?(url: URL, acceptedSchemes: Set<String>) {
        guard let scheme = url.scheme?.lowercased(), acceptedSchemes.contains(scheme),
              url.host()?.lowercased() == "share",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let inbox = items.first(where: { $0.name == "inbox" })?.value, Self.isInboxID(inbox)
        else { return nil }
        self.init(inbox: inbox)
    }

    /// Whether `id` is one inbox id: a UUID in lowercase, as `ShareInbox` mints and lists them.
    /// A path is built from it, so anything else (a slash, `..`, an empty string) is refused
    /// rather than looked at.
    public static func isInboxID(_ id: String) -> Bool {
        guard let uuid = UUID(uuidString: id) else { return false }
        return uuid.uuidString.lowercased() == id
    }

    /// What a query value may carry unencoded: the unreserved characters.
    private static let valueCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
}
