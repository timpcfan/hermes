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
    @Environment(WindowRouter.self) private var router: WindowRouter?

    @State private var draggingProfile: String?
    @State private var clearDragTask: Task<Void, Never>?
    @State private var selectionTick = 0
    @State private var agentSheetTarget: AgentSheetTarget?
    @State private var showsManageProfiles = false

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
                        profileMenu(for: profile)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 4)
        }
        .frame(height: 78)
        .background(Theme.canvas)
        // The chats list drags vertical pans that begin anywhere inside this strip — as a
        // finger slides down from a profile the list scrolls and the pull-to-refresh spinner
        // shows (issue #1). Consume those pans here so only horizontal pans remain: the
        // strip still scrolls sideways, drag-and-drop reordering keeps its long-press, and
        // a vertical pan that starts in the list body still scrolls and refreshes.
        .modifier(ProfileStripPanBlocker())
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
        .agentSheet(workspace: workspace, target: $agentSheetTarget)
        .sheet(isPresented: $showsManageProfiles) {
            AgentManageProfilesSheet(workspace: workspace)
        }
        .onReceive(NotificationCenter.default.publisher(for: AgentSheetRequest.notification)) { note in
            guard let target = (note.object as? AgentSheetRequest)?.claim(botID: workspace.bot.id, windowID: router?.windowID) else { return }
            agentSheetTarget = target
        }
    }

    @ViewBuilder
    private func profileMenu(for profile: String) -> some View {
        Button("View Agent…", systemImage: "person.text.rectangle") {
            agentSheetTarget = AgentSheetTarget(profile: profile)
        }
        if let bot = workspace.roster?.bot(named: profile) {
            Button("Open Bot Chat", systemImage: "bubble.left") {
                workspace.selectProfile(profile)
                workspace.pick(.bot(bot.name))
            }
        }
        Button("New Chat in \(profile)", systemImage: "square.and.pencil") {
            workspace.selectProfile(profile)
            workspace.startNewChat(in: profile)
        }
        Divider()
        // Keeps this profile out of the strip on this device (`docs/inbox.md` §9). The strip
        // always keeps one, so the last one showing has nothing to hide to.
        Button("Hide \(profile) from Strip", systemImage: "eye.slash") {
            workspace.hideProfile(profile)
        }
        .disabled(!workspace.canHideProfile(profile))
        Button("Manage Profiles…", systemImage: "person.2") {
            showsManageProfiles = true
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

// MARK: - Vertical Pan Blocker (issue #1)

/// Consumes vertical pans that begin inside the profile strip, so the chats list behind the
/// strip neither scrolls nor pulls to refresh from a swipe starting on a profile. The blocker
/// recognises every pan (horizontal pans are ignored) and requires the list's pan to fail —
/// SwiftUI's `ScrollView` pan is a sub-gesture that would otherwise grab the touch first.
/// Horizontal pans still scroll the strip itself: the blocker never waits on them, and a pan
/// that begins already horizontal is left untouched from the start.
private struct ProfileStripPanBlocker: ViewModifier {
    func body(content: Content) -> some View {
#if os(iOS)
        content.background(ProfileStripPanBlockerHost())
#else
        content
#endif
    }
}

#if os(iOS)
private struct ProfileStripPanBlockerHost: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let host = BlockerView()
        let blocker = UIPanGestureRecognizer(target: host, action: #selector(BlockerView.block))
        blocker.minimumNumberOfTouches = 1
        blocker.maximumNumberOfTouches = 1
        blocker.delegate = host
        host.addGestureRecognizer(blocker)
        host.blocker = blocker
        return host
    }

    func updateUIView(_ uiView: UIView, context: Context) {}

    private final class BlockerView: UIView, UIGestureRecognizerDelegate {
        weak var blocker: UIPanGestureRecognizer?

        @objc func block() {}

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // Horizontal pans scroll the strip itself; every other pan (either vertical
            // direction, a one-finger swipe down or up) is ours to consume.
            guard gestureRecognizer === blocker, let blocker else { return false }
            let translation = blocker.translation(in: self)
            return abs(translation.x) > abs(translation.y)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            gestureRecognizer === blocker && otherGestureRecognizer is UIPanGestureRecognizer
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }
    }
}
#endif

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
