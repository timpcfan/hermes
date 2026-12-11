import HermesKit
import SwiftUI

/// Server-level settings destinations managed in the official Hermes Web App (`AGENT-DESIGN.md`
/// §2.3 & §7.5). View Agent never hand-crafts URLs or probes `/` itself; it delegates both to
/// Slice D's `BackendSurface` and `BackendClient` APIs.
enum AgentServerWebDestination: String, CaseIterable, Identifiable, Hashable {
    case aiProviders
    case chatApps
    case safetyWorkspaceLimits
    case instructions
    case model
    case agentHome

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
        case .model: String(localized: "Model")
        case .agentHome: String(localized: "Agent Settings")
        }
    }

    var symbol: String {
        switch self {
        case .aiProviders: "key.icloud"
        case .chatApps: "bubble.left.and.bubble.right"
        case .safetyWorkspaceLimits: "slider.horizontal.below.rectangle"
        case .instructions: "text.quote"
        case .model: "cpu"
        case .agentHome: "arrow.up.right.square"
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
        case .model:
            String(localized: "Default for new chats. Switch per chat in composer.")
        case .agentHome:
            String(localized: "This agent's full settings page in Hermes Web")
        }
    }

    /// Maps this View Agent destination to Slice D's `ServerWebDestination` (`BackendSurface.swift`).
    func serverWebDestination(for profile: String) -> ServerWebDestination {
        let trimmed = profile.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = trimmed.isEmpty ? nil : trimmed
        switch self {
        case .aiProviders:
            return .providers(profile: target)
        case .chatApps:
            return .messaging(profile: target)
        case .safetyWorkspaceLimits:
            return .safety(profile: target)
        case .instructions:
            return .settings(tab: "agent:instructions", agentProfile: target, title: title)
        case .model:
            return .settings(
                tab: "config:model",
                agentProfile: target,
                full: true,
                title: title,
                connection: "local"
            )
        case .agentHome:
            // The agent's own settings landing page — no `tab`, so Hermes Web opens its
            // default agent view for this profile.
            var query: [String: String] = ["connection": "local"]
            if let target { query["agentProfile"] = target }
            return ServerWebDestination(title: title, path: "/settings", query: query)
        }
    }
}

/// Bridge between View Agent and Slice D (`ServerWebSheet`, `BackendSurface`, `BackendClient`).
///
/// Delegates surface probing to `BackendClient.detectSurface(forceRefresh:)` (which sends an
/// unauthenticated `GET` to `BackendSurface.probeURL(for:)` with `Accept: text/html`, classifies
/// via `BackendSurface.classify(...)`, and caches conclusive results per connection), deep links
/// to `BackendSurface.webappURL(base:path:query:)`, and in-app presentation (A1/A2/Tier-C fallback)
/// to `ServerWebSheet`.
@MainActor
enum AgentServerWebBridge {
    /// Detects whether the backend serves the official Hermes Web App via Slice D's probe and
    /// `BackendSurface.classify(...)`.
    static func detectSurface(for workspace: BotWorkspace, forceRefresh: Bool = false) async -> BackendSurface {
        guard let baseURL = workspace.bot.backend?.url else { return .unknown }
        #if os(iOS)
        // iPhone/iPad cannot reach a server's loopback address (`AGENT-DESIGN.md` §2.3 & §6.3).
        if BackendClient.isLoopbackURL(baseURL) { return .headless }
        #endif
        if let client = workspace.roster?.backendClient {
            return await client.detectSurface(forceRefresh: forceRefresh)
        }
        let probeClient = BackendClient(baseURL: baseURL, credential: nil)
        return await probeClient.detectSurface(forceRefresh: forceRefresh)
    }

    /// Builds the official Web App deep link via Slice D's `BackendSurface.webappURL(base:path:query:)`.
    static func destinationURL(
        for destination: AgentServerWebDestination,
        profile: String,
        workspace: BotWorkspace
    ) -> URL? {
        guard let base = workspace.bot.backend?.url else { return nil }
        let mapped = destination.serverWebDestination(for: profile)
        return BackendSurface.webappURL(base: base, path: mapped.path, query: mapped.query)
    }

    /// Presents Slice D's `ServerWebSheet` for `destination` locked to `profile`.
    /// `ServerWebSheet` handles surface probing, A1 cookie injection, A2 loopback `sessionStorage`
    /// injection, and Tier-C fallback (`headless`, `sessionTokenGated`, `serviceTokenAccess`,
    /// `iosLoopback`, `signInRequired`, `unknownSurface`) per `AGENT-DESIGN.md` §7.2.
    static func sheet(
        workspace: BotWorkspace,
        profile: String,
        destination: AgentServerWebDestination
    ) -> ServerWebSheet {
        ServerWebSheet(
            workspace: workspace,
            destination: destination.serverWebDestination(for: profile)
        )
    }
}
