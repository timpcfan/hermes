import HermesKit
import SwiftUI

extension View {
    /// Presents the official Hermes Web App (or its Tier-C fallback guidance) in a sheet whenever
    /// `item` is non-nil (`AGENT-DESIGN.md` §7).
    func serverWebSheet(item: Binding<ServerWebDestination?>, workspace: BotWorkspace) -> some View {
        sheet(item: item) { destination in
            ServerWebSheet(workspace: workspace, destination: destination)
        }
    }
}

/// In-app sheet hosting the official Hermes Web App with pre-injected credentials (A1/A2) or
/// Tier-C copyable command guidance when the backend does not expose the Web App.
struct ServerWebSheet: View {
    let gatewayID: UUID
    let serverName: String
    let backend: BackendClient?
    let access: GatewayAccess?
    let identity: ClientIdentity?
    let bot: BotConfiguration?
    let destination: ServerWebDestination
    let onSessionInvalidated: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app: AppModel?
    @State private var controller: ServerWebController?

    init(
        gatewayID: UUID,
        serverName: String,
        backend: BackendClient?,
        access: GatewayAccess? = nil,
        identity: ClientIdentity? = nil,
        destination: ServerWebDestination,
        onSessionInvalidated: (() -> Void)? = nil
    ) {
        self.gatewayID = gatewayID
        self.serverName = serverName
        self.backend = backend
        self.access = access
        self.identity = identity
        self.bot = nil
        self.destination = destination
        self.onSessionInvalidated = onSessionInvalidated
    }

    init(workspace: BotWorkspace, destination: ServerWebDestination, identity: ClientIdentity? = nil) {
        self.gatewayID = workspace.bot.id
        self.serverName = workspace.bot.name
        self.backend = workspace.roster?.backendClient
        self.access = workspace.bot.access
        self.identity = identity
        self.bot = workspace.bot
        self.destination = destination
        self.onSessionInvalidated = {
            Task { await workspace.connect() }
        }
    }

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.sheetBackground)
                .navigationTitle(controller?.pageTitle ?? destination.title)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    if let controller, controller.state == .ready || controller.state == .loading {
                        ToolbarItemGroup(placement: .automatic) {
                            if controller.canGoBack {
                                Button {
                                    controller.goBack()
                                } label: {
                                    Image(systemName: "chevron.backward")
                                }
                                .accessibilityLabel(Text("Back"))
                            }
                            if controller.canGoForward {
                                Button {
                                    controller.goForward()
                                } label: {
                                    Image(systemName: "chevron.forward")
                                }
                                .accessibilityLabel(Text("Forward"))
                            }
                            Button {
                                controller.reload()
                            } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                            .keyboardShortcut("r", modifiers: .command)
                            .accessibilityLabel(Text("Reload"))
                        }
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                            .keyboardShortcut(.cancelAction)
                    }
                }
        }
        #if os(macOS)
        .frame(minWidth: 680, idealWidth: 960, minHeight: 560, idealHeight: 720)
        #endif
        .task {
            guard controller == nil, let backend else { return }
            let resolvedIdentity = identity ?? bot.flatMap { app?.clientIdentity(for: $0) }
            let next = ServerWebController(
                gatewayID: gatewayID,
                serverName: serverName,
                backend: backend,
                access: access,
                identity: resolvedIdentity,
                destination: destination,
                onSessionInvalidated: onSessionInvalidated
            )
            controller = next
            next.start()
        }
        .onDisappear {
            controller?.tearDown()
        }
    }

    @ViewBuilder
    private var content: some View {
        if backend == nil {
            ServerWebFallbackView(
                fallback: ServerWebFallback.make(for: .unknownSurface, serverName: serverName)
            )
        } else if let controller {
            switch controller.state {
            case .probing:
                VStack(spacing: 12) {
                    Spinner()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .loading, .ready:
                ZStack {
                    if let webView = controller.webView {
                        WebViewHost(webView: webView)
                            .opacity(controller.state == .ready ? 1 : 0)
                    }
                    if controller.state != .ready {
                        Spinner()
                    }
                }
            case .fallback(let fallback):
                ServerWebFallbackView(
                    fallback: fallback,
                    onRetry: fallback.canRetry ? { controller.retry() } : nil
                )
            case .failed(let message):
                VStack(spacing: 14) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 32, weight: .regular))
                        .foregroundStyle(Theme.secondaryText)
                        .accessibilityHidden(true)
                    Text(message)
                        .font(.headline)
                        .foregroundStyle(Theme.primaryText)
                        .multilineTextAlignment(.center)
                    Button("Try Again") { controller.retry() }
                        .cardButton()
                }
                .padding(24)
                .frame(maxWidth: 420)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            Spinner()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Tier-C degradation view: plain explanation + copyable command, never a broken 404 link.
struct ServerWebFallbackView: View {
    let fallback: ServerWebFallback
    var primaryActionTitle: String?
    var primaryAction: (() -> Void)?
    var onRetry: (() -> Void)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Image(systemName: symbolName)
                        .font(.title3)
                        .foregroundStyle(Theme.secondaryText)
                        .accessibilityHidden(true)
                    Text(fallback.title)
                        .font(.headline)
                        .foregroundStyle(Theme.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(fallback.message)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                if let command = fallback.command, !command.isEmpty {
                    SetupCommand(command: command)
                }

                HStack(spacing: 12) {
                    if let primaryActionTitle, let primaryAction {
                        Button(primaryActionTitle, action: primaryAction)
                            .inkFilledButton()
                    }
                    if let onRetry {
                        Button("Check Again", action: onRetry)
                            .cardButton()
                    }
                }
                .padding(.top, 4)
            }
            .padding(24)
            .frame(maxWidth: 520, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private var symbolName: String {
        switch fallback.reason {
        case .headless: "terminal"
        case .sessionTokenGated: "key.horizontal"
        case .serviceTokenAccess: "lock.shield"
        case .iosLoopback: "desktopcomputer"
        case .signInRequired: "person.badge.key"
        case .unknownSurface: "exclamationmark.triangle"
        }
    }
}

/// Surface-aware guidance sheet shown from `ChatScreen` when a pure-backend connection
/// (`baseURL == nil`) hits an access-gateway sign-in refusal, preventing an empty
/// `AccessSignInSheet` (`ChatScreen.swift:1217`).
struct ServerWebAccessGuidanceSheet: View {
    let workspace: BotWorkspace
    let refusal: AccessRefusal
    let openAccessSettings: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var surface: BackendSurface?
    @State private var isProbing = true

    var body: some View {
        NavigationStack {
            Group {
                if isProbing {
                    VStack(spacing: 12) {
                        Spinner()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ServerWebFallbackView(
                        fallback: guidanceFallback,
                        primaryActionTitle: String(localized: "Open Access Settings"),
                        primaryAction: {
                            dismiss()
                            openAccessSettings()
                        },
                        onRetry: {
                            Task { await probe(forceRefresh: true) }
                        }
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.sheetBackground)
            .navigationTitle(workspace.bot.name)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 520, minHeight: 320, idealHeight: 380)
        #endif
        .task {
            await probe(forceRefresh: false)
        }
    }

    private var guidanceFallback: ServerWebFallback {
        let name = workspace.bot.name
        switch surface ?? .unknown {
        case .headless:
            return ServerWebFallback(
                reason: .headless,
                title: refusal.title(gateway: name),
                message: String(localized: "\(name) is connected directly to a headless backend (`hermes serve`) with no web sign-in page here. Update Access settings for this server, or launch Hermes Web on the host."),
                command: "hermes webapp",
                canRetry: true
            )
        case .webapp:
            return ServerWebFallback(
                reason: .signInRequired,
                title: refusal.title(gateway: name),
                message: String(localized: "An access gateway stands in front of \(name)'s web app. Open Access settings to sign in or update access credentials for this server."),
                command: "hermes webapp",
                canRetry: true
            )
        case .unknown:
            return ServerWebFallback(
                reason: .unknownSurface,
                title: refusal.title(gateway: name),
                message: String(localized: "\(refusal.detail(gateway: name)) Open Access settings to sign in again or check your proxy configuration."),
                command: "hermes webapp",
                canRetry: true
            )
        }
    }

    private func probe(forceRefresh: Bool) async {
        isProbing = true
        defer { isProbing = false }
        if let client = workspace.roster?.backendClient {
            surface = await client.detectSurface(forceRefresh: forceRefresh)
        } else if let backendURL = workspace.bot.backend?.url {
            let probeClient = BackendClient(baseURL: backendURL, credential: nil)
            surface = await probeClient.detectSurface(forceRefresh: forceRefresh)
        } else {
            surface = .unknown
        }
    }
}
