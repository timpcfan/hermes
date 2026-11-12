import HermesKit
import SwiftUI

// MARK: - Filters

/// All · Unread · Needs You · Running over the chat list (`filterChip`, `docs/inbox.md` §5). The
/// Mac has no All: clicking the selected filter clears it. A long press (a right-click on the
/// Mac) on Unread offers Mark All as Read. The scope's menu leads the row (`ChatScopeMenu`).
struct InboxFilterChips: View {
    @Bindable var workspace: BotWorkspace

    @Environment(\.sidebarRowsInStack) private var inStack

    /// The row's height with its padding, for centring states below it.
    static let height: CGFloat = 46

    private var filters: [InboxFilter] {
        #if os(macOS)
        [.unread, .needsYou, .running]
        #else
        InboxFilter.allCases
        #endif
    }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                // First, so the drawer's narrow row never scrolls it out of reach.
                ChatScopeMenu(workspace: workspace)
                ForEach(filters, id: \.self) { filter in
                    chip(filter)
                }
            }
            .padding(.horizontal, SidebarMetrics.listInset + SidebarMetrics.rowPadding)
        }
        // Never, not hidden: a Mac with a mouse draws a hidden indicator anyway once the row
        // (the scope's button and three chips) is wider than the sidebar.
        .scrollIndicators(.never)
        .scrollClipDisabled()
        .padding(.vertical, 8)
        .modifier(EdgeToEdgeRow(inStack: inStack))
        .animation(.smooth(duration: 0.2), value: workspace.inboxFilter)
    }

    @ViewBuilder
    private func chip(_ filter: InboxFilter) -> some View {
        let selected = workspace.inboxFilter == filter
        let count = filter == .all ? 0 : workspace.count(for: filter)
        Button {
            #if os(macOS)
            workspace.inboxFilter = selected ? .all : filter
            #else
            workspace.inboxFilter = filter
            #endif
        } label: {
            HStack(spacing: 5) {
                Text(filter.title)
                    .foregroundStyle(Theme.primaryText)
                if count > 0 {
                    Text("\(count)")
                        .foregroundStyle(Theme.tertiaryText)
                        .contentTransition(.numericText(value: Double(count)))
                }
            }
            .font(InboxChipMetrics.font)
            .padding(.horizontal, 10)
            // Grows with the text rather than letting it spill past the capsule.
            .padding(.vertical, 4)
            .frame(minHeight: InboxChipMetrics.height)
            .background {
                if selected {
                    Capsule().fill(Theme.surfaceRaised)
                } else {
                    Capsule().strokeBorder(Theme.hairline)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count > 0 ? Text("\(filter.title), \(count)") : Text(filter.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            if filter == .unread, count > 0 {
                Button("Mark All as Read", systemImage: "envelope.open") {
                    Task { await workspace.unread.markAllRead(workspace.unreadChatKeys) }
                }
            }
        }
    }
}

/// Which chats the list shows (`docs/inbox.md` §5 Showing): where they came from, each group with
/// its count, and Hide Empty Chats and Hide Muted Chats. Its own chip before the filters,
/// filled while the scope isn't the standard one. Toggles keep the menu open on iPhone and iPad,
/// so several go at once.
struct ChatScopeMenu: View {
    @Bindable var workspace: BotWorkspace

    var body: some View {
        let scope = workspace.chatScope
        let tally = workspace.menuTally
        // The groups present, and any hidden one, so what's hidden can always be shown again.
        let groups = ChatSourceGroup.ordered(Array(tally.byGroup.keys) + Array(scope.hiddenGroups))
        let isCustom = !scope.isStandard
        Menu {
            Section("Show Chats From") {
                ForEach(groups, id: \.self) { group in
                    Toggle(isOn: groupBinding(group)) {
                        Image(systemName: SessionSource.symbol(for: group))
                        Text(SessionSource.title(for: group))
                        Text(ProjectCount.chats(tally.byGroup[group] ?? 0))
                    }
                    .modifier(KeepsMenuOpen())
                }
            }
            Section {
                Toggle(isOn: $workspace.chatScope.hidesEmpty) {
                    Image(systemName: "bubble.left")
                    Text("Hide Empty Chats")
                    Text(ProjectCount.chats(tally.empty))
                }
                .modifier(KeepsMenuOpen())
                Toggle(isOn: $workspace.chatScope.hidesMuted) {
                    Image(systemName: "bell.slash")
                    Text("Hide Muted Chats")
                    Text(ProjectCount.chats(tally.muted))
                }
                .modifier(KeepsMenuOpen())
            }
            if isCustom {
                Section {
                    Button("Reset to Defaults", systemImage: "arrow.counterclockwise") {
                        workspace.chatScope = .standard
                    }
                }
            }
        } label: {
            Image(systemName: isCustom ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .font(InboxChipMetrics.font)
                .imageScale(.large)
                .foregroundStyle(isCustom ? Theme.primaryText : Theme.secondaryText)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .frame(minHeight: InboxChipMetrics.height)
                .background {
                    if isCustom {
                        Capsule().fill(Theme.surfaceRaised)
                    } else {
                        Capsule().strokeBorder(Theme.hairline)
                    }
                }
                .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(isCustom ? Text("Chats shown, changed") : Text("Chats shown"))
        .accessibilityHint("Choose which chats the list shows")
        .help("Choose which chats the list shows")
        .accessibilityIdentifier("chatScopeMenu")
    }

    private func groupBinding(_ group: ChatSourceGroup) -> Binding<Bool> {
        Binding(
            get: { workspace.chatScope.shows(group) },
            set: { workspace.chatScope.set(group, shown: $0) }
        )
    }
}

/// A toggle that leaves its menu open on iPhone and iPad, so several go at once. A Mac menu
/// closes on a click, as the system's do.
private struct KeepsMenuOpen: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        content.menuActionDismissBehavior(.disabled)
        #else
        content
        #endif
    }
}

/// "12 scheduled runs hidden · Show" under the filters while the scope hides something here, so
/// a chat never just goes missing (`docs/inbox.md` §5 Showing). Show puts everything back in the
/// list until Hide (or the next launch), without changing the scope.
struct HiddenChatsLine: View {
    @Bindable var workspace: BotWorkspace
    @Environment(\.dynamicTypeSize) private var typeSize

    /// At the accessibility sizes the words take the width and Show goes under them.
    private var layout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
    }

    var body: some View {
        let tally = workspace.hiddenTally(forFilter: workspace.inboxFilter)
        let count = tally.hiddenCount
        if count > 0 {
            let showing = workspace.showsHiddenChats
            Button {
                withAnimation(.smooth(duration: 0.25)) { workspace.showsHiddenChats.toggle() }
            } label: {
                layout {
                    if !typeSize.isAccessibilitySize {
                        Image(systemName: showing ? "eye" : "eye.slash")
                            .foregroundStyle(Theme.tertiaryText)
                            .accessibilityHidden(true)
                    }
                    Text(showing ? Self.showing(count) : Self.hidden(tally))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(showing ? String(localized: "Hide") : String(localized: "Show"))
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.primaryText)
                }
                .font(InboxChipMetrics.lineFont)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .modifier(SidebarRowInsets())
            .accessibilityLabel(showing ? Self.showing(count) : Self.hidden(tally))
            .accessibilityHint(showing ? Text("Hides them again") : Text("Shows them in the list until you hide them again"))
            .accessibilityIdentifier("hiddenChatsLine")
        }
    }

    /// Named by what's hidden when it's all one thing.
    static func hidden(_ tally: ChatScope.Tally) -> String {
        let count = tally.hiddenCount
        switch tally.soleReason {
        case .source(.scheduled)?:
            return count == 1 ? String(localized: "1 scheduled run hidden") : String(localized: "\(count) scheduled runs hidden")
        case .source(let group)?:
            let name = SessionSource.title(for: group)
            return count == 1 ? String(localized: "1 chat from \(name) hidden") : String(localized: "\(count) chats from \(name) hidden")
        case .empty?:
            return count == 1 ? String(localized: "1 empty chat hidden") : String(localized: "\(count) empty chats hidden")
        case .muted?:
            return count == 1 ? String(localized: "1 muted chat hidden") : String(localized: "\(count) muted chats hidden")
        case nil:
            // Scheduled runs are most of what a scope hides: named, the rest counted after them.
            let runs = tally.hidden[.source(.scheduled)] ?? 0
            if runs > 0 {
                let others = count - runs
                return runs == 1 ? String(localized: "1 scheduled run and \(others) more hidden")
                    : String(localized: "\(runs) scheduled runs and \(others) more hidden")
            }
            return count == 1 ? String(localized: "1 chat hidden") : String(localized: "\(count) chats hidden")
        }
    }

    static func showing(_ count: Int) -> String {
        count == 1 ? String(localized: "Showing 1 hidden chat") : String(localized: "Showing \(count) hidden chats")
    }
}

/// The list's end while Hermes has more: skeleton rows that ask for the next page when they come
/// on screen, as before the scope. With less than a screenful showing they ask again each time a
/// load ends: the end stays on screen then, and asking only as it appeared left it there for good
/// when that moment fell in a load (the list read again) or the page that came was all hidden.
/// Bounded by `ScopedPaging`: a screenful shown, the gateway's end, or its page limit (the end
/// then offers `OlderChatsButton`).
struct ListEndLoader: View {
    let workspace: BotWorkspace

    var body: some View {
        SkeletonRows(count: 2)
            .padding(.vertical, 8)
            .modifier(SidebarRowInsets())
            .task { await workspace.loadMoreSessions() }
            .onChange(of: workspace.isLoadingSessions) { _, loading in
                guard !loading, workspace.hasMoreSessions,
                      workspace.shownChatCount < workspace.scopedPaging.screenful else { return }
                Task { await workspace.loadMoreSessions() }
            }
    }
}

/// The list's end while older pages would all be hidden: they wait for the person instead of
/// loading on and on (`ScopedPaging`).
struct OlderChatsButton: View {
    let workspace: BotWorkspace

    var body: some View {
        Button {
            Task { await workspace.loadMoreSessions() }
        } label: {
            VStack(spacing: 2) {
                Text("Show Older Chats")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.primaryText)
                Text("Most chats loaded so far are hidden.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(workspace.isLoadingSessions)
        .modifier(SidebarRowInsets())
    }
}

private enum InboxChipMetrics {
    #if os(macOS)
    static let height: CGFloat = 24
    static let font = Font.system(size: 11.5, weight: .semibold)
    static let lineFont = Font.system(size: 11.5)
    #else
    static let height: CGFloat = 30
    static let font = Font.footnote.weight(.semibold)
    static let lineFont = Font.footnote
    #endif
}

/// A row that runs to the list's edges (a horizontal scroller): no insets of its own.
private struct EdgeToEdgeRow: ViewModifier {
    let inStack: Bool

    func body(content: Content) -> some View {
        if inStack {
            content
        } else {
            content
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }
    }
}

/// A filter with nothing in it (`caughtUp`), centred in the free space.
struct CaughtUpState: View {
    let filter: InboxFilter

    private var title: String {
        switch filter {
        case .unread, .all: String(localized: "You’re all caught up")
        case .needsYou: String(localized: "Nothing needs you")
        case .running: String(localized: "Nothing running")
        }
    }

    private var message: String {
        switch filter {
        case .unread, .all: String(localized: "Nothing unread in your chats.")
        case .needsYou: String(localized: "Hermes isn’t waiting on you in any chat.")
        case .running: String(localized: "No chat is running right now.")
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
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

/// "Archived “Release notes”  Undo" at the foot of the list, for a few seconds.
struct ArchivedToast: ViewModifier {
    @Bindable var workspace: BotWorkspace
    let onError: (HermesError) -> Void

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let session = workspace.recentlyArchived {
                HStack(spacing: 12) {
                    Text("Archived “\(session.displayTitle)”")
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
                .padding(.bottom, 64)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: session.stableID) {
                    AccessibilityNotification.Announcement(String(localized: "Archived \(session.displayTitle)")).post()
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

// MARK: - Swipes in the drawer

/// One action behind a row: glyph over label (`swipeLeading` in ink, `swipeAction` in grey).
struct SwipeTile {
    let title: String
    let symbol: String
    var isInk = false
    let action: () -> Void
}

/// A row swiped in the drawer claims the drag, so the drawer doesn't close under it.
@MainActor
enum RowSwipe {
    static var claimedAt = Date.distantPast

    static var isClaimed: Bool { Date.now.timeIntervalSince(claimedAt) < 0.6 }

    /// The drawer itself is being swiped (open or closed): a row the finger started on slides
    /// along under it, and letting go mustn't open that row.
    static var drawerDraggedAt = Date.distantPast

    static var drawerJustDragged: Bool { Date.now.timeIntervalSince(drawerDraggedAt) < 0.35 }
}

/// Swipe actions for the drawer's rows, which sit in a lazy stack rather than a `List`: from the
/// leading edge Read / Unread and Pin, from the trailing edge Mute and Archive (`docs/inbox.md`
/// §5). The row slides over its actions, which share the room it uncovers as the system's do and
/// grow in as they appear; pulled past them, the first one takes the whole width (a tap of
/// haptics) and runs when let go. One row is open at a time; scrolling or a tap on the row
/// closes it.
///
/// The drag is UIKit's, and only a sideways one: a SwiftUI drag on every row took the vertical
/// drags too, and the drawer's list stopped scrolling.
struct DrawerSwipeActions: ViewModifier {
    /// The row is in the drawer's stack (not a `List`).
    let isInDrawer: Bool
    let leading: [SwipeTile]
    let trailing: [SwipeTile]

    /// Before iOS 27 the drawer draws its own; from it the system's swipe the row, and this only
    /// keeps the drawer from closing under a row swiped toward it (`RowSwipe`).
    private var isEnabled: Bool { isInDrawer && !DrawerSwipe.isSystems }

    @State private var offset: CGFloat = 0
    @State private var resting: CGFloat = 0
    /// Pulled past the actions: the first one fills the room and runs when let go.
    @State private var isFull = false
    @State private var width: CGFloat = 0
    @State private var id = UUID()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let tileWidth: CGFloat = 74
    private static let gap: CGFloat = 6
    private var leadingRest: CGFloat { Self.rest(leading.count) }
    private var trailingRest: CGFloat { Self.rest(trailing.count) }

    /// Open: the tiles and the gaps around them (the row's own inset is the outer one).
    private static func rest(_ count: Int) -> CGFloat {
        CGFloat(count) * (tileWidth + gap)
    }

    /// How far past the actions a pull runs the first one.
    private var fullPull: CGFloat { max(96, width * 0.22) }

    func body(content: Content) -> some View {
        #if os(iOS)
        if isEnabled {
            content
                // Opaque, so the actions stay under the row until it uncovers them.
                .background(Theme.sidebar)
                // A tap on the open row closes it. Laid on the row before it slides, so it moves
                // with the row: after the offset it stayed where the row had been, over the
                // actions, and a tap on Mute or Archive only closed the row.
                .overlay {
                    if resting != 0 {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { close() }
                    }
                }
                .offset(x: offset)
                .background { if offset != 0 { actions } }
                .gesture(SidewaysSwipePan(began: began, changed: changed, ended: ended))
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .onChange(of: DrawerSwipe.shared.openRow) { _, open in
                    if open != id, offset != 0 { close() }
                }
                .sensoryFeedback(.impact(weight: .medium), trigger: isFull) { _, full in full }
                .onDisappear {
                    offset = 0
                    resting = 0
                    isFull = false
                }
        } else if isInDrawer {
            content.gesture(SidewaysSwipePan(passive: true, began: { RowSwipe.claimedAt = .now }, changed: { _ in RowSwipe.claimedAt = .now }, ended: { _, _ in }))
        } else {
            content
        }
        #else
        content
        #endif
    }

    // MARK: The actions

    private var actions: some View {
        HStack(spacing: 0) {
            if offset > 0 {
                tiles(leading, room: offset, alignment: .leading)
                Spacer(minLength: 0)
            } else {
                Spacer(minLength: 0)
                tiles(trailing, room: -offset, alignment: .trailing)
            }
        }
        .padding(.horizontal, SidebarMetrics.listInset)
        .padding(.vertical, 2)
    }

    /// The tiles in the room the row has uncovered (less the gap before the row), side by side,
    /// or the first alone once the pull would run it.
    private func tiles(_ tiles: [SwipeTile], room: CGFloat, alignment: Alignment) -> some View {
        let available = max(0, room - Self.gap)
        let count = CGFloat(max(1, tiles.count))
        let shared = max(0, (available - Self.gap * (count - 1)) / count)
        return HStack(spacing: isFull ? 0 : Self.gap) {
            ForEach(tiles.indices, id: \.self) { index in
                let tileWidth = isFull ? (index == 0 ? available : 0) : shared
                tileView(tiles[index], width: tileWidth)
            }
        }
        .frame(width: available, alignment: alignment)
    }

    private func tileView(_ tile: SwipeTile, width: CGFloat) -> some View {
        // How much of the tile is out: its glyph and label grow in with it.
        let shown = min(1, width / Self.tileWidth)
        return Button {
            run(tile)
        } label: {
            VStack(spacing: 3) {
                Image(systemName: tile.symbol)
                    .font(.system(size: 17, weight: .semibold))
                Text(tile.title)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
            .fixedSize()
            .foregroundStyle(tile.isInk ? Theme.inkForeground : Theme.primaryText)
            .opacity(shown < 0.35 ? 0 : (shown - 0.35) / 0.65)
            .scaleEffect(reduceMotion ? 1 : 0.75 + 0.25 * shown)
            .frame(width: width)
            .frame(maxHeight: .infinity)
            .background(tile.isInk ? Theme.ink : Theme.controlFill, in: RoundedRectangle(cornerRadius: SidebarMetrics.rowRadius, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: SidebarMetrics.rowRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .opacity(width < 1 ? 0 : 1)
        .accessibilityLabel(tile.title)
    }

    // MARK: The drag

    private func began() {
        RowSwipe.claimedAt = .now
        DrawerSwipe.shared.openRow = id
    }

    private func changed(_ translation: CGFloat) {
        RowSwipe.claimedAt = .now
        let raw = resting + translation
        let limit = raw > 0 ? leadingRest : trailingRest
        let tiles = raw > 0 ? leading : trailing
        guard !tiles.isEmpty else {
            offset = raw * 0.15 // nothing on this side: it barely gives
            return
        }
        // Past the actions it follows the finger more slowly, as the system's does.
        let magnitude = abs(raw) <= limit ? abs(raw) : limit + (abs(raw) - limit) * 0.55
        offset = raw > 0 ? magnitude : -magnitude
        let full = abs(raw) > limit + fullPull
        if full != isFull {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { isFull = full }
        }
    }

    private func ended(_ translation: CGFloat, _ velocity: CGFloat) {
        RowSwipe.claimedAt = .now
        let pulled = resting + translation
        if isFull {
            let tile = pulled > 0 ? leading.first : trailing.first
            if let tile { run(tile) } else { close() }
            return
        }
        // Where a flick would carry it.
        let landing = pulled + velocity * 0.18
        if landing > leadingRest * 0.5, !leading.isEmpty {
            settle(leadingRest)
        } else if landing < -trailingRest * 0.5, !trailing.isEmpty {
            settle(-trailingRest)
        } else {
            close()
        }
    }

    private func run(_ tile: SwipeTile) {
        tile.action()
        close()
    }

    private func settle(_ position: CGFloat) {
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 0.86)) {
            offset = position
            resting = position
            isFull = false
        }
        if position != 0 { DrawerSwipe.shared.openRow = id }
    }

    private func close() {
        settle(0)
        if DrawerSwipe.shared.openRow == id { DrawerSwipe.shared.openRow = nil }
    }
}

/// The drawer row whose actions are open: opening another closes it, and so does scrolling.
@MainActor
@Observable
final class DrawerSwipe {
    static let shared = DrawerSwipe()
    var openRow: UUID?

    /// iOS 27 swipes rows in any container (`swipeActions` plus `swipeActionsContainer()`), so the
    /// drawer uses the system's, as `List` does. Before it, only `List` rows swiped and the drawer
    /// draws its own (`DrawerSwipeActions`); both on one row fought over the drag.
    static var isSystems: Bool {
        if #available(iOS 27.0, macOS 27.0, *) { true } else { false }
    }
}

/// A drawer row's system swipes (iOS 27) follow what they say. The swipe container keeps the
/// actions a row first showed: muted, the row still offered Mute, which muted it again, until the
/// app was opened anew. A row whose actions change is a new row to it.
struct DrawerSwipeState<Value: Hashable>: ViewModifier {
    let isInDrawer: Bool
    let value: Value

    func body(content: Content) -> some View {
        if isInDrawer && DrawerSwipe.isSystems {
            content.id(value)
        } else {
            content
        }
    }
}

/// The drawer's list coordinates its rows' system swipes (iOS 27): one row open at a time,
/// closed by scrolling or a tap elsewhere.
struct DrawerSwipeContainer: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 27.0, macOS 27.0, *) {
            content.swipeActionsContainer()
        } else {
            content
        }
    }
}

#if os(iOS)
/// A pan that begins only when the finger moves more sideways than up or down (`SidewaysSwipe`),
/// so vertical drags stay the list's or the chat's. A SwiftUI drag on rows in a scroll view took
/// those too, and the drawer's list and the chat stopped scrolling.
struct SidewaysSwipePan: UIGestureRecognizerRepresentable {
    /// Only watches: runs alongside the system's swipe and leaves the touches to it.
    var passive = false
    var direction = SidewaysSwipe.Direction.either
    /// Reports where the finger is across the view (a scrubber's) instead of how far it moved.
    var tracksLocation = false
    var isEnabled = true
    var began: () -> Void = {}
    /// How far the finger has moved across (or where it is, `tracksLocation`).
    let changed: (CGFloat) -> Void
    let ended: (_ x: CGFloat, _ velocity: CGFloat) -> Void
    /// The system took the touch, or the row went. Without it, the swipe ends where it is.
    var cancelled: (() -> Void)?

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(passive: passive, direction: direction)
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = !passive
        pan.isEnabled = isEnabled
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        if pan.isEnabled != isEnabled { pan.isEnabled = isEnabled }
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let x = tracksLocation ? context.converter.localLocation.x : pan.translation(in: pan.view).x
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
        let passive: Bool
        let direction: SidewaysSwipe.Direction

        init(passive: Bool, direction: SidewaysSwipe.Direction) {
            self.passive = passive
            self.direction = direction
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            passive
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            return SidewaysSwipe.begins(velocity: pan.velocity(in: pan.view), translation: pan.translation(in: pan.view), direction: direction)
        }
    }
}
#endif
