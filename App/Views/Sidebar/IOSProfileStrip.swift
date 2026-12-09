#if os(iOS)
import HermesKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Horizontal Profile Strip (iPhone Option A, `ux-design-v4.html` Panel 5)

/// iPhone's 74 pt horizontally scrollable Profile avatar strip with dual-corner status badges
/// and drag-and-drop custom ordering persisted per gateway. Shares `ProfileAvatarView` and
/// `BotWorkspace` profile APIs with the Mac/iPad Profile Rail.
struct IOSProfileStrip: View {
    @Bindable var workspace: BotWorkspace

    @AppStorage(PreferenceKey.showsBotMainChat) private var showsBotMainChat = true
    @Environment(\.displayScale) private var displayScale

    @State private var draggingProfile: String?
    @State private var selectionTick = 0

    var body: some View {
        let profiles = workspace.orderedProfiles
        let selectedProfile = workspace.selectedProfile
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(profiles, id: \.self) { profile in
                    let _ = showsBotMainChat
                    let state = workspace.profileAvatarState(for: profile)
                    IOSProfilePill(
                        profile: profile,
                        workspace: workspace,
                        state: state,
                        isSelected: profile == selectedProfile,
                        isDragging: draggingProfile == profile,
                        onSelect: {
                            workspace.selectProfile(profile)
                            selectionTick += 1
                        }
                    )
                    .onDrag {
                        draggingProfile = profile
                        return NSItemProvider(object: profile as NSString)
                    }
                    .onDrop(
                        of: [.plainText],
                        delegate: IOSProfileDropDelegate(
                            target: profile,
                            dragging: $draggingProfile,
                            onMove: { source, target in
                                workspace.moveProfile(source, to: target)
                            }
                        )
                    )
                    .contextMenu {
                        reorderMenu(for: profile, in: profiles)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 4)
            .padding(.bottom, 4)
        }
        .frame(height: 74)
        .background(Theme.canvas)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Theme.hairline)
                .frame(height: 1 / max(displayScale, 1))
                .accessibilityHidden(true)
        }
        .sensoryFeedback(.selection, trigger: selectionTick)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Profiles")
    }

    @ViewBuilder
    private func reorderMenu(for profile: String, in list: [String]) -> some View {
        if let index = list.firstIndex(of: profile), list.count > 1 {
            if index > 0 {
                Button("Move Left", systemImage: "arrow.left") {
                    withAnimation(Theme.snappy) {
                        workspace.moveProfile(from: index, to: index - 1)
                    }
                }
                Button("Move to Front", systemImage: "arrow.left.to.line") {
                    withAnimation(Theme.snappy) {
                        workspace.moveProfile(from: index, to: 0)
                    }
                }
            }
            if index < list.count - 1 {
                Button("Move Right", systemImage: "arrow.right") {
                    withAnimation(Theme.snappy) {
                        workspace.moveProfile(from: index, to: index + 1)
                    }
                }
            }
            if workspace.hasCustomProfileRailOrder {
                Divider()
                Button("Reset Order", systemImage: "arrow.counterclockwise") {
                    withAnimation(Theme.snappy) {
                        workspace.resetProfileRailOrder()
                    }
                }
            }
        }
    }
}

// MARK: - Profile Pill Item

private struct IOSProfilePill: View {
    let profile: String
    let workspace: BotWorkspace
    let state: ProfileAvatarState
    let isSelected: Bool
    let isDragging: Bool
    let onSelect: () -> Void

    private static let pillWidth: CGFloat = 54

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: 1) {
                ProfileAvatarView(
                    profile: profile,
                    workspace: workspace,
                    state: state,
                    size: 40,
                    cutoutColor: Theme.canvas,
                    dotsStyle: .strip,
                    showsSelectionRing: isSelected
                )
                Text(profile)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Theme.primaryText : Theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: Self.pillWidth)
                    .opacity(state.isOffline ? 0.6 : 1)
            }
            .frame(width: Self.pillWidth)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isDragging ? 0.55 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("profileStrip.\(profile)")
    }

    private var spokenLabel: String {
        var parts = [profile]
        if state.isOffline {
            parts.append(String(localized: "offline"))
        }
        switch state.corner {
        case .needsYou:
            parts.append(String(localized: "needs you"))
        case .failed:
            parts.append(String(localized: "failed"))
        case .unread(let count):
            parts.append(count == 1 ? String(localized: "1 unread") : String(localized: "\(count) unread"))
        case .mutedUnread(let count):
            parts.append(count == 1 ? String(localized: "1 muted unread") : String(localized: "\(count) muted unread"))
        case .none:
            break
        }
        switch state.work {
        case .working:
            parts.append(String(localized: "working"))
        case .backgroundOnly:
            parts.append(String(localized: "background task running"))
        case .idle:
            break
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Drag-and-drop reordering delegate

private struct IOSProfileDropDelegate: DropDelegate {
    let target: String
    @Binding var dragging: String?
    let onMove: (_ source: String, _ target: String) -> Void

    func dropEntered(info: DropInfo) {
        guard let source = dragging, source != target else { return }
        withAnimation(Theme.snappy) {
            onMove(source, target)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}
#endif
