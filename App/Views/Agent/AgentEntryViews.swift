import HermesKit
import SwiftUI

/// Presents View Agent in its standard platform container (`AGENT-DESIGN.md` §6.1):
/// - Mac: centered sheet `680 pt` wide × `640 pt` ideal height (min `520 pt`)
/// - iPad / iPhone: `.sheet` with `.presentationDetents([.large])`
struct AgentSheetModifier: ViewModifier {
    let workspace: BotWorkspace
    @Binding var target: AgentSheetTarget?

    func body(content: Content) -> some View {
        content.sheet(item: $target) { item in
            ViewAgentSheet(
                workspace: workspace,
                initialProfile: item.profile,
                initialRoute: item.initialRoute
            )
            #if os(macOS)
            .frame(width: 680)
            .frame(minHeight: 520, idealHeight: 640)
            #else
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            #endif
        }
    }
}

extension View {
    func agentSheet(workspace: BotWorkspace, target: Binding<AgentSheetTarget?>) -> some View {
        modifier(AgentSheetModifier(workspace: workspace, target: target))
    }
}

/// Modal sheet to hide or restore profiles in the Rail / Strip on this device (`VERDICT.md` #23).
/// Reuses `ProfilesSettingsSection` directly without duplicating its persistence logic.
struct AgentManageProfilesSheet: View {
    let workspace: BotWorkspace
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                ProfilesSettingsSection(workspace: workspace, showsHeader: false)
            }
            .formStyle(.grouped)
            .navigationTitle("Manage Profiles")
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
        .frame(width: 460).frame(minHeight: 320, idealHeight: 420)
        #else
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #endif
    }
}

#if os(iOS)
/// Drop-in 1-tap header title button for iPhone's Chats tab (`IOSChatList.swift:128-133`,
/// `AGENT-DESIGN.md` §6.2). Tapping the selected profile's large title opens View Agent locked to
/// that profile.
struct IOSAgentHeaderTitleButton: View {
    let workspace: BotWorkspace
    @State private var agentTarget: AgentSheetTarget?

    private var selectedProfile: String {
        workspace.selectedProfile
    }

    var body: some View {
        Button {
            let locked = AgentSheetTarget.resolveLockedProfile(explicit: selectedProfile, workspace: workspace)
            agentTarget = AgentSheetTarget(profile: locked)
        } label: {
            HStack(spacing: 4) {
                Text(selectedProfile)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
        .accessibilityHint("View Agent settings")
        .accessibilityIdentifier("chat.header.viewAgent")
        .agentSheet(workspace: workspace, target: $agentTarget)
    }
}
#endif
