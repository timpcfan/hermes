import Foundation
import Testing
@testable import HermesKit

/// `<scheme>://share?inbox=<uuid>`: the link the share extension opens the app with
/// (`docs/share.md` §2). Any app or page can send it, so it names an inbox and nothing else, and
/// only an inbox id this build's `ShareInbox` would list is read.
@Suite("Share link")
struct ShareLinkTests {
    private let schemes: Set<String> = ["hermesapp", "hermesapp-dev"]
    private let inbox = "f824bf5c-467b-4284-816e-a72a294a7b5c"

    @Test("A link reads back as it was built, in either scheme", arguments: ["hermesapp", "hermesapp-dev"])
    func roundTrip(scheme: String) {
        let link = ShareLink(inbox: inbox)
        let url = link.url(scheme: scheme)
        #expect(url.scheme == scheme)
        #expect(url.host() == "share")
        #expect(ShareLink(url: url, acceptedSchemes: schemes) == link)
    }

    @Test("The link carries the inbox id and nothing else")
    func onlyTheInbox() throws {
        let url = ShareLink(inbox: inbox).url(scheme: "hermesapp-dev")
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.map(\.name) == ["inbox"])
        #expect(items.first?.value == inbox)
        #expect(url.path().isEmpty)
    }

    @Test("A scheme in capitals is still the app's own")
    func schemeCase() {
        let url = URL(string: "HermesApp://share?inbox=\(inbox)")!
        #expect(ShareLink(url: url, acceptedSchemes: schemes) == ShareLink(inbox: inbox))
    }

    @Test("Items it doesn't know are ignored")
    func extraItems() {
        let url = URL(string: "hermesapp://share?send=hello&inbox=\(inbox)&profile=money")!
        #expect(ShareLink(url: url, acceptedSchemes: schemes) == ShareLink(inbox: inbox))
    }

    @Test("Anything but the app's own share link with an inbox id is refused", arguments: [
        "otherapp://share?inbox=f824bf5c-467b-4284-816e-a72a294a7b5c",
        "https://share?inbox=f824bf5c-467b-4284-816e-a72a294a7b5c",
        "file://share?inbox=f824bf5c-467b-4284-816e-a72a294a7b5c",
        "hermesapp://board?inbox=f824bf5c-467b-4284-816e-a72a294a7b5c",
        "hermesapp://chat?inbox=f824bf5c-467b-4284-816e-a72a294a7b5c",
        "hermesapp://connect?inbox=f824bf5c-467b-4284-816e-a72a294a7b5c",
        "hermesapp://share",
        "hermesapp://share?inbox=",
        "hermesapp://share?inbox=not-a-uuid",
        "hermesapp://share?inbox=../../etc/passwd",
        "hermesapp://share?inbox=F824BF5C-467B-4284-816E-A72A294A7B5C",
        "hermesapp://share?inbox=f824bf5c-467b-4284-816e-a72a294a7b5c/../../x",
    ])
    func refused(link: String) throws {
        let url = try #require(URL(string: link))
        #expect(ShareLink(url: url, acceptedSchemes: schemes) == nil)
    }

    @Test("Only a lowercase UUID is an inbox id", arguments: [
        ("f824bf5c-467b-4284-816e-a72a294a7b5c", true),
        ("00000000-0000-0000-0000-000000000000", true),
        ("F824BF5C-467B-4284-816E-A72A294A7B5C", false),
        ("f824bf5c467b4284816ea72a294a7b5c", false),
        ("", false),
        ("..", false),
        ("a/b", false),
    ])
    func inboxIDs(id: String, isInbox: Bool) {
        #expect(ShareLink.isInboxID(id) == isInbox)
    }
}
