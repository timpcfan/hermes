import HermesKit
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Sidebar sizes per platform, from the Elyx rows (`navRow`, `sessionRow`, `botRow`,
/// `sectionHeader` on iPhone and iPad; `macSidebarRow` on the Mac).
enum SidebarMetrics {
    #if os(macOS)
    static let rowHeight: CGFloat = 30
    static let botRowHeight: CGFloat = 44
    static let footerHeight: CGFloat = 40
    static let rowRadius: CGFloat = 9
    static let rowPadding: CGFloat = 8
    static let glyphSize: CGFloat = 15
    static let avatarSize: CGFloat = 22
    /// Roster rows (`docs/bot-faces.md` §4).
    static let faceSize: CGFloat = 28
    static let navFont = Font.system(size: 13)
    static let titleFont = Font.system(size: 13)
    static let selectedTitleFont = Font.system(size: 13, weight: .medium)
    static let nameFont = Font.system(size: 13, weight: .semibold)
    static let previewFont = Font.system(size: 11)
    static let gatewayFont = Font.system(size: 13, weight: .semibold)
    static let sectionFont = Font.system(size: 11, weight: .semibold)
    static let glyphColor = Theme.secondaryText
    #else
    static let rowHeight: CGFloat = 44
    static let botRowHeight: CGFloat = 60
    static let footerHeight: CGFloat = 48
    static let rowRadius: CGFloat = 11
    static let rowPadding: CGFloat = 8
    static let glyphSize: CGFloat = 20
    static let avatarSize: CGFloat = 32
    static let faceSize: CGFloat = 36
    static let navFont = Font.callout.weight(.medium)
    static let titleFont = Font.callout
    static let selectedTitleFont = Font.callout.weight(.medium)
    static let nameFont = Font.subheadline.weight(.semibold)
    static let previewFont = Font.footnote
    static let gatewayFont = Font.title3.weight(.semibold)
    static let sectionFont = Font.footnote.weight(.semibold)
    static let glyphColor = Theme.primaryText
    #endif
    /// A slim 2-line chat row in the sidebar: title + status on line 1, source + model on line 2.
    static let chatFaceSize: CGFloat = 20
    #if os(macOS)
    static let chatRowHeight: CGFloat = 50
    static let chatTitleFont = Font.system(size: 13.5, weight: .semibold)
    static let chatUnreadTitleFont = Font.system(size: 13.5, weight: .semibold)
    static let chatReadTitleFont = Font.system(size: 13.5, weight: .regular)
    static let chatDetailFont = Font.system(size: 11)
    static let chatMetaFont = Font.system(size: 11)
    #else
    static let chatRowHeight: CGFloat = 56
    static let chatTitleFont = Font.subheadline.weight(.semibold)
    static let chatUnreadTitleFont = Font.subheadline.weight(.semibold)
    static let chatReadTitleFont = Font.subheadline.weight(.regular)
    static let chatDetailFont = Font.footnote
    static let chatMetaFont = Font.caption
    #endif
    static let chatGlyphSize: CGFloat = 10.5
    static let chatLineSpacing: CGFloat = 3

    /// The rows' inset from the sidebar's edges; the highlight sits inside it (`10 pt` outer grid,
    /// `18 pt` content grid with `rowPadding = 8`).
    static let listInset: CGFloat = 10
    #if os(macOS)
    /// macOS `List(.plain)` adds ~8.5 pt implicit cell padding on each side, so `10 pt` lands row
    /// text on the `18.5 pt` content axis aligned with `.listRowBackground` at `10 pt`.
    static var rowInsets: EdgeInsets {
        EdgeInsets(top: 0, leading: listInset, bottom: 0, trailing: listInset)
    }
    /// Floating card rows draw their own rounded border inside the cell: `~8.5 pt` implicit inset
    /// + `1.5 pt` lands the outer card edge at `10 pt` and its `8 pt`-padded content at `18 pt`.
    static var cardRowInsets: EdgeInsets {
        EdgeInsets(top: 2, leading: 1.5, bottom: 10, trailing: 1.5)
    }
    #else
    static var rowInsets: EdgeInsets {
        EdgeInsets(top: 0, leading: listInset + rowPadding, bottom: 0, trailing: listInset + rowPadding)
    }
    static var cardRowInsets: EdgeInsets {
        EdgeInsets(top: 2, leading: listInset, bottom: 10, trailing: listInset)
    }
    #endif
}

extension EnvironmentValues {
    /// Whether rows show which one is open. On iPhone the list is its own screen, so a row
    /// stays plain once its chat is pushed and the person comes back.
    @Entry var sidebarShowsSelection = true
    /// Whether the pointer is over a row (`SidebarRow`): a chat row shows its hover overlay while
    /// it reads true (`docs/inbox.md` §2).
    @Entry var sidebarRowHovered = false
    /// Whether the row is currently highlighted as selected (`SidebarRow`), used by the hover
    /// overlay fade gradient to blend smoothly into the row surface.
    @Entry var sidebarRowSelected = false
    /// Whether the window is as narrow as an iPhone, so the list is a screen of its own. Read from
    /// the window: inside a split view's sidebar column the size class is always compact, even on
    /// an iPad in landscape.
    @Entry var sidebarIsCompact = false
}

/// A row in the sidebar: a quiet rounded wash when selected, and a lighter one under the
/// pointer. The system list selection would fill with the Mac's accent colour instead.
struct SidebarRow<Label: View>: View {
    let isSelected: Bool
    var height: CGFloat = SidebarMetrics.rowHeight
    /// Stable identifier for single-select hover tracking (`SidebarHoverModel`). Rows without an
    /// explicit id fall back to a per-instance UUID.
    var hoverID: String?
    let action: () -> Void
    @ViewBuilder let label: Label

    @Environment(\.sidebarShowsSelection) private var showsSelection
    @Environment(SidebarHoverModel.self) private var hoverModel: SidebarHoverModel?
    @State private var fallbackHoverID = UUID().uuidString

    var body: some View {
        let isLit = isSelected && showsSelection
        let hoverTarget = SidebarHoverModel.Target.row(hoverID ?? fallbackHoverID)
        let isHovered = hoverModel?.isHovered(hoverTarget) ?? false
        Button(action: action) {
            label
                .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.primaryText)
        .accessibilityAddTraits(isLit ? .isSelected : [])
        .onHover { hovering in
            hoverModel?.set(hoverTarget, hovering: hovering)
        }
        .environment(\.sidebarRowHovered, isHovered)
        .environment(\.sidebarRowSelected, isLit)
        .listRowBackground(
            RoundedRectangle(cornerRadius: SidebarMetrics.rowRadius, style: .continuous)
                .fill(isLit ? Theme.rowSelected : isHovered ? Theme.rowHover : .clear)
                .padding(.horizontal, SidebarMetrics.listInset)
                .animation(.easeOut(duration: 0.12), value: isHovered)
        )
        .listRowSeparator(.hidden)
        .listRowInsets(SidebarMetrics.rowInsets)
    }
}

/// Insets for a row that isn't a `SidebarRow` (a title, a toggle, a spinner).
struct SidebarRowInsets: ViewModifier {
    func body(content: Content) -> some View {
        content
            .listRowInsets(SidebarMetrics.rowInsets)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

extension View {
    /// Draws a soft inset divider aligned with the row's text (`10pt` inside the row card edges).
    /// Subscribes locally to `SidebarHoverModel` and `workspace.selection` for `currentID` and
    /// `nextID` so hovering or picking a row redraws only adjacent dividers (`O(1)`).
    func sidebarRowDivider(
        _ divider: SidebarRowDivider,
        isHidden: Bool = false,
        currentID: String? = nil,
        nextID: String? = nil,
        workspace: BotWorkspace? = nil
    ) -> some View {
        modifier(SidebarRowDividerModifier(
            divider: divider,
            isHidden: isHidden,
            currentID: currentID,
            nextID: nextID,
            workspace: workspace
        ))
    }
}

struct SidebarRowDividerModifier: ViewModifier {
    let divider: SidebarRowDivider
    var isHidden = false
    var currentID: String?
    var nextID: String?
    var workspace: BotWorkspace?

    @Environment(\.displayScale) private var displayScale
    @Environment(SidebarHoverModel.self) private var hoverModel: SidebarHoverModel?

    private var hidesLine: Bool {
        if isHidden { return true }
        if let currentID {
            if hoverModel?.isHovered(.row(currentID)) == true { return true }
            if workspace?.selection == .session(currentID) { return true }
        }
        if let nextID {
            if hoverModel?.isHovered(.row(nextID)) == true { return true }
            if workspace?.selection == .session(nextID) { return true }
        }
        return false
    }

    func body(content: Content) -> some View {
        content
            // A region's line gets air above it, so the break reads even before its colour does.
            .padding(.bottom, divider == .section ? 6 : 0)
            .overlay(alignment: .bottom) {
                if divider != .none {
                    Rectangle()
                        .fill(divider == .section ? Theme.sectionSeparator : Theme.rowSeparator)
                        // One physical pixel, a thread at every scale.
                        .frame(height: 1 / max(displayScale, 1))
                        .opacity(hidesLine ? 0 : 1)
                        .accessibilityHidden(true)
                }
            }
    }
}

/// Harmonized region header for Working / Snoozed / Settled in the Mac/iPad sidebar:
/// light whitespace + uppercase small title + capsule count pill, with no heavy black bar.
struct SidebarRegionHeader: View {
    let title: String
    let count: Int?
    @Binding var isExpanded: Bool
    var showsActivity = false

    @Environment(SidebarHoverModel.self) private var hoverModel: SidebarHoverModel?

    var body: some View {
        let hoverTarget = SidebarHoverModel.Target.region(title)
        let isHovered = hoverModel?.isHovered(hoverTarget) ?? false
        Button {
            withAnimation(Theme.snappy) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 6) {
                Text(title)
                    .textCase(.uppercase)
                    .tracking(0.6)
                if showsActivity {
                    Circle()
                        .fill(Theme.working)
                        .frame(width: 5, height: 5)
                        .help(String(localized: "New activity in \(title)"))
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    if let count {
                        Text(count, format: .number)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(isHovered ? Theme.primaryText : Theme.secondaryText)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Theme.controlFill.opacity(isHovered ? 0.8 : 0.55), in: Capsule())
            }
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(isHovered ? Theme.secondaryText : Theme.mutedMetaText)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoverModel?.set(hoverTarget, hovering: $0) }
        .help(showsActivity
            ? String(localized: "New activity in \(title)")
            : String(localized: "\(isExpanded ? "Collapse" : "Expand") \(title)"))
        .padding(.top, 14)
        .padding(.bottom, 2)
        .listRowInsets(SidebarMetrics.rowInsets)
        .listRowSeparator(.hidden)
        .listRowBackground(
            RoundedRectangle(cornerRadius: SidebarMetrics.rowRadius, style: .continuous)
                .fill(isHovered ? Theme.rowHover : .clear)
                .padding(.horizontal, SidebarMetrics.listInset)
                .padding(.top, 14)
                .padding(.bottom, 2)
                .animation(.easeOut(duration: 0.12), value: isHovered)
        )
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))
        .accessibilityAddTraits(.isHeader)
    }

    private var accessibilityLabel: Text {
        var label = Text(title)
        if let count { label = Text("\(label), \(count)") }
        if showsActivity { label = Text("\(label), new activity") }
        return label
    }
}

/// New Chat, Tasks, Skills; All Bots, New Bot: a glyph and a label.
struct SidebarNavRow: View {
    let title: Text
    let symbol: String
    var isSelected = false
    var shortcut: String?
    let action: () -> Void

    init(
        title: LocalizedStringKey, symbol: String, isSelected: Bool = false,
        shortcut: String? = nil, action: @escaping () -> Void
    ) {
        self.title = Text(title)
        self.symbol = symbol
        self.isSelected = isSelected
        self.shortcut = shortcut
        self.action = action
    }

    /// A title already read from a table (Stats' own copy comes from `Stats`).
    init(
        localizedTitle title: String, symbol: String, isSelected: Bool = false,
        shortcut: String? = nil, action: @escaping () -> Void
    ) {
        self.title = Text(verbatim: title)
        self.symbol = symbol
        self.isSelected = isSelected
        self.shortcut = shortcut
        self.action = action
    }

    // The glyph grows with its label on iPhone and iPad, up to 1.6 times, so "New Chat" keeps
    // its one line at the largest sizes.
    #if os(macOS)
    private let glyphSize = SidebarMetrics.glyphSize
    #else
    @ScaledMetric(relativeTo: .callout) private var scaledGlyph = SidebarMetrics.glyphSize
    private var glyphSize: CGFloat { min(scaledGlyph, SidebarMetrics.glyphSize * 1.6) }
    #endif

    var body: some View {
        SidebarRow(isSelected: isSelected, action: action) {
            HStack(spacing: SidebarMetrics.rowPadding) {
                Image(systemName: symbol)
                    .font(.system(size: glyphSize * 0.82, weight: .regular))
                    .foregroundStyle(SidebarMetrics.glyphColor)
                    .frame(width: glyphSize, height: glyphSize)
                    .accessibilityHidden(true)
                title
                    .font(SidebarMetrics.navFont)
                    .foregroundStyle(Theme.primaryText)
                Spacer(minLength: 0)
            }
        }
        .help(shortcut.map { Text("\(title) (\($0))") } ?? Text("\(title)"))
    }
}

/// "Pinned", "Today", "Your Bots": a quiet title row between groups.
struct SidebarSectionTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(SidebarMetrics.sectionFont)
            .foregroundStyle(Theme.tertiaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 14)
            .padding(.bottom, 6)
            .modifier(SidebarRowInsets())
            .accessibilityAddTraits(.isHeader)
    }
}

/// The bottom of the sidebar (iPad, Mac): three icon-only buttons for View Agent, Stats and
/// Settings, shown in both Chats and Bots modes (`docs/design-to-swiftui.md` §6).
struct SidebarFooter: View {
    let workspace: BotWorkspace

    @Environment(WindowRouter.self) private var router: WindowRouter?
    @State private var agentSheetTarget: AgentSheetTarget?
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif

    var body: some View {
        HStack(spacing: 4) {
            SidebarFooterButton(
                label: String(localized: "View Agent"),
                symbol: "person.text.rectangle",
                shortcut: "⇧⌘A",
                identifier: "sidebar.footer.agent"
            ) {
                openViewAgent()
            }
            SidebarFooterButton(
                label: statsString("Stats"),
                symbol: "chart.bar",
                shortcut: "⇧⌘3",
                identifier: "sidebar.footer.stats"
            ) {
                router?.sheet = .monitoring
            }
            SidebarFooterButton(
                label: String(localized: "Settings"),
                symbol: "gearshape",
                shortcut: settingsShortcut,
                identifier: "sidebar.footer.settings"
            ) {
                #if os(macOS)
                openSettings()
                #else
                router?.sheet = .settings
                #endif
            }
        }
        .padding(.horizontal, SidebarMetrics.listInset)
        #if os(macOS)
        .frame(height: SidebarMetrics.footerHeight)
        #else
        .padding(.vertical, 6)
        .frame(minHeight: SidebarMetrics.footerHeight)
        #endif
        .background(Theme.sidebar)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Theme.hairline)
                .frame(height: 0.5)
        }
        .agentSheet(workspace: workspace, target: $agentSheetTarget)
        .onReceive(NotificationCenter.default.publisher(for: .openViewAgent)) { note in
            guard let targetWindowID = note.object as? UUID,
                  let router,
                  router.windowID == targetWindowID
            else { return }
            if router.sheet != nil {
                router.afterDismiss = { openViewAgent() }
                router.sheet = nil
            } else {
                openViewAgent()
            }
        }
    }

    private func openViewAgent() {
        #if os(macOS)
        router?.showsSearchPalette = false
        #endif
        let locked = AgentSheetTarget.resolveLockedProfile(
            explicit: workspace.selectedProfile,
            workspace: workspace
        )
        agentSheetTarget = AgentSheetTarget(profile: locked)
    }

    private var settingsShortcut: String? {
        #if os(macOS)
        "⌘,"
        #else
        nil
        #endif
    }
}

extension Notification.Name {
    /// Posted by `HermesCommands` (`View Agent`, ⇧⌘A) with the target window's `WindowRouter.windowID`.
    static let openViewAgent = Notification.Name("HermesOpenViewAgent")
}

/// One icon-only button in `SidebarFooter`. On iPad its glyph scales with Dynamic Type up to a cap
/// so all three buttons stay evenly distributed inside a 240 pt sidebar at accessibility sizes.
private struct SidebarFooterButton: View {
    let label: String
    let symbol: String
    var shortcut: String?
    let identifier: String
    let action: () -> Void

    @Environment(\.appearsActive) private var appearsActive
    @State private var isHovered = false
    #if os(macOS)
    private let iconSize: CGFloat = 14
    private let buttonHeight: CGFloat = 28
    #else
    @ScaledMetric(relativeTo: .body) private var scaledIcon: CGFloat = 17
    private var iconSize: CGFloat { min(scaledIcon, 24) }
    private var buttonHeight: CGFloat { max(36, iconSize + 14) }
    #endif

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .regular))
                .foregroundStyle(isHovered ? Theme.primaryText : Theme.secondaryText)
                .frame(maxWidth: .infinity, minHeight: buttonHeight)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isHovered ? Theme.rowHover : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 }
        .onDisappear { isHovered = false }
        .onChange(of: appearsActive) { _, active in
            if !active { isHovered = false }
        }
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityIdentifier(identifier)
        .help(Text(verbatim: shortcut.map { "\(label) (\($0))" } ?? label))
    }
}

/// An empty, loading or problem state, centred in the free space below the navigation rows
/// (`docs/design-to-swiftui.md` §8).
struct SidebarState: View {
    var symbol: String?
    var isLoading = false
    let title: String
    var message: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 8) {
            if isLoading {
                Spinner(size: .regular)
                    .padding(.bottom, 4)
            } else if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.bottom, 4)
            }
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.primaryText)
                .multilineTextAlignment(.center)
            if let message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .cardButton()
                    .controlSize(.small)
                    .padding(.top, 6)
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#if os(macOS)
/// One of the Mac sidebar's two lists, Chats and Bots, kept while the other is shown
/// (`docs/inbox.md` §5). A hidden list keeps its rows, their heights and its scroll position, and
/// is out of reach: AppKit hides its scroll view, so it leaves the key view loop, VoiceOver and
/// hit testing, and SwiftUI hides it from both as well (`docs/inbox.md` §6).
struct KeptList<Rows: View>: View {
    let isShown: Bool
    var onScrollStart: (() -> Void)?
    @ViewBuilder let rows: Rows
    @State private var scroll = KeptListScroll()

    var body: some View {
        List {
            rows
        }
        .background {
            OverlayScrollerLock(
                onAttach: { scroll.attach($0) },
                onScrollStart: onScrollStart
            )
        }
        .opacity(isShown ? 1 : 0)
        .allowsHitTesting(isShown)
        .accessibilityHidden(!isShown)
        .zIndex(isShown ? 1 : 0)
        .onChange(of: isShown, initial: true) { scroll.isShown = isShown }
    }
}

/// The scroll view behind a `KeptList`, attached by `OverlayScrollerLock` so visibility changes
/// toggle `NSScrollView.isHidden` without tearing down the list.
final class KeptListScroll {
    private weak var view: NSScrollView?
    var isShown = true {
        didSet { apply() }
    }

    func attach(_ view: NSScrollView) {
        self.view = view
        apply()
    }

    private func apply() {
        guard let view else { return }
        guard view.isHidden == isShown else { return }
        view.isHidden = !isShown
    }
}

/// Overlay scrollers for the whole app, set once at launch (`HermesApp.init`): they float over
/// the content and take no width, whatever the system's "Show scroll bars" setting or a connected
/// mouse asks for. AppKit reads `AppleShowScrollBars` from the app's own defaults before the
/// system's, so this makes `NSScroller.preferredScrollerStyle` `.overlay` for this app alone,
/// and every `NSScrollView` the app makes (the sidebar's lists, the transcript, the inspector)
/// follows it. Without it a Mac whose system prefers legacy scrollers gives the sidebar's rows
/// and the transcript's text 17 pt less width, and the width jumps when the preference changes.
enum OverlayScrollers {
    static func enforce() {
        UserDefaults.standard.set("WhenScrolling", forKey: "AppleShowScrollBars")
    }
}

/// Persistent overlay-scroller lock (`F-P0-2`) placed in the outer `.background` of a `List` or
/// `ScrollView` (`KeptList`, `TranscriptView`). Listens for system scroller style changes
/// (`NSScroller.preferredScrollerStyleDidChangeNotification`, e.g. connecting a mouse or toggling
/// "Always show scroll bars") and restores `.overlay` asynchronously so row widths never jump.
/// `OverlayScrollers` already asks for overlay scrollers app-wide; this keeps the two lists on
/// it should a scroll view ever be set to legacy by hand.
struct OverlayScrollerLock: NSViewRepresentable {
    var onAttach: ((NSScrollView) -> Void)?
    var onScrollStart: (() -> Void)?

    func makeNSView(context: Context) -> LockView { LockView() }

    func updateNSView(_ view: LockView, context: Context) {
        view.onAttach = onAttach
        view.onScrollStart = onScrollStart
        view.attachIfNeeded()
    }

    final class LockView: NSView {
        var onAttach: ((NSScrollView) -> Void)?
        var onScrollStart: (() -> Void)?

        private weak var scrollView: NSScrollView?
        nonisolated(unsafe) private var styleObserver: (any NSObjectProtocol)?
        nonisolated(unsafe) private var liveScrollObserver: (any NSObjectProtocol)?

        deinit {
            if let styleObserver { NotificationCenter.default.removeObserver(styleObserver) }
            if let liveScrollObserver { NotificationCenter.default.removeObserver(liveScrollObserver) }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil {
                tearDownObservers()
                scrollView = nil
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            attachIfNeeded()
            // SwiftUI may insert the sibling NSScrollView later in the same mount pass.
            DispatchQueue.main.async { [weak self] in
                self?.attachIfNeeded()
            }
        }

        func attachIfNeeded() {
            guard window != nil else { return }
            if let current = scrollView, current.window != nil {
                enforceOverlayAsync(on: current)
                return
            }
            guard let found = Self.findScrollView(from: self) else { return }
            if scrollView !== found {
                tearDownObservers()
                scrollView = found
                installObservers(for: found)
            }
            onAttach?(found)
            enforceOverlayAsync(on: found)
        }

        private func installObservers(for target: NSScrollView) {
            styleObserver = NotificationCenter.default.addObserver(
                forName: NSScroller.preferredScrollerStyleDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let scrollView = self.scrollView else { return }
                    self.enforceOverlayAsync(on: scrollView)
                }
            }
            liveScrollObserver = NotificationCenter.default.addObserver(
                forName: NSScrollView.willStartLiveScrollNotification,
                object: target,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.onScrollStart?()
                }
            }
        }

        private func tearDownObservers() {
            if let styleObserver {
                NotificationCenter.default.removeObserver(styleObserver)
                self.styleObserver = nil
            }
            if let liveScrollObserver {
                NotificationCenter.default.removeObserver(liveScrollObserver)
                self.liveScrollObserver = nil
            }
        }

        private func enforceOverlayAsync(on target: NSScrollView) {
            DispatchQueue.main.async { [weak target] in
                guard let target, target.window != nil else { return }
                if target.scrollerStyle != .overlay {
                    target.scrollerStyle = .overlay
                }
            }
        }

        /// Finds the `NSScrollView` paired with this background representable: enclosing first,
        /// then sibling subtrees inside the SwiftUI `.background` container (matching bounds when
        /// available so split views never cross-bind).
        private static func findScrollView(from view: NSView) -> NSScrollView? {
            if let enclosing = view.enclosingScrollView {
                return enclosing
            }
            var current: NSView? = view
            var fallback: NSScrollView?
            for _ in 0..<4 {
                guard let parent = current?.superview else { break }
                let mySize = view.bounds.size
                for sibling in parent.subviews where sibling !== current {
                    for candidate in scrollViews(in: sibling) {
                        if mySize.width > 1, mySize.height > 1,
                           abs(candidate.bounds.width - mySize.width) < 4,
                           abs(candidate.bounds.height - mySize.height) < 4 {
                            return candidate
                        }
                        if fallback == nil { fallback = candidate }
                    }
                }
                if let fallback { return fallback }
                current = parent
            }
            return fallback
        }

        private static func scrollViews(in root: NSView) -> [NSScrollView] {
            if let scroll = root as? NSScrollView { return [scroll] }
            var found: [NSScrollView] = []
            for child in root.subviews {
                found.append(contentsOf: scrollViews(in: child))
            }
            return found
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func isAccessibilityElement() -> Bool { false }
    }
}
#endif
