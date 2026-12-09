import HermesKit
import SwiftUI

// MARK: - Filters

/// The compact iPhone bottom bar's filter menu (`docs/inbox.md` §5): the sources it holds, the
/// states that narrow Main, Hide Empty Chats, then Mark All as Read and Show Everything. Kept per
/// gateway.
struct InboxFilterMenuContent: View {
    @Bindable var workspace: BotWorkspace

    var body: some View {
        let counts = workspace.stateCounts()
        Section("Sources") {
            ForEach(InboxSourceGroup.allCases, id: \.self) { group in
                Toggle(isOn: source(group)) {
                    Label(group.title, systemImage: group.symbol)
                }
            }
        }
        Section("Only") {
            Toggle(isOn: $workspace.inboxScope.unreadOnly) {
                Text("Unread")
                if counts.unread > 0 { Text("\(counts.unread)") }
            }
            Toggle(isOn: $workspace.inboxScope.needsYouOnly) {
                Text("Needs You")
                if counts.needsYou > 0 { Text("\(counts.needsYou)") }
            }
        }
        Section {
            Toggle("Hide Empty Chats", isOn: $workspace.inboxScope.hidesEmpty)
        }
        Section {
            Button("Mark All as Read", systemImage: "envelope.open") {
                Task { await workspace.unread.markAllRead(workspace.unreadChatKeys) }
            }
            .disabled(counts.unread == 0)
            if !workspace.inboxScope.isFilterStandard {
                Button("Show Everything", systemImage: "line.3.horizontal.decrease.circle") {
                    workspace.inboxScope.resetFiltersKeepingProfile()
                }
            }
        }
    }

    private func source(_ group: InboxSourceGroup) -> Binding<Bool> {
        Binding {
            workspace.inboxScope.shows(group)
        } set: { shown in
            workspace.inboxScope.set(group, shown: shown)
        }
    }
}

/// The filter button: active only when non-profile filters (Sources / Only / Hide Empty) differ
/// from the standard filter. In the Mac/iPad sidebar header (`isSidebarIcon: true`), draws as a
/// unified 28×28 rounded icon button with blue tint and top-right indicator dot while active.
struct InboxFilterButton: View {
    @Bindable var workspace: BotWorkspace
    var isSidebarIcon = false
    @State private var isHovered = false

    var body: some View {
        let scope = workspace.inboxScope
        let isActive = !scope.isFilterStandard
        if isSidebarIcon {
            Menu {
                InboxFilterMenuContent(workspace: workspace)
            } label: {
                Image(systemName: isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(isActive ? Theme.link : (isHovered ? Theme.primaryText : Theme.secondaryText))
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isActive ? Theme.infoTint : (isHovered ? Theme.rowHover : .clear))
                    )
                    .overlay(alignment: .topTrailing) {
                        if isActive {
                            Circle()
                                .fill(Theme.link)
                                .frame(width: 5, height: 5)
                                .padding(4)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .help(isActive ? scope.filterSummary : String(localized: "Filter"))
            .accessibilityLabel("Filter")
            .accessibilityValue(isActive ? scope.filterSummary : String(localized: "Everything"))
            .accessibilityIdentifier("inbox.filter")
        } else {
            Menu {
                InboxFilterMenuContent(workspace: workspace)
            } label: {
                Label("Filter", systemImage: isActive
                      ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
            }
            .accessibilityLabel("Filter")
            .accessibilityValue(isActive ? scope.filterSummary : String(localized: "Everything"))
            .accessibilityIdentifier("inbox.filter")
        }
    }
}

/// A filter with nothing in it (`caughtUp`), centred in the free space: Unread or Needs You with no
/// chat in that state, or sources that hold no chat (`docs/inbox.md` §5).
struct CaughtUpState: View {
    private let symbol: String
    private let title: String
    private let message: String

    /// Unread or Needs You narrowed everything away.
    init(scope: InboxScope) {
        symbol = "checkmark.circle.fill"
        if scope.needsYouOnly, !scope.unreadOnly {
            title = String(localized: "Nothing needs you")
            message = String(localized: "Hermes isn’t waiting on you in any chat.")
        } else {
            title = String(localized: "You’re all caught up")
            message = String(localized: "Nothing unread in your chats.")
        }
    }

    /// The profile picked on iPhone has no chat yet: Hermes lists every profile there, one without
    /// chats included (`docs/inbox.md` §10).
    init(profile: String) {
        symbol = "bubble.left.and.bubble.right"
        title = String(localized: "No chats in \(profile)")
        message = String(localized: "Chats in this profile show up here.")
    }

    /// The sources picked hold no chat.
    init(sources: Void) {
        symbol = "line.3.horizontal.decrease.circle"
        title = String(localized: "No chats from these sources")
        message = String(localized: "Pick more sources in Filter, or show everything.")
    }

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 30))
                .foregroundStyle(Theme.tertiaryText)
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
                .foregroundStyle(Theme.primaryText)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Menus

/// Mute ▸ For 1 Hour, For 8 Hours, For 1 Week, Until I Turn It Back On; or Unmute
/// (`docs/inbox.md` §1 Muting).
struct MuteMenu: View {
    let unread: UnreadStore
    let key: String

    var body: some View {
        if let end = unread.mutes.end(of: key) {
            Button(end == .distantFuture ? String(localized: "Unmute") : String(localized: "Unmute (until \(end.formatted(date: .omitted, time: .shortened)))"),
                   systemImage: "bell") {
                unread.unmute(key)
            }
        } else {
            Menu("Mute", systemImage: "bell.slash") {
                Button("For 1 Hour") { unread.mute(key, for: .hour) }
                Button("For 8 Hours") { unread.mute(key, for: .eightHours) }
                Button("For 1 Week") { unread.mute(key, for: .week) }
                Button("Until I Turn It Back On") { unread.mute(key, for: .untilTurnedOff) }
            }
        }
    }
}

/// "Settled “Release notes”  Undo" at the foot of the list, for 5 seconds (`docs/inbox.md` §5).
struct ArchivedToast: ViewModifier {
    @Bindable var workspace: BotWorkspace
    /// Room left below it: the chat list's bottom bar.
    var bottomPadding: CGFloat = 64
    let onError: (HermesError) -> Void

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let session = workspace.recentlyArchived {
                HStack(spacing: 12) {
                    Text("Settled “\(session.displayTitle)”")
                        .font(.subheadline)
                        .foregroundStyle(Theme.primaryText)
                        .lineLimit(1)
                    Button("Undo") {
                        Task {
                            do {
                                try await workspace.unarchive(session)
                            } catch {
                                onError(error as? HermesError ?? .invalidResponse(error.localizedDescription))
                            }
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.primaryText)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Theme.sheetCell, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.hairline))
                .shadow(color: Theme.shadow, radius: 12, y: 4)
                .padding(.horizontal, 16)
                .padding(.bottom, bottomPadding)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: session.stableID) {
                    AccessibilityNotification.Announcement(String(localized: "Settled \(session.displayTitle)")).post()
                    try? await Task.sleep(for: .seconds(5))
                    if workspace.recentlyArchived?.stableID == session.stableID {
                        withAnimation(Theme.snappy) { workspace.recentlyArchived = nil }
                    }
                }
            }
        }
        .animation(Theme.snappy, value: workspace.recentlyArchived?.stableID)
    }
}

#if os(iOS)
/// A pan that begins only when the finger moves more sideways than up or down (`SidewaysSwipe`),
/// so vertical drags stay the list's or the chat's. A SwiftUI drag on rows in a scroll view took
/// those too, and the list and the chat stopped scrolling.
struct SidewaysSwipePan: UIGestureRecognizerRepresentable {
    var direction = SidewaysSwipe.Direction.either
    /// Reports where the finger is across the view (a scrubber's) instead of how far it moved.
    var tracksLocation = false
    /// Reports how far the finger has moved since it touched down, the move that began the pan
    /// included, as a row's swipe actions must to keep up with it (`SidewaysSwipe.travel`).
    var countsFromTouchDown = false
    var isEnabled = true
    var began: () -> Void = {}
    /// How far the finger has moved across (or where it is, `tracksLocation`).
    let changed: (CGFloat) -> Void
    let ended: (_ x: CGFloat, _ velocity: CGFloat) -> Void
    /// The system took the touch, or the row went. Without it, the swipe ends where it is.
    var cancelled: (() -> Void)?

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(direction: direction)
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        pan.isEnabled = isEnabled
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        if pan.isEnabled != isEnabled { pan.isEnabled = isEnabled }
        context.coordinator.direction = direction
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let x = if tracksLocation {
            context.converter.localLocation.x
        } else if countsFromTouchDown, let touchDown = context.coordinator.touchDown {
            SidewaysSwipe.travel(from: touchDown, to: pan.location(in: nil))
        } else {
            pan.translation(in: pan.view).x
        }
        switch pan.state {
        case .began:
            began()
            changed(x)
        case .changed:
            changed(x)
        case .ended:
            ended(x, pan.velocity(in: pan.view).x)
        case .cancelled, .failed:
            if let cancelled { cancelled() } else { ended(x, 0) }
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// An open row's swipe goes either way: back to the right shuts it.
        var direction: SidewaysSwipe.Direction
        /// Where the finger touched down, in the window: the row may move under it.
        var touchDown: CGPoint?

        init(direction: SidewaysSwipe.Direction) {
            self.direction = direction
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            touchDown = touch.location(in: nil)
            return true
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            return SidewaysSwipe.begins(velocity: pan.velocity(in: pan.view), translation: pan.translation(in: pan.view), direction: direction)
        }
    }
}
#endif
