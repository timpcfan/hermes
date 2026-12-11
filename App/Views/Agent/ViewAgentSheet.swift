import HermesKit
import SwiftUI

/// View Agent (`AGENT-DESIGN.md`): the single entry point for one Agent's (profile's) identity,
/// instructions, voice, memory, capabilities, and routines, plus links to server-scoped settings
/// in Hermes Web.
///
/// Layer 1 is the single-column Overview (`Form(.grouped)`); tapping any row pushes its Layer 2
/// subpage into the same `NavigationStack`. The target profile is locked when the sheet opens so
/// switching the Rail in the background never changes where edits land.
struct ViewAgentSheet: View {
    let workspace: BotWorkspace
    private let initialRoute: AgentRoute?

    @Environment(\.dismiss) private var dismiss
    @State private var model: AgentOverviewModel
    @State private var path: [AgentRoute] = []
    @State private var serverWebDestination: AgentServerWebDestination?
    @State private var showsManageProfiles = false
    @State private var didApplyInitialRoute = false

    init(workspace: BotWorkspace, initialProfile: String? = nil, initialRoute: AgentRoute? = nil) {
        self.workspace = workspace
        self.initialRoute = initialRoute
        let locked = AgentSheetTarget.resolveLockedProfile(explicit: initialProfile, workspace: workspace)
        _model = State(initialValue: AgentOverviewModel(workspace: workspace, targetProfile: locked))
    }

    var body: some View {
        NavigationStack(path: $path) {
            overviewForm
                .navigationTitle(model.title)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .keyboardShortcut(.cancelAction)
                    }
                }
                .navigationDestination(for: AgentRoute.self) { route in
                    subpage(for: route)
                }
        }
        .task(id: "\(model.targetProfile)#\(model.isOnline)") {
            await model.loadOverview()
        }
        .onAppear {
            guard !didApplyInitialRoute else { return }
            didApplyInitialRoute = true
            if let initialRoute {
                path = [initialRoute]
            }
        }
        .sheet(item: $serverWebDestination) { destination in
            AgentServerWebBridge.sheet(
                workspace: workspace,
                profile: model.targetProfile,
                destination: destination
            )
        }
        .sheet(isPresented: $showsManageProfiles) {
            AgentManageProfilesSheet(workspace: workspace)
        }
    }

    // MARK: - Layer 1 Overview

    private var overviewForm: some View {
        Form {
            headerSection

            if !model.isOnline {
                offlineSection
            }

            if !model.attentionItems.isEmpty {
                attentionSection
            }

            identitySection
            knowledgeSection
            capabilitiesSection
            automationSection
            manageOnServerSection
        }
        .formStyle(.grouped)
        .refreshable {
            await model.loadOverview()
        }
    }

    // MARK: Header

    private var headerSection: some View {
        Section {
            HStack(alignment: .center, spacing: 14) {
                BotFace(appearance: model.appearance, size: 48)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        agentSwitcherMenu
                        if model.isDefaultProfile {
                            TagLabel(title: String(localized: "Default"), isSmall: true)
                        }
                    }

                    HStack(spacing: 6) {
                        Text("@\(model.handle)")
                            .font(.footnote.monospaced())
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                        Text("·")
                            .font(.footnote)
                            .foregroundStyle(Theme.tertiaryText)
                        Circle()
                            .fill(model.isOnline ? Theme.success : Theme.tertiaryText)
                            .frame(width: 7, height: 7)
                            .accessibilityHidden(true)
                        Text(model.serverName)
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                    }

                    if let botModel = model.bot?.model, !botModel.isEmpty {
                        Text(botModel)
                            .font(.caption)
                            .foregroundStyle(Theme.tertiaryText)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    Button("Open Chat") {
                        openAgentChat()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .accessibilityIdentifier("agent.overview.openChat")

                    Menu {
                        overflowMenuContent
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 18, weight: .regular))
                            .foregroundStyle(Theme.secondaryText)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    #if os(macOS)
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    #endif
                    .accessibilityLabel("More actions")
                    .accessibilityIdentifier("agent.overview.more")
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var agentSwitcherMenu: some View {
        let profiles = workspace.visibleProfiles
        return Group {
            if profiles.count > 1 {
                Menu {
                    ForEach(profiles, id: \.self) { profile in
                        Button {
                            switchAgent(to: profile)
                        } label: {
                            HStack {
                                Text(displayTitle(for: profile))
                                if profile == model.targetProfile {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(model.title)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Theme.primaryText)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                #if os(macOS)
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                #endif
                .accessibilityLabel("Switch agent, current \(model.title)")
            } else {
                Text(model.title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private var overflowMenuContent: some View {
        Button("Copy @handle", systemImage: "doc.on.doc") {
            Pasteboard.copy("@\(model.handle)")
        }
        Button(hideActionLabel, systemImage: "eye.slash") {
            workspace.hideProfile(model.targetProfile)
            dismiss()
        }
        .disabled(!workspace.canHideProfile(model.targetProfile))
        Button("Manage Profiles…", systemImage: "person.2") {
            showsManageProfiles = true
        }
        Divider()
        Button("Open in Hermes Web", systemImage: "arrow.up.right.square") {
            serverWebDestination = .agentHome
        }
    }

    private var hideActionLabel: String {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
            ? String(localized: "Hide from Strip")
            : String(localized: "Hide from Rail")
        #else
        String(localized: "Hide from Rail")
        #endif
    }

    // MARK: Offline Banner

    private var offlineSection: some View {
        Section {
            HStack(spacing: 10) {
                Image(systemName: "wifi.slash")
                    .foregroundStyle(Theme.danger)
                    .accessibilityHidden(true)
                Text("\(model.serverName) is offline. Settings will update when it reconnects.")
                    .font(.footnote)
                    .foregroundStyle(Theme.primaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Retry") {
                    Task {
                        if let roster = workspace.roster {
                            roster.retryNow()
                        } else {
                            await workspace.connect()
                        }
                        await model.loadOverview()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.vertical, 2)
            .listRowBackground(Theme.dangerTint)
        }
    }

    // MARK: Conditional Needs Your Attention

    private var attentionSection: some View {
        Section("Needs your attention") {
            ForEach(model.attentionItems) { item in
                Button {
                    handleAttention(item)
                } label: {
                    HStack(spacing: 12) {
                        GlyphTile(
                            symbol: item.isDanger ? "exclamationmark.triangle.fill" : "wrench.and.screwdriver",
                            size: 30
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.body)
                                .foregroundStyle(Theme.primaryText)
                                .lineLimit(1)
                            Text(item.detail)
                                .font(.footnote)
                                .foregroundStyle(Theme.secondaryText)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 8)
                        TagLabel(
                            title: item.badge,
                            style: item.isDanger ? .danger : .warning,
                            isSmall: true
                        )
                        Image(systemName: item.kind == .missingProvider ? "arrow.up.right.square" : "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.tertiaryText)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Section 1 — Identity

    private var identitySection: some View {
        Section("Identity") {
            overviewRow(
                route: .identity,
                title: String(localized: "Identity & Look"),
                symbol: "person.crop.circle",
                subtitle: String(localized: "Name, role summary and avatar shown in chats"),
                value: model.identityValue
            )
            overviewRow(
                route: .instructions,
                title: String(localized: "Instructions"),
                symbol: "text.quote",
                subtitle: String(localized: "System prompt and persona in SOUL.md"),
                value: model.instructionsValue
            )
            overviewRow(
                route: .voice,
                title: String(localized: "Voice"),
                symbol: "waveform",
                subtitle: String(localized: "Voice for Talk calls and spoken replies"),
                value: model.voiceValue
            )
        }
        .disabled(!model.isOnline)
        .opacity(model.isOnline ? 1 : 0.55)
    }

    // MARK: Section 2 — Knowledge

    private var knowledgeSection: some View {
        Section("Knowledge") {
            overviewRow(
                route: .memory,
                title: String(localized: "Memory"),
                symbol: "brain",
                subtitle: String(localized: "What this agent remembers between chats"),
                value: model.memoryValue
            )
            Button {
                serverWebDestination = .model
            } label: {
                HStack(spacing: 12) {
                    GlyphTile(symbol: AgentServerWebDestination.model.symbol, size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(AgentServerWebDestination.model.title)
                            .font(.body)
                            .foregroundStyle(Theme.primaryText)
                            .lineLimit(1)
                        Text("Default for new chats. Switch per chat in composer.")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 8)
                    Text(modelRowValue)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                        .multilineTextAlignment(.trailing)
                    Image(systemName: "arrow.up.right.square")
                        .font(.subheadline)
                        .foregroundStyle(Theme.tertiaryText)
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("agent.row.Model")
        }
        .disabled(!model.isOnline)
        .opacity(model.isOnline ? 1 : 0.55)
    }

    private var modelRowValue: String {
        if let botModel = model.bot?.model, !botModel.isEmpty {
            return botModel
        }
        return String(localized: "Not set")
    }

    // MARK: Section 3 — Capabilities

    private var capabilitiesSection: some View {
        Section("Capabilities") {
            overviewRow(
                route: .connectedApps,
                title: String(localized: "Connected Apps & MCP"),
                symbol: "app.connected.to.app.below.fill",
                subtitle: model.connectedAppsAttentionSubtitle
                    ?? String(localized: "External apps and MCP servers it can act in"),
                value: model.connectedAppsValue,
                subtitleEmphasized: model.connectedAppsAttentionSubtitle != nil
            )
            overviewRow(
                route: .skills,
                title: String(localized: "Skills"),
                symbol: "sparkles",
                subtitle: String(localized: "Playbooks and workflows this agent follows"),
                value: model.skillsValue
            )
            overviewRow(
                route: .builtInTools,
                title: String(localized: "Built-in Tools"),
                symbol: "wrench.and.screwdriver",
                subtitle: model.builtInToolsAttentionSubtitle
                    ?? String(localized: "Web search, code execution and built-in actions"),
                value: model.builtInToolsValue,
                subtitleEmphasized: model.builtInToolsAttentionSubtitle != nil
            )
            overviewRow(
                route: .plugins,
                title: String(localized: "Plugins"),
                symbol: "puzzlepiece.extension",
                subtitle: String(localized: "Installed add-ons for this agent and shared app plugins"),
                value: model.pluginsValue
            )
            overviewRow(
                route: .websiteLogins,
                title: String(localized: "Website Logins"),
                symbol: "key.fill",
                subtitle: String(localized: "Saved logins, cards and addresses it can fill"),
                value: model.websiteLoginsValue
            )
            overviewRow(
                route: .browser,
                title: String(localized: "Browser"),
                symbol: "safari",
                subtitle: String(localized: "Where this agent opens websites for new chats"),
                value: model.browserValue
            )
        }
        .disabled(!model.isOnline)
        .opacity(model.isOnline ? 1 : 0.55)
    }

    // MARK: Section 4 — Automation

    private var automationSection: some View {
        Section("Automation") {
            overviewRow(
                route: .routines(),
                title: String(localized: "Routines"),
                symbol: "calendar.badge.clock",
                subtitle: String(localized: "Scheduled tasks this agent runs on its own"),
                value: model.routinesValue
            )
        }
        .disabled(!model.isOnline)
        .opacity(model.isOnline ? 1 : 0.55)
    }

    // MARK: Section 5 — Manage on Server (§7)

    private var manageOnServerSection: some View {
        Section {
            ForEach(AgentServerWebDestination.overviewRows) { destination in
                Button {
                    serverWebDestination = destination
                } label: {
                    HStack(spacing: 12) {
                        GlyphTile(symbol: destination.symbol, size: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(destination.title)
                                    .font(.body)
                                    .foregroundStyle(Theme.primaryText)
                                    .lineLimit(1)
                                if destination.isSharedAcrossServer {
                                    TagLabel(title: String(localized: "Shared"), isSmall: true)
                                }
                            }
                            Text(destination.subtitle(serverName: model.serverName))
                                .font(.footnote)
                                .foregroundStyle(Theme.secondaryText)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "arrow.up.right.square")
                            .font(.subheadline)
                            .foregroundStyle(Theme.tertiaryText)
                            .accessibilityHidden(true)
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("agent.serverWeb.\(destination.rawValue)")
            }
        } header: {
            Text("Manage on Server")
        } footer: {
            Text("These server settings live in Hermes Web on \(model.serverName).")
        }
    }

    // MARK: Row Helper

    private func overviewRow(
        route: AgentRoute,
        title: String,
        symbol: String,
        subtitle: String,
        value: String,
        subtitleEmphasized: Bool = false
    ) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 12) {
                GlyphTile(symbol: symbol, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(Theme.primaryText)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(subtitleEmphasized ? Theme.warning : Theme.secondaryText)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .multilineTextAlignment(.trailing)
            }
            .padding(.vertical, 2)
        }
        .accessibilityIdentifier("agent.row.\(title)")
    }

    // MARK: - Layer 2 Destinations

    @ViewBuilder
    private func subpage(for route: AgentRoute) -> some View {
        switch route {
        case .identity:
            AgentIdentityView(model: model)
        case .instructions:
            AgentInstructionsView(model: model) {
                serverWebDestination = .instructions
            }
        case .voice:
            if let voice = model.voice {
                BotVoiceView(model: voice, setup: VoiceSetup.of(workspace))
                    .task {
                        await voice.load()
                    }
            } else {
                StateMessage(
                    symbol: "waveform",
                    title: String(localized: "Voice needs Hermes Backend"),
                    message: String(localized: "Connect to \(model.serverName)'s backend to configure this agent's voice.")
                )
                .navigationTitle("Voice")
            }
        case .memory:
            MemoryView(model: model.memory)
        case .connectedApps:
            AgentConnectedAppsView(model: model.appsAndTools)
        case .skills:
            AgentSkillsView(model: model) {
                dismiss()
            }
        case .builtInTools:
            AgentBuiltInToolsView(model: model.appsAndTools)
        case .plugins:
            AgentPluginsView(
                model: model.appsAndTools,
                agentTitle: model.title,
                serverName: model.serverName
            )
        case .websiteLogins:
            PasswordsView(model: model.passwords)
        case .browser:
            BrowserSettingsView(model: model.browser)
                #if os(macOS)
                .navigationTitle("Browser")
                #endif
        case .routines(let focus):
            AgentRoutinesView(model: model, focus: focus) {
                dismiss()
            }
        }
    }

    // MARK: - Actions

    private func switchAgent(to profile: String) {
        guard profile != model.targetProfile else { return }
        path.removeAll()
        model = AgentOverviewModel(workspace: workspace, targetProfile: profile)
    }

    private func displayTitle(for profile: String) -> String {
        if let bot = workspace.roster?.bot(named: profile), !bot.title.isEmpty {
            return bot.title
        }
        return profile
    }

    private func openAgentChat() {
        let profile = model.targetProfile
        workspace.selectProfile(profile)
        if let bot = workspace.roster?.bot(named: profile) {
            workspace.pick(.bot(bot.name))
        } else {
            workspace.startNewChat()
        }
        dismiss()
    }

    private func handleAttention(_ item: AgentOverviewModel.AttentionItem) {
        switch item.kind {
        case .missingProvider:
            serverWebDestination = .aiProviders
        case .failedRoutine(let title):
            path.append(.routines(focus: title))
        case .capabilityIssue(let route):
            path.append(route)
        }
    }
}
