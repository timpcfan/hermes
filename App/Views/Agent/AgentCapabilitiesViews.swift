import HermesKit
import SwiftUI

/// View Agent → Connected Apps & MCP (`AGENT-DESIGN.md` §2.3 & §3 #7).
/// Reuses existing `AppsTabSections`, `ServersTabSections`, `AppsAndToolsRouteView`, and
/// `AppsAndToolsAlerts` without modifying their internals.
struct AgentConnectedAppsView: View {
    @Bindable var model: AppsAndToolsModel
    @State private var segment: Segment = .apps

    private enum Segment: String, CaseIterable, Identifiable {
        case apps, mcp

        var id: String { rawValue }
        var title: String {
            switch self {
            case .apps: String(localized: "Apps")
            case .mcp: String(localized: "MCP")
            }
        }
    }

    var body: some View {
        Form {
            Section {
                Picker("Show", selection: $segment) {
                    ForEach(Segment.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
            }

            if !model.isOnline {
                Section {
                    OfflineNote(model: model)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
            }

            Group {
                if !model.hasLoaded && model.isOnline {
                    Section { SkeletonRows() }
                } else {
                    switch segment {
                    case .apps:
                        AppsTabSections(model: model)
                    case .mcp:
                        ServersTabSections(model: model)
                    }
                }
            }
            .disabled(!model.isOnline)
            .opacity(model.isOnline ? 1 : 0.55)
        }
        .formStyle(.grouped)
        .navigationTitle("Connected Apps & MCP")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: model.isOnline) {
            if model.isOnline && !model.hasLoaded { await model.load() }
        }
        .refreshable { await model.load() }
        .modifier(AppsAndToolsAlerts(model: model))
        .navigationDestination(item: $model.route) { route in
            AppsAndToolsRouteView(model: model, route: route, wide: false)
        }
    }
}

/// View Agent → Built-in Tools (`AGENT-DESIGN.md` §2.3 & §3 #7).
/// Reuses existing `BuiltInTabSections` and `AppsAndToolsAlerts` (which presents `ToolsetKeySheet`).
struct AgentBuiltInToolsView: View {
    @Bindable var model: AppsAndToolsModel

    var body: some View {
        Form {
            if !model.isOnline {
                Section {
                    OfflineNote(model: model)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
            }

            Group {
                if !model.hasLoaded && model.isOnline {
                    Section { SkeletonRows() }
                } else {
                    BuiltInTabSections(model: model)
                }
            }
            .disabled(!model.isOnline)
            .opacity(model.isOnline ? 1 : 0.55)
        }
        .formStyle(.grouped)
        .navigationTitle("Built-in Tools")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: model.isOnline) {
            if model.isOnline && !model.hasLoaded { await model.load() }
        }
        .refreshable { await model.load() }
        .modifier(AppsAndToolsAlerts(model: model))
    }
}

/// View Agent → Plugins (`AGENT-DESIGN.md` §2.3 & §3 #9).
/// Reuses existing `PluginsHubSections`, `AppsAndToolsRouteView`, `InstallFromGitSheet`, and
/// `PluginKeysSheet` while clarifying agent vs server-shared plugin scope.
struct AgentPluginsView: View {
    @Bindable var model: AppsAndToolsModel
    let agentTitle: String
    let serverName: String

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Installed for \(agentTitle)")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.primaryText)
                    Text("App Plugins apply to all agents on \(serverName).")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
                .padding(.vertical, 2)
            }

            if !model.isOnline {
                Section {
                    OfflineNote(model: model)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
            }

            Group {
                if let workspace = model.workspace {
                    PluginsHubSections(model: model, hub: workspace.pluginHub, compact: false)
                }
            }
            .disabled(!model.isOnline)
            .opacity(model.isOnline ? 1 : 0.55)
        }
        .formStyle(.grouped)
        .navigationTitle("Plugins")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: model.isOnline) {
            if model.isOnline {
                if !model.hasLoaded { await model.load() }
                await model.workspace?.pluginHub.loadForHub()
            }
        }
        .onDisappear {
            model.workspace?.pluginHub.hubClosed()
        }
        .refreshable {
            await model.load()
            await model.workspace?.pluginHub.loadForHub()
        }
        .modifier(AppsAndToolsAlerts(model: model))
        .navigationDestination(item: $model.route) { route in
            AppsAndToolsRouteView(model: model, route: route, wide: false)
        }
        .sheet(isPresented: $model.installsFromGit) {
            InstallFromGitSheet(model: model)
        }
        .sheet(item: $model.pluginKeysFor) { plugin in
            if let hub = model.workspace?.pluginHub {
                PluginKeysSheet(
                    hub: hub,
                    title: plugin.name,
                    envs: hub.missingKeys(plugin).compactMap(\.env),
                    profiles: [model.scopeProfile]
                )
            }
        }
    }
}
