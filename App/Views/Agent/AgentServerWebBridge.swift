import HermesKit
import SwiftUI

/// Server-level settings destinations managed in the official Hermes Web App (`AGENT-DESIGN.md`
/// §2.3 & §7.5). View Agent never hand-crafts URLs or probes `/` itself; it delegates both to
/// Slice D's `BackendSurface` API once integrated.
enum AgentServerWebDestination: String, CaseIterable, Identifiable, Hashable {
    case aiProviders
    case chatApps
    case safetyWorkspaceLimits
    case instructions

    var id: String { rawValue }

    /// The three cross-agent / server-boundary rows listed in Overview's `Manage on Server` section.
    static let overviewRows: [AgentServerWebDestination] = [
        .aiProviders,
        .chatApps,
        .safetyWorkspaceLimits,
    ]

    var title: String {
        switch self {
        case .aiProviders: String(localized: "AI Providers & Keys")
        case .chatApps: String(localized: "Chat Apps")
        case .safetyWorkspaceLimits: String(localized: "Safety, Workspace & Limits")
        case .instructions: String(localized: "Instructions (SOUL.md)")
        }
    }

    var symbol: String {
        switch self {
        case .aiProviders: "key.icloud"
        case .chatApps: "bubble.left.and.bubble.right"
        case .safetyWorkspaceLimits: "slider.horizontal.below.rectangle"
        case .instructions: "text.quote"
        }
    }

    var isSharedAcrossServer: Bool {
        self == .aiProviders
    }

    func subtitle(serverName: String) -> String {
        switch self {
        case .aiProviders:
            String(localized: "Shared by all agents on \(serverName)")
        case .chatApps:
            String(localized: "Connect Telegram, Discord or Slack on the server")
        case .safetyWorkspaceLimits:
            String(localized: "Approval policy, working directory and runtime limits")
        case .instructions:
            String(localized: "Edit this agent's system prompt and persona in Hermes Web")
        }
    }

    /// The `tab` query parameter expected by Hermes Web App's HashRouter (`AGENT-DESIGN.md` §7.5).
    var webTab: String {
        switch self {
        case .aiProviders: "agent:providers"
        case .chatApps: "agent:messaging"
        case .safetyWorkspaceLimits: "config:safety"
        case .instructions: "agent:instructions"
        }
    }

    /// Query items forwarded verbatim to Slice D's `webappURL(base:path:query:)`.
    func query(for profile: String) -> [String: String] {
        [
            "agentProfile": profile,
            "panel": "settings",
            "tab": webTab,
        ]
    }

    /// Fallback terminal command shown under Tier C when the backend serves no Web App (`AGENT-DESIGN.md` §7.2 & §7.6).
    var fallbackCommand: String {
        switch self {
        case .aiProviders: "hermes webapp"
        case .chatApps: "hermes webapp"
        case .safetyWorkspaceLimits: "hermes webapp"
        case .instructions: "hermes webapp"
        }
    }
}

/// Placeholder surface state mirroring Slice D's `BackendSurface` (`INTERFACES.md` §2.2).
/// Replaced directly with `HermesKit.BackendSurface` once `feature/server-web` merges.
enum AgentServerSurface: Sendable, Equatable {
    case webapp
    case headless
    case unknown
}

/// Bridge between View Agent and Slice D (`feature/server-web`).
///
/// Never builds Web App URLs manually and never sends raw `GET /` probes; both live in Slice D.
@MainActor
enum AgentServerWebBridge {
    /// Detects whether the backend serves the official Hermes Web App.
    static func detectSurface(for workspace: BotWorkspace) async -> AgentServerSurface {
        guard let baseURL = workspace.bot.backend?.url else { return .unknown }
        #if os(iOS)
        // iPhone/iPad cannot reach a server's loopback address (`AGENT-DESIGN.md` §2.3 & §6.3).
        if BackendClient.isLoopbackURL(baseURL) { return .headless }
        #endif
        // TODO(server-web): 接入 detectSurface()
        _ = baseURL
        return .unknown
    }

    /// Builds the official Web App deep link via Slice D's `webappURL(base:path:query:)`.
    static func destinationURL(
        for destination: AgentServerWebDestination,
        profile: String,
        workspace: BotWorkspace
    ) -> URL? {
        guard let base = workspace.bot.backend?.url else { return nil }
        let query = destination.query(for: profile)
        // TODO(server-web): 接入 webappURL(base:path:query:)
        _ = (base, query)
        return nil
    }
}

/// Tier-C fallback sheet shown when a `Manage on Server` destination is opened on a headless
/// backend, loopback iOS link, or before Slice D's in-app WebView is wired (`AGENT-DESIGN.md` §7.2 & §7.6).
struct AgentServerWebFallbackSheet: View {
    let workspace: BotWorkspace
    let profile: String
    let destination: AgentServerWebDestination

    @Environment(\.dismiss) private var dismiss
    @State private var surface: AgentServerSurface?
    @State private var isProbing = true

    private var serverName: String { workspace.bot.name }

    private var isLoopbackOnIOS: Bool {
        #if os(iOS)
        if let url = workspace.bot.backend?.url {
            return BackendClient.isLoopbackURL(url)
        }
        #endif
        return false
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        GlyphTile(symbol: destination.symbol, size: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(destination.title)
                                .font(.headline)
                            Text(destination.subtitle(serverName: serverName))
                                .font(.footnote)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .padding(.vertical, 2)
                }

                Section {
                    if isProbing {
                        HStack(spacing: 10) {
                            Spinner(size: .small)
                            Text("Checking Hermes Web on \(serverName)…")
                                .font(.subheadline)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    } else if isLoopbackOnIOS {
                        Label {
                            Text("This connection points to localhost on another machine. Open Hermes Web directly on \(serverName) to change server settings.")
                                .font(.footnote)
                                .foregroundStyle(Theme.secondaryText)
                        } icon: {
                            Image(systemName: "network.slash")
                                .foregroundStyle(Theme.warning)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(guidanceText)
                                .font(.footnote)
                                .foregroundStyle(Theme.secondaryText)
                            SetupCommand(command: destination.fallbackCommand)
                            Text("Target agent profile: \(profile)")
                                .font(.caption)
                                .foregroundStyle(Theme.tertiaryText)
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("Hermes Web")
                } footer: {
                    Text("Headless hermes serve doesn't serve the browser Web App. Start Hermes Web or enable webapp.enabled: true in config.yaml on \(serverName).")
                }
            }
            .formStyle(.grouped)
            .navigationTitle(destination.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(width: 480).frame(minHeight: 300, idealHeight: 360)
        #else
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        #endif
        .task {
            isProbing = true
            let detected = await AgentServerWebBridge.detectSurface(for: workspace)
            surface = detected
            // TODO(server-web): when detected == .webapp and webappURL(...) returns a URL,
            // present Slice D's authenticated in-app ServerWebView here.
            _ = AgentServerWebBridge.destinationURL(for: destination, profile: profile, workspace: workspace)
            isProbing = false
        }
    }

    private var guidanceText: String {
        switch surface {
        case .headless:
            String(localized: "\(serverName) is running without Hermes Web. Start Hermes Web on the server to manage \(destination.title.lowercased()).")
        case .webapp:
            String(localized: "Open Hermes Web on \(serverName) to edit \(destination.title.lowercased()).")
        case .unknown, nil:
            String(localized: "Hermes Web isn't reachable on \(serverName) yet. Run the command below on the server to open it.")
        }
    }
}
