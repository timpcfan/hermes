import HermesKit
import SwiftUI

/// One profile at a time (`InboxScope.profile`): All Profiles, or any profile Hermes lists, one
/// without chats included. Picked, the filter turns blue. It stays visible without Bot Mode, where
/// All and the gateway's profile are the only choices and the filter changes nothing
/// (`docs/inbox.md` §10).
struct ProfileScopeFilter: View {
    @Bindable var workspace: BotWorkspace

    var body: some View {
        let picked = workspace.inboxScope.profile
        let profiles = profileChoices
        Menu {
            Picker("Profile", selection: Binding(get: { workspace.inboxScope.profile },
                                                 set: { workspace.inboxScope.profile = $0 })) {
                Text("All Profiles").tag(nil as String?)
                ForEach(profiles, id: \.self) { name in
                    Text(name).tag(Optional(name))
                }
            }
            .pickerStyle(.inline)
        } label: {
            ScopeFilterLabel(picked ?? String(localized: "All Profiles"), isActive: picked != nil)
        }
        .filterMenu(isActive: picked != nil)
        .accessibilityLabel("Profile")
        .accessibilityValue(picked ?? String(localized: "All Profiles"))
        .accessibilityIdentifier("chat.profileFilter")
    }

    /// The profiles the filter offers: Hermes' whole list once the roster has it, else the
    /// profiles the chats come from (`ProfileRows.filterChoices`). The chats are read only without
    /// Hermes' list, so a refresh of the list doesn't redraw the header.
    private var profileChoices: [String] {
        let listed = workspace.roster.flatMap { $0.hasLoaded ? $0.profiles.map(\.name) : nil }
        return ProfileRows.filterChoices(listed: listed, rows: listed == nil ? workspace.allSessions : [],
                                         home: workspace.bot.profileName, picked: workspace.inboxScope.profile)
    }
}

/// The source groups the list holds (`InboxScope.hiddenSources`), and Unread and Needs You, which
/// narrow Main. Any of them changed, the filter turns blue: the list says it is narrowed without a
/// line above it (`docs/inbox.md` §10).
struct SourceScopeFilter: View {
    @Bindable var workspace: BotWorkspace

    var body: some View {
        let scope = workspace.inboxScope
        let words = scope.sourceLabelParts.map(\.title)
        Menu {
            Section {
                ForEach(InboxSourceGroup.allCases, id: \.self) { group in
                    Toggle(isOn: Binding {
                        workspace.inboxScope.shows(group)
                    } set: { shown in
                        workspace.inboxScope.set(group, shown: shown)
                    }) {
                        Label(group.title, systemImage: group.symbol)
                    }
                }
            }
            Section("Only") {
                Toggle("Unread", isOn: $workspace.inboxScope.unreadOnly)
                Toggle("Needs You", isOn: $workspace.inboxScope.needsYouOnly)
            }
            if !scope.isStandard {
                Section {
                    Button("Show Everything", systemImage: "line.3.horizontal.decrease.circle") {
                        workspace.inboxScope = .standard
                    }
                }
            }
        } label: {
            ScopeFilterLabel(words.joined(separator: " · "), isActive: !scope.sourceChanges.isEmpty)
        }
        .filterMenu(isActive: !scope.sourceChanges.isEmpty)
        .accessibilityLabel("Sources")
        .accessibilityValue(words.joined(separator: ", "))
        .accessibilityIdentifier("chat.sourceFilter")
    }
}

/// A filter's current choice and the chevron that says it opens a menu.
private struct ScopeFilterLabel: View {
    let text: String
    #if os(macOS)
    let isActive: Bool
    #endif

    init(_ text: String, isActive: Bool = false) {
        self.text = text
        #if os(macOS)
        self.isActive = isActive
        #endif
    }

    var body: some View {
        HStack(spacing: 4) {
            Text(text)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .imageScale(.small)
                .accessibilityHidden(true)
        }
        #if os(macOS)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(isActive ? Theme.link : Theme.secondaryText)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(isActive ? Theme.infoTint : Theme.controlFill, in: Capsule())
        .contentShape(Capsule())
        #endif
    }
}

extension View {
    /// The two scope filters: the system's bordered capsule, in the quiet colour, or tinted blue
    /// while it narrows the list (`docs/inbox.md` §10).
    fileprivate func filterMenu(isActive: Bool) -> some View {
        #if os(macOS)
        // AppKit's bordered menu button ignores `.tint`, so macOS draws the capsule fill and blue
        // active tint directly on `ScopeFilterLabel`.
        menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
        #else
        menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .tint(isActive ? Theme.link : Theme.secondaryText)
        #endif
    }
}
