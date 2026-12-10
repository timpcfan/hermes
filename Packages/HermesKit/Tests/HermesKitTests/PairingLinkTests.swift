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
        #expect(decodedPassword.backend.username == "admin+1")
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

    @Test func legacyV1CodesFailWithExplicitUpgradeGuidance() throws {
        let v1Universal = try #require(URL(string: "https://hermesapp.dev/connect#v=1&name=MacBook%20Pro&gateway=https%3A%2F%2Fmac.tail0.ts.net%3A8642&key=k"))
        #expect(PairingLink.isConnectURL(v1Universal))
        #expect(throws: PairingLink.ParseError.legacyVersion) {
            try PairingLink.parse(v1Universal)
        }
        #expect(PairingLink(url: v1Universal) == nil)

        let v1Custom = try #require(URL(string: "hermesapp://connect?v=1&name=Home&gateway=http%3A%2F%2Fmac.local%3A8642&key=k%2B1"))
        #expect(PairingLink.isConnectURL(v1Custom))
        #expect(throws: PairingLink.ParseError.legacyVersion) {
            try PairingLink.parse(v1Custom)
        }

        let v1Dev = try #require(URL(string: "hermesapp-dev://connect?v=1&gateway=mac.local:8642&key=k"))
        #expect(throws: PairingLink.ParseError.legacyVersion) {
            try PairingLink.parse(v1Dev)
        }

        let description = try #require(PairingLink.ParseError.legacyVersion.errorDescription)
        #expect(description.contains("backend"))
        #expect(description.contains("new pairing code"))
    }

    @Test func rejectsForeignOrIncompleteLinks() {
        #expect(PairingLink(url: URL(string: "https://evil.example/connect#v=2&backend=https%3A%2F%2Fmac.tail0.ts.net&signin=automatic")!) == nil)
        #expect(PairingLink(url: URL(string: "https://hermesapp.dev/other#v=2&backend=https%3A%2F%2Fmac.tail0.ts.net&signin=automatic")!) == nil)
        #expect(PairingLink(url: URL(string: "https://hermesapp.dev/connect?v=2&backend=https%3A%2F%2Fmac.tail0.ts.net&signin=automatic")!) == nil)
        #expect(PairingLink(url: URL(string: "hermesapp://connect?v=2&gateway=mac.local:8642&key=k")!) == nil)
    }

    @Test func loopbackAddressesCannotPairAnotherDevice() throws {
        let localV2 = PairingLink(
            name: "This Mac",
            backend: BackendLink(url: try #require(URL(string: "http://127.0.0.1:9119")), signIn: .automatic)
        )
        #expect(!localV2.isReachableFromOtherDevices)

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
    }
}
