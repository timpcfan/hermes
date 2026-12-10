import Foundation
import Synchronization
import Testing
@testable import HermesKit

@Suite("Backend surface detection, cookies and deep links", .serialized)
struct BackendSurfaceTests {
    private static let gatewayHex = "0123456789abcdef"

    private func makeClient(
        url: String,
        credential: BackendCredential? = nil,
        onCredentialChange: (@Sendable (BackendCredential) -> Void)? = nil,
        handler: @escaping @Sendable (URLRequest) -> StubProtocol.Response
    ) -> BackendClient {
        let parsed = URL(string: url)!
        let host = parsed.host()!
        StubProtocol.lock.withLock { StubProtocol.routes[host] = handler }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return BackendClient(
            baseURL: parsed,
            credential: credential,
            session: URLSession(configuration: configuration),
            onCredentialChange: onCredentialChange
        )
    }

    // MARK: - Surface detection & caching

    @Test func detectsWebappOn302ToLoginAndCachesResult() async {
        let host = "surface-webapp-302.test"
        defer { StubProtocol.removeRoute(host) }

        let hits = Mutex(0)
        let sawCookie = Mutex(false)
        let sawToken = Mutex(false)
        let sawAccept = Mutex<String?>(nil)

        let client = makeClient(
            url: "https://\(host):8443",
            credential: .cookies(["__Host-hermes_session_at": "secret"])
        ) { request in
            hits.withLock { $0 += 1 }
            if request.value(forHTTPHeaderField: "Cookie") != nil { sawCookie.withLock { $0 = true } }
            if request.value(forHTTPHeaderField: "X-Hermes-Session-Token") != nil { sawToken.withLock { $0 = true } }
            sawAccept.withLock { $0 = request.value(forHTTPHeaderField: "Accept") }
            return .init(
                status: 302,
                headers: ["Location": "/login?next=%2F"],
                body: Data()
            )
        }

        let first = await client.detectSurface()
        let second = await client.detectSurface()
        #expect(first == .webapp)
        #expect(second == .webapp)
        #expect(hits.withLock { $0 } == 1)
        #expect(sawCookie.withLock { $0 } == false)
        #expect(sawToken.withLock { $0 } == false)
        #expect(sawAccept.withLock { $0 } == "text/html")

        // Force refresh re-probes.
        let refreshed = await client.detectSurface(forceRefresh: true)
        #expect(refreshed == .webapp)
        #expect(hits.withLock { $0 } == 2)
    }

    @Test func detectsWebappOn302ToSubpathLogin() async {
        let host = "surface-webapp-subpath.test"
        defer { StubProtocol.removeRoute(host) }

        let client = makeClient(url: "https://\(host)/hermes") { _ in
            .init(status: 302, headers: ["Location": "/hermes/login?next=%2Fhermes%2F"], body: Data())
        }
        #expect(await client.detectSurface() == .webapp)
    }

    @Test func externalRedirectIsUnknownNotWebapp() async {
        let host = "surface-external-redirect.test"
        defer { StubProtocol.removeRoute(host) }

        let hits = Mutex(0)
        let client = makeClient(url: "https://\(host)") { _ in
            hits.withLock { $0 += 1 }
            return .init(
                status: 302,
                headers: ["Location": "https://team.cloudflareaccess.com/cdn-cgi/access/login"],
                body: Data()
            )
        }
        // Unknown is not cached permanently, so a retry probes again.
        #expect(await client.detectSurface() == .unknown)
        #expect(await client.detectSurface() == .unknown)
        #expect(hits.withLock { $0 } == 2)
    }

    @Test func detectsHeadlessOn404JSONAndCachesResult() async {
        let host = "surface-headless-404.test"
        defer { StubProtocol.removeRoute(host) }

        let hits = Mutex(0)
        let client = makeClient(url: "http://\(host):9119") { _ in
            hits.withLock { $0 += 1 }
            return .init(
                status: 404,
                headers: ["Content-Type": "application/json"],
                body: Data(#"{"error":"headless serve does not mount SPA"}"#.utf8)
            )
        }
        #expect(await client.detectSurface() == .headless)
        #expect(await client.detectSurface() == .headless)
        #expect(hits.withLock { $0 } == 1)
    }

    @Test func detectsHeadlessOn200WithSessionTokenInHTML() async {
        let host = "surface-headless-token.test"
        defer { StubProtocol.removeRoute(host) }

        let client = makeClient(url: "http://\(host):9119") { _ in
            let html = #"<!doctype html><script>window.__HERMES_SESSION_TOKEN__="abc123";</script>"#
            return .init(status: 200, headers: ["Content-Type": "text/html"], body: Data(html.utf8))
        }
        #expect(await client.detectSurface() == .headless)
    }

    @Test func detectsWebappOn200LoopbackWebappBootstrapWithoutToken() async {
        let host = "surface-loopback-webapp.test"
        defer { StubProtocol.removeRoute(host) }

        let client = makeClient(url: "http://\(host):9120") { _ in
            let html = #"<!doctype html><script>window.__HERMES_UI_SURFACE__="webapp";window.__HERMES_AUTH_REQUIRED__=false;</script>"#
            return .init(status: 200, headers: ["Content-Type": "text/html"], body: Data(html.utf8))
        }
        #expect(await client.detectSurface() == .webapp)
    }

    @Test func concurrentSurfaceProbesCoalesceIntoOneRequest() async {
        let host = "surface-coalesce.test"
        defer { StubProtocol.removeRoute(host) }

        let hits = Mutex(0)
        let client = makeClient(url: "https://\(host)") { _ in
            hits.withLock { $0 += 1 }
            Thread.sleep(forTimeInterval: 0.05)
            return .init(status: 302, headers: ["Location": "/login?next=%2F"], body: Data())
        }

        let surfaces = await withTaskGroup(of: BackendSurface.self) { group in
            for _ in 0..<5 {
                group.addTask { await client.detectSurface() }
            }
            var collected: [BackendSurface] = []
            for await surface in group { collected.append(surface) }
            return collected
        }
        #expect(surfaces == Array(repeating: .webapp, count: 5))
        #expect(hits.withLock { $0 } == 1)
    }

    // MARK: - Cookie reconstruction (prefix-adaptive)

    @Test func hostPrefixCookiesUseRootPathSecureAndHostOnlyDomain() throws {
        let baseURL = URL(string: "https://studio.tailb2a060.ts.net:8443/ignored-if-host-prefix")!
        let jar = [
            "__Host-hermes_session_at_\(Self.gatewayHex)": "at-val",
            "__Host-hermes_session_rt_\(Self.gatewayHex)": "rt-val",
            "__Host-hermes_session_provider_\(Self.gatewayHex)": "basic",
            "__Host-hermes_webapp_signin_\(Self.gatewayHex)": "bind-val",
        ]
        let cookies = BackendSurface.webappCookies(from: jar, for: baseURL)
        #expect(cookies.count == 4)
        for cookie in cookies {
            #expect(cookie.domain == "studio.tailb2a060.ts.net")
            #expect(!cookie.domain.hasPrefix("."))
            #expect(cookie.path == "/")
            #expect(cookie.isSecure == true)
            #expect(cookie.isHTTPOnly == true)
            #expect(cookie.sameSitePolicy == .sameSiteLax)
            #expect(cookie.expiresDate == nil)
        }
        #expect(cookies.first { $0.name == "__Host-hermes_webapp_signin_\(Self.gatewayHex)" }?.value == "bind-val")
    }

    @Test func securePrefixCookiesUseNormalizedSubpathAndSecure() throws {
        let baseURL = URL(string: "https://hermes.example.com/hermes/")!
        let jar = [
            "__Secure-hermes_session_at_\(Self.gatewayHex)": "at-sub",
            "__Secure-hermes_session_rt_\(Self.gatewayHex)": "rt-sub",
        ]
        let cookies = BackendSurface.webappCookies(from: jar, for: baseURL)
        #expect(cookies.count == 2)
        for cookie in cookies {
            #expect(cookie.domain == "hermes.example.com")
            #expect(!cookie.domain.hasPrefix("."))
            #expect(cookie.path == "/hermes")
            #expect(cookie.isSecure == true)
            #expect(cookie.isHTTPOnly == true)
            #expect(cookie.sameSitePolicy == .sameSiteLax)
        }

        // Root URL still yields Path=/ for __Secure-
        let rootCookies = BackendSurface.webappCookies(from: jar, for: URL(string: "https://hermes.example.com")!)
        #expect(rootCookies.allSatisfy { $0.path == "/" && $0.isSecure })
    }

    @Test func bareCookiesAdaptSecureFromSchemeAndUseRootPath() throws {
        let httpURL = URL(string: "http://127.0.0.1:9120/hermes")!
        let httpCookies = BackendSurface.webappCookies(
            from: ["hermes_session_at": "plain-at", "hermes_webapp_signin_\(Self.gatewayHex)": "bind"],
            for: httpURL
        )
        #expect(httpCookies.count == 2)
        for cookie in httpCookies {
            #expect(cookie.domain == "127.0.0.1")
            #expect(!cookie.domain.hasPrefix("."))
            #expect(cookie.path == "/")
            #expect(cookie.isSecure == false)
            #expect(cookie.isHTTPOnly == true)
            #expect(cookie.sameSitePolicy == .sameSiteLax)
        }

        let httpsURL = URL(string: "https://hermes.example.com")!
        let httpsCookies = BackendSurface.webappCookies(from: ["CF_Authorization": "jwt-val"], for: httpsURL)
        let cf = try #require(httpsCookies.first)
        #expect(cf.isSecure == true)
        #expect(cf.path == "/")
        #expect(cf.domain == "hermes.example.com")
    }

    @Test func backendClientWebappCookiesIncludesBrowserSignInAccessCookies() async {
        let baseURL = URL(string: "https://access-gated.example.com")!
        let registry = GatewayAccessRegistry()
        let gatewayID = UUID()
        registry.set(
            GatewayAccessRegistry.Credentials(method: .browserSignIn, cookies: ["CF_Authorization": "cf-token"]),
            for: gatewayID,
            at: [baseURL]
        )

        let client = BackendClient(
            baseURL: baseURL,
            credential: .cookies(["__Host-hermes_session_at": "hermes-at"])
        )
        let cookies = await client.webappCookies(for: baseURL, accessRegistry: registry)
        let byName = Dictionary(uniqueKeysWithValues: cookies.map { ($0.name, $0) })
        #expect(byName["__Host-hermes_session_at"]?.value == "hermes-at")
        #expect(byName["CF_Authorization"]?.value == "cf-token")
        #expect(byName["CF_Authorization"]?.isSecure == true)

        // Service token does NOT add cookies.
        let serviceRegistry = GatewayAccessRegistry()
        serviceRegistry.set(
            GatewayAccessRegistry.Credentials(method: .serviceToken, headers: ["CF-Access-Client-Id": "id"]),
            for: gatewayID,
            at: [baseURL]
        )
        let serviceCookies = await client.webappCookies(for: baseURL, accessRegistry: serviceRegistry)
        #expect(serviceCookies.map(\.name) == ["__Host-hermes_session_at"])
    }

    @Test func absorbWebViewCookiesUpdatesClientCredential() async {
        let persisted = Mutex<[BackendCredential]>([])
        let client = BackendClient(
            baseURL: URL(string: "https://rotate.example.com")!,
            credential: .cookies(["__Host-hermes_session_at": "old-at", "__Host-hermes_session_rt": "rt"]),
            onCredentialChange: { cred in persisted.withLock { $0.append(cred) } }
        )
        let fresh = BackendSurface.webappCookies(
            from: ["__Host-hermes_session_at": "new-at"],
            for: URL(string: "https://rotate.example.com")!
        )
        await client.absorbWebViewCookies(fresh)
        #expect(await client.credential == .cookies(["__Host-hermes_session_at": "new-at", "__Host-hermes_session_rt": "rt"]))
        #expect(persisted.withLock { $0.last } == .cookies(["__Host-hermes_session_at": "new-at", "__Host-hermes_session_rt": "rt"]))
    }

    // MARK: - Deep links (HashRouter)

    @Test func buildsHashRouterDeepLinksForRootAndSubpath() {
        let root = URL(string: "https://studio.tailb2a060.ts.net:8443")!
        #expect(
            webappURL(base: root, path: "/settings", query: ["tab": "config:model"]).absoluteString
                == "https://studio.tailb2a060.ts.net:8443/#/settings?tab=config:model"
        )

        let subpath = URL(string: "https://hermes.example.com/hermes/")!
        #expect(
            BackendSurface.webappURL(base: subpath, path: "settings", query: ["tab": "config:model", "page": "fallbacks"]).absoluteString
                == "https://hermes.example.com/hermes/#/settings?page=fallbacks&tab=config:model"
        )

        let agent = BackendClient.webappURL(
            base: root,
            path: "/settings",
            query: ["agentProfile": "research", "panel": "settings", "tab": "agent:providers", "full": "1"]
        )
        #expect(
            agent.absoluteString
                == "https://studio.tailb2a060.ts.net:8443/#/settings?agentProfile=research&full=1&panel=settings&tab=agent:providers"
        )

        let capabilities = webappURL(base: root, path: "/capabilities", query: ["tab": "plugins"])
        #expect(capabilities.absoluteString == "https://studio.tailb2a060.ts.net:8443/#/capabilities?tab=plugins")

        // Percent-encoding without double-encoding.
        let special = webappURL(base: root, path: "/settings", query: ["agentProfile": "my bot&1=2"])
        #expect(special.absoluteString == "https://studio.tailb2a060.ts.net:8443/#/settings?agentProfile=my%20bot%261%3D2")
    }

    // MARK: - A2 loopback sessionStorage & window ticket

    @Test func loopbackSessionScriptMatchesWebappStorageKeyAndGuardsOrigin() throws {
        let root = URL(string: "http://127.0.0.1:9120")!
        #expect(BackendSurface.loopbackSessionStorageKey(for: root) == #"hermes.webapp.session.v1:["http://127.0.0.1:9120",""]"#)

        let subpath = URL(string: "http://127.0.0.1:9120/hermes/")!
        #expect(BackendSurface.loopbackSessionStorageKey(for: subpath) == #"hermes.webapp.session.v1:["http://127.0.0.1:9120","/hermes"]"#)

        let script = try #require(BackendSurface.loopbackSessionScript(baseURL: root, token: #"tok"en\1"#))
        #expect(script.contains(#"window.location.origin === "http://127.0.0.1:9120""#))
        #expect(script.contains(#"window.sessionStorage.setItem"#))
        #expect(script.contains(#"tok\"en\\1"#))
    }

    @Test func requestWebappWindowTicketPostsWithSessionToken() async throws {
        let host = "127.0.0.44"
        defer { StubProtocol.removeRoute(host) }

        let client = makeClient(
            url: "http://\(host):9120",
            credential: .sessionToken("loopback-tok")
        ) { request in
            #expect(request.httpMethod == "POST")
            #expect(request.url?.path() == "/api/webapp/window-ticket")
            #expect(request.value(forHTTPHeaderField: "X-Hermes-Session-Token") == "loopback-tok")
            return .init(status: 200, body: Data(#"{"ticket":"one-time-43-char-ticket"}"#.utf8))
        }

        let ticket = try await client.requestWebappWindowTicket()
        #expect(ticket == "one-time-43-char-ticket")
        let launch = BackendSurface.webappLaunchURL(base: URL(string: "http://127.0.0.1:9120/hermes")!, ticket: ticket)
        #expect(launch.absoluteString == "http://127.0.0.1:9120/hermes/webapp/launch#ticket=one-time-43-char-ticket")
    }

    // MARK: - Access plan & Tier-C degradation

    @Test func accessPlanCoversA1A2AndAllTierCFallbacks() {
        let remote = URL(string: "https://hermes.example.com")!
        let loopback = URL(string: "http://127.0.0.1:9120")!

        // A1: gated cookies
        #expect(
            BackendSurface.accessPlan(
                surface: .webapp, baseURL: remote,
                credential: .cookies(["__Host-hermes_session_at": "at"]),
                access: nil, authRequired: true, isIOS: true
            ) == .gatedCookies
        )

        // A2: loopback ungated session token on macOS
        #expect(
            BackendSurface.accessPlan(
                surface: .webapp, baseURL: loopback,
                credential: .sessionToken("tok"),
                access: nil, authRequired: false, isIOS: false
            ) == .loopbackSessionToken("tok")
        )

        // C1: headless serve
        #expect(
            BackendSurface.accessPlan(
                surface: .headless, baseURL: remote,
                credential: .cookies(["__Host-hermes_session_at": "at"]),
                access: nil, authRequired: true, isIOS: false
            ) == .unavailable(.headless)
        )

        // C2: pure session_token_auth gated
        #expect(
            BackendSurface.accessPlan(
                surface: .webapp, baseURL: remote,
                credential: .sessionToken("shared-token"),
                access: nil, authRequired: true, isIOS: false
            ) == .unavailable(.sessionTokenGated)
        )

        // C3: GatewayAccess.serviceToken
        #expect(
            BackendSurface.accessPlan(
                surface: .webapp, baseURL: remote,
                credential: .cookies(["__Host-hermes_session_at": "at"]),
                access: GatewayAccess(method: .serviceToken, clientID: "cid"),
                authRequired: true, isIOS: false
            ) == .unavailable(.serviceTokenAccess)
        )

        // C4: iOS device + loopback 127.0.0.1
        #expect(
            BackendSurface.accessPlan(
                surface: .webapp, baseURL: loopback,
                credential: .sessionToken("tok"),
                access: nil, authRequired: false, isIOS: true
            ) == .unavailable(.iosLoopback)
        )

        // C5: missing credential
        #expect(
            BackendSurface.accessPlan(
                surface: .webapp, baseURL: remote,
                credential: nil,
                access: nil, authRequired: true, isIOS: false
            ) == .unavailable(.signInRequired)
        )

        // Fallback copy never emits a 404 link and always carries a copyable command.
        for reason in [
            ServerWebUnavailableReason.headless, .sessionTokenGated, .serviceTokenAccess, .iosLoopback,
            .signInRequired, .unknownSurface,
        ] {
            let fallback = ServerWebFallback.make(for: reason, serverName: "Studio Mac", baseURL: remote)
            #expect(!fallback.title.isEmpty)
            #expect(!fallback.message.isEmpty)
            #expect(fallback.command?.isEmpty == false)
            #expect(!fallback.message.contains("http://") && !fallback.message.contains("https://"))
        }
    }
}
