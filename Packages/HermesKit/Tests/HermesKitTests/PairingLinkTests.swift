import Foundation
import Testing
@testable import HermesKit

@Suite("Pairing links")
struct PairingLinkTests {
    @Test func roundTripsV2BackendOnlyLinks() throws {
        let backendURL = try #require(URL(string: "https://hermes.example.com/proxy/hermes"))
        let auto = PairingLink(
            name: "Studio & Mac",
            backend: BackendLink(url: backendURL, signIn: .automatic)
        )
        let autoURL = auto.url
        #expect(auto.version == 2)
        #expect(auto.isBackendOnly)
        #expect(autoURL.scheme == "https" && autoURL.host() == "hermesapp.dev" && autoURL.path() == "/connect")
        #expect(autoURL.query() == nil)
        let autoFragment = try #require(autoURL.fragment(percentEncoded: true))
        #expect(autoFragment.contains("v=2"))
        #expect(autoFragment.contains("backend="))
        #expect(autoFragment.contains("signin=automatic"))
        #expect(!autoFragment.contains("gateway="))
        #expect(!autoFragment.contains("key="))
        #expect(!autoFragment.contains("password="))
        #expect(!autoFragment.contains("cookie"))
        #expect(!autoFragment.contains("token="))
        #expect(!autoFragment.contains("profile="))
        #expect(try PairingLink.parse(autoURL) == auto)
        #expect(PairingLink(url: autoURL) == auto)
        #expect(auto.isReachableFromOtherDevices)

        let passwordWithProfile = PairingLink(
            name: "Research Mac",
            backend: BackendLink(url: backendURL, signIn: .password, username: "admin+1"),
            backendToken: "never-encoded",
            profile: "research"
        )
        let passwordFragment = try #require(passwordWithProfile.url.fragment(percentEncoded: true))
        #expect(passwordFragment.contains("v=2"))
        #expect(passwordFragment.contains("signin=password"))
        #expect(passwordFragment.contains("user="))
        #expect(passwordFragment.contains("profile=research"))
        #expect(!passwordFragment.contains("token="))
        #expect(!passwordFragment.contains("never-encoded"))
        #expect(!passwordFragment.contains("gateway="))
        #expect(!passwordFragment.contains("key="))
        let decodedPassword = try PairingLink.parse(passwordWithProfile.url)
        #expect(decodedPassword == passwordWithProfile)
        #expect(decodedPassword.gateway == nil)
        #expect(decodedPassword.apiKey == nil)
        #expect(decodedPassword.backend?.username == "admin+1")
        #expect(decodedPassword.backendToken == nil)
        #expect(decodedPassword.profile == "research")
    }

    @Test func v2TokenAppearsOnlyWhenExplicitlyIncluded() throws {
        let backendURL = try #require(URL(string: "https://mac.tail0.ts.net:9119"))

        let withToken = PairingLink(
            name: "Home",
            backend: BackendLink(url: backendURL, signIn: .token),
            backendToken: "t0k+en=1&2"
        )
        let withTokenFragment = try #require(withToken.url.fragment(percentEncoded: true))
        #expect(withTokenFragment.contains("token="))
        let decodedWithToken = try PairingLink.parse(withToken.url)
        #expect(decodedWithToken == withToken)
        #expect(decodedWithToken.backendToken == "t0k+en=1&2")

        let withoutToken = PairingLink(
            name: "Home",
            backend: BackendLink(url: backendURL, signIn: .token),
            backendToken: nil
        )
        let withoutTokenFragment = try #require(withoutToken.url.fragment(percentEncoded: true))
        #expect(!withoutTokenFragment.contains("token="))
        let decodedWithoutToken = try PairingLink.parse(withoutToken.url)
        #expect(decodedWithoutToken == withoutToken)
        #expect(decodedWithoutToken.backendToken == nil)

        let automaticIgnoringToken = PairingLink(
            name: "Home",
            backend: BackendLink(url: backendURL, signIn: .automatic),
            backendToken: "should-not-leak"
        )
        #expect(!automaticIgnoringToken.url.absoluteString.contains("should-not-leak"))
        #expect(!automaticIgnoringToken.url.absoluteString.contains("token="))
        #expect(automaticIgnoringToken.backendToken == nil)
    }

    @Test func v2ProfileIsOptional() throws {
        let backendURL = try #require(URL(string: "https://mac.tail0.ts.net"))
        let primary = PairingLink(name: "Mac", backend: BackendLink(url: backendURL, signIn: .automatic), profile: "   ")
        #expect(primary.profile == nil)
        #expect(!primary.url.absoluteString.contains("profile="))
        #expect(try PairingLink.parse(primary.url).profile == nil)

        let scoped = PairingLink(name: "Mac", backend: BackendLink(url: backendURL, signIn: .automatic), profile: "work")
        #expect(scoped.profile == "work")
        #expect(scoped.url.absoluteString.contains("profile=work"))
        #expect(try PairingLink.parse(scoped.url).profile == "work")
    }

    @Test func v2ParseErrorsAreExplicitAndNeverFallBackToV1() throws {
        let missingBackend = try #require(URL(string: "https://hermesapp.dev/connect#v=2&name=Mac&signin=automatic"))
        #expect(throws: PairingLink.ParseError.missingBackend) {
            try PairingLink.parse(missingBackend)
        }
        #expect(PairingLink(url: missingBackend) == nil)

        let legacyOnlyWithV2 = try #require(URL(string: "hermesapp://connect?v=2&gateway=mac.local:8642&key=k"))
        #expect(throws: PairingLink.ParseError.missingBackend) {
            try PairingLink.parse(legacyOnlyWithV2)
        }

        let missingSignIn = try #require(URL(string: "https://hermesapp.dev/connect#v=2&backend=https%3A%2F%2Fmac.tail0.ts.net"))
        #expect(throws: PairingLink.ParseError.invalidSignIn(nil)) {
            try PairingLink.parse(missingSignIn)
        }

        let unknownSignIn = try #require(URL(string: "https://hermesapp.dev/connect#v=2&backend=https%3A%2F%2Fmac.tail0.ts.net&signin=magic"))
        #expect(throws: PairingLink.ParseError.invalidSignIn("magic")) {
            try PairingLink.parse(unknownSignIn)
        }

        let newerVersion = try #require(URL(string: "https://hermesapp.dev/connect#v=3&backend=https%3A%2F%2Fmac.tail0.ts.net&signin=automatic"))
        #expect(PairingLink.isConnectURL(newerVersion))
        #expect(throws: PairingLink.ParseError.unsupportedVersion("3")) {
            try PairingLink.parse(newerVersion)
        }
        #expect(PairingLink(url: newerVersion) == nil)
    }

    @Test func roundTripsAGatewayWithBotMode() throws {
        let link = PairingLink(
            name: "MacBook Pro",
            gateway: try #require(URL(string: "https://mac.tail0.ts.net:8642")),
            apiKey: "k3y+with&odd=chars/and spaces",
            backend: BackendLink(url: try #require(URL(string: "https://mac.tail0.ts.net")), signIn: .automatic)
        )
        let url = link.url
        // A universal link only Hermes opens; the details in the fragment, which no browser sends.
        #expect(link.version == 1)
        #expect(!link.isBackendOnly)
        #expect(url.scheme == "https" && url.host() == "hermesapp.dev" && url.path() == "/connect")
        #expect(url.query() == nil)
        #expect(url.fragment(percentEncoded: true)?.contains("key=") == true)
        #expect(PairingLink(url: url) == link)
        #expect(link.isReachableFromOtherDevices)
    }

    @Test func olderCodesStillConnect() {
        let old = URL(string: "hermesapp://connect?v=1&name=Home&gateway=http%3A%2F%2Fmac.local%3A8642&key=k%2B1")!
        let parsed = PairingLink(url: old)
        #expect(parsed?.version == 1)
        #expect(parsed?.apiKey == "k+1")
        #expect(PairingLink(url: URL(string: "https://evil.example/connect#v=1&gateway=mac.local:8642&key=k")!) == nil)
        #expect(PairingLink(url: URL(string: "https://hermesapp.dev/other#v=1&gateway=mac.local:8642&key=k")!) == nil)
    }

    @Test func carriesOnlyTheCredentialItsSignInNeeds() throws {
        let gateway = try #require(URL(string: "http://192.168.1.20:8642"))
        let backend = try #require(URL(string: "http://192.168.1.20:9119"))
        let token = PairingLink(name: "Home", gateway: gateway, apiKey: "k", backend: BackendLink(url: backend, signIn: .token), backendToken: "t0k")
        #expect(PairingLink(url: token.url)?.backendToken == "t0k")
        let password = PairingLink(
            name: "Home", gateway: gateway, apiKey: "k",
            backend: BackendLink(url: backend, signIn: .password, username: "admin"), backendToken: "ignored"
        )
        let decoded = try #require(PairingLink(url: password.url))
        #expect(decoded.backendToken == nil)
        #expect(decoded.backend?.username == "admin")
        #expect(!password.url.absoluteString.contains("ignored"))
    }

    @Test func rejectsForeignOrIncompleteLinks() {
        #expect(PairingLink(url: URL(string: "https://hermesapp.dev/connect?v=1&gateway=x&key=y")!) == nil)
        #expect(PairingLink(url: URL(string: "hermesapp://connect?v=1&gateway=mac.local:8642")!) == nil)
        #expect(throws: PairingLink.ParseError.missingAPIKey) {
            try PairingLink.parse(URL(string: "hermesapp://connect?v=1&gateway=mac.local:8642")!)
        }
        #expect(PairingLink(url: URL(string: "hermesapp://connect?v=2&gateway=mac.local:8642&key=k")!) == nil)
        #expect(PairingLink(url: URL(string: "hermesapp-dev://connect?v=1&gateway=mac.local:8642&key=k")!)?.gateway?.port == 8642)
    }

    @Test func loopbackAddressesCannotPairAnotherDevice() throws {
        let localV1 = PairingLink(name: "This Mac", gateway: try #require(URL(string: "http://127.0.0.1:8642")), apiKey: "k")
        #expect(!localV1.isReachableFromOtherDevices)

        let localV2 = PairingLink(
            name: "This Mac",
            backend: BackendLink(url: try #require(URL(string: "http://127.0.0.1:9119")), signIn: .automatic)
        )
        #expect(!localV2.isReachableFromOtherDevices)
        #expect(localV2.forOtherDevices == localV2)

        let ipv6LocalV2 = PairingLink(
            name: "This Mac",
            backend: BackendLink(url: try #require(URL(string: "http://[::1]:9119")), signIn: .automatic)
        )
        #expect(!ipv6LocalV2.isReachableFromOtherDevices)

        let remoteV2 = PairingLink(
            name: "Studio Mac",
            backend: BackendLink(url: try #require(URL(string: "https://mac.tail0.ts.net")), signIn: .password, username: "admin"),
            profile: "research"
        )
        #expect(remoteV2.isReachableFromOtherDevices)
        #expect(remoteV2.forOtherDevices == remoteV2)

        // A local-only Bot Mode backend doesn't block v1 pairing: the code just leaves it out.
        let mixed = PairingLink(
            name: "Mixed", gateway: try #require(URL(string: "https://mac.tail0.ts.net:8642")), apiKey: "k",
            backend: BackendLink(url: try #require(URL(string: "http://localhost:9119")), signIn: .automatic)
        )
        #expect(mixed.isReachableFromOtherDevices)
        #expect(mixed.forOtherDevices.backend == nil)
        #expect(mixed.forOtherDevices.apiKey == "k")
        let shared = PairingLink(
            name: "Shared", gateway: try #require(URL(string: "https://mac.tail0.ts.net:8642")), apiKey: "k",
            backend: BackendLink(url: try #require(URL(string: "https://mac.tail0.ts.net")), signIn: .automatic)
        )
        #expect(shared.forOtherDevices == shared)
    }
}
