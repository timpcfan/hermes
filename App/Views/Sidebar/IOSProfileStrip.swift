#if os(iOS)
import HermesKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Horizontal Profile Strip (iPhone Option A, `ux-design-v4.html` Panel 5)

/// iPhone's 78 pt horizontally scrollable Profile avatar strip with dual-corner status badges
/// and drag-and-drop custom ordering persisted per gateway. Shares `ProfileAvatarView` and
/// `BotWorkspace` profile APIs with the Mac/iPad Profile Rail.
struct IOSProfileStrip: View {
    @Bindable var workspace: BotWorkspace

    @AppStorage(PreferenceKey.showsBotMainChat) private var showsBotMainChat = true
    @Environment(\.displayScale) private var displayScale

    @State private var draggingProfile: String?
    @State private var clearDragTask: Task<Void, Never>?
    @State private var selectionTick = 0

    var body: some View {
        let profiles = workspace.visibleProfiles
        let selectedProfile = workspace.selectedProfile
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(profiles, id: \.self) { profile in
                    // TODO(FIX-A): Pass `showsBotMainChat` explicitly once
                    // `BotWorkspace.profileAvatarState(for:showsBotMainChat:)` stops reading
                    // `UserDefaults` directly (F-P2-4).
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
                        clearDragTask?.cancel()
                        clearDragTask = nil
                        draggingProfile = profile
                        return NSItemProvider(object: profile as NSString)
                    }
                    .onDrop(
                        of: [.plainText],
                        delegate: IOSProfileDropDelegate(
                            target: profile,
                            dragging: $draggingProfile,
                            clearTask: $clearDragTask,
                            onMove: { source, target in
                                workspace.moveProfile(source, to: target)
                            }
                        )
                    )
                    .onDisappear {
                        if draggingProfile == profile {
                            draggingProfile = nil
                        }
                    }
                    .contextMenu {
                        reorderMenu(for: profile, in: profiles)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 4)
        }
        .frame(height: 78)
        .background(Theme.canvas)
        .onDisappear {
            clearDragTask?.cancel()
            clearDragTask = nil
            draggingProfile = nil
        }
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
                Button("Move to End", systemImage: "arrow.right.to.line") {
                    withAnimation(Theme.snappy) {
                        workspace.moveProfile(from: index, to: list.count - 1)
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
        // Keeps this profile out of the strip on this device (`docs/inbox.md` §9); it comes back
        // from Settings → Chat → Profiles.
        Divider()
        Button("Hide from Strip", systemImage: "eye.slash") {
            workspace.hideProfile(profile)
        }
        .disabled(!workspace.canHideProfile(profile))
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

    private static let pillWidth: CGFloat = 56

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: 5) {
                ProfileAvatarView(
                    profile: profile,
                    workspace: workspace,
                    state: state,
                    size: 40,
                    dotsStyle: .strip,
                    showsSelectionRing: false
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
            .padding(.horizontal, 2)
            .padding(.top, 2)
            .padding(.bottom, 5)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? Theme.rowSelected : .clear)
            )
            .overlay(alignment: .bottom) {
                if isSelected {
                    RoundedRectangle(cornerRadius: 1.25, style: .continuous)
                        .fill(Theme.link)
                        .frame(width: 24, height: 2.5)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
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
    @Binding var clearTask: Task<Void, Never>?
    let onMove: (_ source: String, _ target: String) -> Void

    func dropEntered(info: DropInfo) {
        clearTask?.cancel()
        clearTask = nil
        guard let source = dragging, source != target else { return }
        withAnimation(Theme.snappy) {
            onMove(source, target)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        clearTask?.cancel()
        clearTask = nil
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        clearTask?.cancel()
        clearTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            dragging = nil
            clearTask = nil
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        clearTask?.cancel()
        clearTask = nil
        dragging = nil
        return true
    }
}
#endif
