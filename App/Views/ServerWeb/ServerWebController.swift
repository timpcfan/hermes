import Foundation
import HermesKit
import Observation
import WebKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Drives an in-app `WKWebView` pointed at the official Hermes Web App (`AGENT-DESIGN.md` §7).
///
/// Lifecycle:
/// 1. Evaluates local Tier-C blockers (iOS loopback, `GatewayAccess.serviceToken`).
/// 2. Probes `BackendClient.detectSurface()` (cached per connection).
/// 3. Injects either gated session + access cookies into an isolated `WKWebsiteDataStore` (A1)
///    or a loopback `sessionStorage` `WKUserScript` (A2) **before** `webView.load(...)`.
/// 4. Enforces same-origin navigation (external links open via `WebLink` in the system browser)
///    and defensively observes `WKHTTPCookieStore` changes for rotation/logout sync.
@Observable
final class ServerWebController: NSObject, WKNavigationDelegate, WKUIDelegate, WKHTTPCookieStoreObserver {
    enum State: Equatable {
        case probing
        case loading
        case ready
        case fallback(ServerWebFallback)
        case failed(String)
    }

    let gatewayID: UUID
    let serverName: String
    let baseURL: URL
    let destination: ServerWebDestination

    private(set) var state: State = .probing
    private(set) var isLoading = false
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var pageTitle: String
    private(set) var webView: WKWebView?

    @ObservationIgnored private let backend: BackendClient
    @ObservationIgnored private let access: GatewayAccess?
    @ObservationIgnored private let identity: ClientIdentity?
    @ObservationIgnored private let onSessionInvalidated: (() -> Void)?
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var activeTask: Task<Void, Never>?
    @ObservationIgnored private var cookieSyncTask: Task<Void, Never>?
    @ObservationIgnored private var isObservingCookies = false
    @ObservationIgnored private var injectedLoopbackScript = false
    @ObservationIgnored private var hadInjectedAccessCookie = false
    @ObservationIgnored private var isInjectingCookies = false

    init(
        gatewayID: UUID,
        serverName: String,
        backend: BackendClient,
        access: GatewayAccess?,
        identity: ClientIdentity?,
        destination: ServerWebDestination,
        onSessionInvalidated: (() -> Void)? = nil
    ) {
        self.gatewayID = gatewayID
        self.serverName = serverName
        self.baseURL = backend.baseURL
        self.backend = backend
        self.access = access
        self.identity = identity
        self.destination = destination
        self.pageTitle = destination.title
        self.onSessionInvalidated = onSessionInvalidated
        super.init()
    }

    /// Probes the backend surface, prepares credentials and loads the target deep link.
    func start(forceRefresh: Bool = false) {
        activeTask?.cancel()
        loadGeneration &+= 1
        let generation = loadGeneration
        activeTask = Task { [weak self] in
            await self?.runStart(generation: generation, forceRefresh: forceRefresh)
        }
    }

    /// Re-runs surface detection and credential injection (e.g. Check Again or Try Again).
    func retry() {
        start(forceRefresh: true)
    }

    func reload() {
        if let webView, state == .ready || state == .loading {
            webView.reload()
        } else {
            start(forceRefresh: false)
        }
    }

    func goBack() {
        webView?.goBack()
    }

    func goForward() {
        webView?.goForward()
    }

    /// Releases the web view, cancels in-flight work and removes observers.
    func tearDown() {
        loadGeneration &+= 1
        activeTask?.cancel()
        activeTask = nil
        cookieSyncTask?.cancel()
        cookieSyncTask = nil
        if let webView {
            if isObservingCookies {
                webView.configuration.websiteDataStore.httpCookieStore.remove(self)
                isObservingCookies = false
            }
            webView.configuration.userContentController.removeAllUserScripts()
            webView.stopLoading()
            webView.navigationDelegate = nil
            webView.uiDelegate = nil
        }
        webView = nil
    }

    // MARK: - Startup pipeline

    private func runStart(generation: Int, forceRefresh: Bool) async {
        // Fast-path local Tier-C checks before hitting the network.
        #if os(iOS)
        let isIOS = true
        if BackendClient.isLoopbackURL(baseURL) {
            state = .fallback(ServerWebFallback.make(for: .iosLoopback, serverName: serverName, baseURL: baseURL))
            return
        }
        #else
        let isIOS = false
        #endif
        if access?.method == .serviceToken {
            state = .fallback(ServerWebFallback.make(for: .serviceTokenAccess, serverName: serverName, baseURL: baseURL))
            return
        }

        state = .probing
        let surface = await backend.detectSurface(forceRefresh: forceRefresh)
        guard !Task.isCancelled, generation == loadGeneration else { return }

        let credential = await backend.credential
        guard !Task.isCancelled, generation == loadGeneration else { return }

        // When holding a session token on a `.webapp` surface, inspect `/api/status` to distinguish
        // loopback ungated Webapp (A2) from pure `session_token_auth` gated (Tier C).
        var authRequired: Bool?
        if surface == .webapp, case .sessionToken? = credential {
            authRequired = (try? await backend.status())?.authRequired
            guard !Task.isCancelled, generation == loadGeneration else { return }
        }

        let plan = BackendSurface.accessPlan(
            surface: surface,
            baseURL: baseURL,
            credential: credential,
            access: access,
            authRequired: authRequired,
            isIOS: isIOS
        )

        switch plan {
        case .gatedCookies:
            await loadWithGatedCookies(generation: generation)
        case .loopbackSessionToken(let token):
            loadWithLoopbackSessionToken(token, generation: generation)
        case .unavailable(let reason):
            state = .fallback(ServerWebFallback.make(for: reason, serverName: serverName, baseURL: baseURL))
        }
    }

    private func loadWithGatedCookies(generation: Int) async {
        let cookies = await backend.webappCookies(for: baseURL)
        guard !Task.isCancelled, generation == loadGeneration else { return }
        guard !cookies.isEmpty else {
            state = .fallback(ServerWebFallback.make(for: .signInRequired, serverName: serverName, baseURL: baseURL))
            return
        }

        let webView = ensureWebView()
        let cookieStore = webView.configuration.websiteDataStore.httpCookieStore

        // Inject all cookies strictly BEFORE `webView.load(...)` so the first request lands signed in.
        isInjectingCookies = true
        defer { isInjectingCookies = false }

        // Clear stale Hermes session cookies for this host so older prefixes/suffixes cannot shadow fresh ones.
        let targetHost = baseURL.host()?.lowercased()
        let freshNames = Set(cookies.map(\.name))
        let existing = await allCookies(in: cookieStore)
        guard !Task.isCancelled, generation == loadGeneration else { return }
        for old in existing where BackendSessionCookie.isKept(old.name) {
            let oldHost = old.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if oldHost == targetHost, !freshNames.contains(old.name) {
                await deleteCookie(old, in: cookieStore)
            }
        }
        for cookie in cookies {
            await setCookie(cookie, in: cookieStore)
        }
        guard !Task.isCancelled, generation == loadGeneration else { return }

        hadInjectedAccessCookie = cookies.contains { BackendSessionCookie.isAccess($0.name) }
        if !isObservingCookies {
            cookieStore.add(self)
            isObservingCookies = true
        }

        let targetURL = BackendSurface.webappURL(base: baseURL, path: destination.path, query: destination.query)
        state = .loading
        isLoading = true
        webView.load(URLRequest(url: targetURL))
    }

    private func loadWithLoopbackSessionToken(_ token: String, generation: Int) {
        guard let scriptSource = BackendSurface.loopbackSessionScript(baseURL: baseURL, token: token) else {
            state = .fallback(ServerWebFallback.make(for: .signInRequired, serverName: serverName, baseURL: baseURL))
            return
        }
        guard !Task.isCancelled, generation == loadGeneration else { return }

        let webView = ensureWebView()
        let userContent = webView.configuration.userContentController
        userContent.removeAllUserScripts()
        userContent.addUserScript(
            WKUserScript(source: scriptSource, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        )
        injectedLoopbackScript = true

        let targetURL = BackendSurface.webappURL(base: baseURL, path: destination.path, query: destination.query)
        state = .loading
        isLoading = true
        webView.load(URLRequest(url: targetURL))
    }

    private func ensureWebView() -> WKWebView {
        if let webView { return webView }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = ServerWebStore.dataStore(for: gatewayID)
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        #if os(iOS)
        configuration.allowsInlineMediaPlayback = true
        #endif
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        #if DEBUG
        view.isInspectable = true
        #endif
        webView = view
        return view
    }

    // MARK: - WKHTTPCookieStore helpers & observer

    private func allCookies(in store: WKHTTPCookieStore) async -> [HTTPCookie] {
        await withCheckedContinuation { continuation in
            store.getAllCookies { cookies in
                continuation.resume(returning: cookies)
            }
        }
    }

    private func setCookie(_ cookie: HTTPCookie, in store: WKHTTPCookieStore) async {
        await withCheckedContinuation { continuation in
            store.setCookie(cookie) {
                continuation.resume()
            }
        }
    }

    private func deleteCookie(_ cookie: HTTPCookie, in store: WKHTTPCookieStore) async {
        await withCheckedContinuation { continuation in
            store.delete(cookie) {
                continuation.resume()
            }
        }
    }

    func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        guard !isInjectingCookies else { return }
        let host = baseURL.host()?.lowercased()
        cookieStore.getAllCookies { [weak self] cookies in
            Task { @MainActor [weak self] in
                guard let self, !self.isInjectingCookies else { return }
                let matching = cookies.filter { cookie in
                    let cookieHost = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                    return cookieHost == host && BackendSessionCookie.isKept(cookie.name)
                }
                self.cookieSyncTask?.cancel()
                self.cookieSyncTask = Task { [weak self] in
                    guard let self else { return }
                    if !matching.isEmpty {
                        await self.backend.absorbWebViewCookies(matching)
                    } else if self.hadInjectedAccessCookie {
                        self.hadInjectedAccessCookie = false
                        self.onSessionInvalidated?()
                    }
                }
            }
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = action.request.url else {
            decisionHandler(.cancel)
            return
        }
        let scheme = url.scheme?.lowercased()
        if scheme == "about" {
            decisionHandler(action.targetFrame == nil ? .cancel : .allow)
            return
        }
        // Only http/https are ever permitted; never open `hermesapp://`, `file://`, or unknown schemes.
        guard WebLink.isWeb(url) else {
            decisionHandler(.cancel)
            return
        }
        let isMainFrame = action.targetFrame?.isMainFrame ?? true
        if !isMainFrame {
            decisionHandler(BackendSurface.sameOrigin(baseURL, url) ? .allow : .cancel)
            return
        }
        if BackendSurface.sameOrigin(baseURL, url) {
            decisionHandler(.allow)
        } else {
            // External links (provider consoles, docs, OAuth help pages) open in the system browser.
            decisionHandler(.cancel)
            Self.openOutside(url)
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        state = .ready
        syncNavigationState(webView, loading: true)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        state = .ready
        syncNavigationState(webView, loading: false)
        // Once the loopback session token is in sessionStorage, drop the startup script.
        if injectedLoopbackScript {
            webView.configuration.userContentController.removeAllUserScripts()
            injectedLoopbackScript = false
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        handleLoadFailure(error, webView: webView)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        handleLoadFailure(error, webView: webView)
    }

    func webView(
        _ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @MainActor (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let space = challenge.protectionSpace
        if space.authenticationMethod == NSURLAuthenticationMethodClientCertificate,
           let identity, isBackendHandshake(host: space.host, port: space.port) {
            completionHandler(.useCredential, identity.credential)
            return
        }
        let (disposition, credential) = SameOriginRedirects.answer(challenge, for: nil)
        completionHandler(disposition, credential)
    }

    // MARK: - WKUIDelegate

    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let url = action.request.url, WebLink.isWeb(url) else { return nil }
        if BackendSurface.sameOrigin(baseURL, url) {
            webView.load(URLRequest(url: url))
        } else {
            Self.openOutside(url)
        }
        return nil
    }

    // MARK: - Helpers

    private func syncNavigationState(_ webView: WKWebView, loading: Bool) {
        isLoading = loading
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        let title = webView.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !title.isEmpty { pageTitle = title }
    }

    private func handleLoadFailure(_ error: any Error, webView: WKWebView) {
        syncNavigationState(webView, loading: false)
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled { return }
        if nsError.domain == "WebKitErrorDomain", nsError.code == 102 { return } // Frame load interrupted.
        // Log domain and code only: URLError descriptions can contain URLs.
        ConnectionLog.logger.error("server-web: load failed \(nsError.domain, privacy: .public) \(nsError.code, privacy: .public)")
        if state != .ready {
            state = .failed(String(localized: "Couldn't load Hermes Web on \(serverName)."))
        }
    }

    private func isBackendHandshake(host: String, port: Int) -> Bool {
        guard let expectedHost = baseURL.host()?.lowercased() else { return false }
        let expectedPort = baseURL.port ?? (baseURL.scheme?.lowercased() == "https" ? 443 : 80)
        let actualPort = port > 0 ? port : 443
        return host.lowercased() == expectedHost && actualPort == expectedPort
    }

    private static func openOutside(_ url: URL) {
        guard WebLink.isWeb(url) else { return }
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }
}
