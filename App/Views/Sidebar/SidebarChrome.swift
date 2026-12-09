import HermesKit
import SwiftUI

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
    static var rowInsets: EdgeInsets {
        EdgeInsets(top: 0, leading: listInset + rowPadding, bottom: 0, trailing: listInset + rowPadding)
    }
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
    var onHoverChanged: ((Bool) -> Void)?
    let action: () -> Void
    @ViewBuilder let label: Label

    @Environment(\.sidebarShowsSelection) private var showsSelection
    @State private var isHovered = false

    var body: some View {
        let isLit = isSelected && showsSelection
        Button(action: action) {
            label
                .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.primaryText)
        .accessibilityAddTraits(isLit ? .isSelected : [])
        .onHover { hovering in
            isHovered = hovering
            onHoverChanged?(hovering)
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
    /// Set `isHidden` to suppress the line above/below selected or hovered rows.
    func sidebarRowDivider(_ divider: SidebarRowDivider, isHidden: Bool = false) -> some View {
        modifier(SidebarRowDividerModifier(divider: divider, isHidden: isHidden))
    }
}

struct SidebarRowDividerModifier: ViewModifier {
    let divider: SidebarRowDivider
    var isHidden = false
    @Environment(\.displayScale) private var displayScale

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
                        .opacity(isHidden ? 0 : 1)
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

    @State private var isHovered = false

    var body: some View {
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
                // Hang the pill's trailing padding slightly so the chevron aligns visually with
                // the 18 pt right-edge timestamp axis above it.
                .padding(.trailing, -4)
            }
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(isHovered ? Theme.secondaryText : Theme.mutedMetaText)
            .padding(.horizontal, SidebarMetrics.rowPadding)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered ? Theme.rowHover : .clear)
                    .animation(.easeOut(duration: 0.12), value: isHovered)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(showsActivity
            ? String(localized: "New activity in \(title)")
            : String(localized: "\(isExpanded ? "Collapse" : "Expand") \(title)"))
        .padding(.top, 16)
        .padding(.bottom, 2)
        .listRowInsets(EdgeInsets(
            top: 0,
            leading: SidebarMetrics.listInset,
            bottom: 0,
            trailing: SidebarMetrics.listInset
        ))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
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

/// The bottom of the sidebar (iPad, Mac): four icon-only buttons for Tasks, Skills, Stats and
/// Settings, shown in both Chats and Bots modes (`docs/design-to-swiftui.md` §6).
struct SidebarFooter: View {
    let workspace: BotWorkspace

    @Environment(WindowRouter.self) private var router: WindowRouter?
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif

    var body: some View {
        HStack(spacing: 4) {
            SidebarFooterButton(
                label: String(localized: "Tasks"),
                symbol: "calendar.badge.clock",
                shortcut: "⇧⌘1",
                identifier: "sidebar.footer.tasks"
            ) {
                router?.sheet = .tasks
            }
            SidebarFooterButton(
                label: String(localized: "Skills"),
                symbol: "book.closed",
                shortcut: "⇧⌘2",
                identifier: "sidebar.footer.skills"
            ) {
                router?.sheet = .skills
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
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Theme.hairline)
                .frame(height: 0.5)
        }
    }

    private var settingsShortcut: String? {
        #if os(macOS)
        "⌘,"
        #else
        nil
        #endif
    }
}

/// One icon-only button in `SidebarFooter`. On iPad its glyph scales with Dynamic Type up to a cap
/// so all four buttons stay evenly distributed inside a 240 pt sidebar at accessibility sizes.
private struct SidebarFooterButton: View {
    let label: String
    let symbol: String
    var shortcut: String?
    let identifier: String
    let action: () -> Void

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
        .onHover { isHovered = $0 }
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
    @ViewBuilder let rows: Rows
    @State private var scroll = KeptListScroll()

    var body: some View {
        List {
            rows
                .scrollIndicators(.automatic)
        }
            .scrollIndicators(.automatic)
            .environment(\.keptListScroll, scroll)
            .opacity(isShown ? 1 : 0)
            .allowsHitTesting(isShown)
            .accessibilityHidden(!isShown)
            .zIndex(isShown ? 1 : 0)
            .onChange(of: isShown, initial: true) { scroll.isShown = isShown }
    }
}

/// The scroll view behind a `KeptList`, found by `KeptListAnchor` from inside one of its rows,
/// since SwiftUI doesn't hand out the `NSScrollView` it draws a `List` with.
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
        // Overlay scrollers float over the list and take no width, whatever the system's
        // "Show scroll bars" setting asks for.
        view.scrollerStyle = .overlay
        guard view.isHidden == isShown else { return }
        view.isHidden = !isShown
    }
}

extension EnvironmentValues {
    @Entry var keptListScroll: KeptListScroll?
}

/// Sits behind a row that every `KeptList` draws first, and tells the list's `KeptListScroll`
/// which scroll view it's in. The row can scroll away later; the scroll view stays.
struct KeptListAnchor: NSViewRepresentable {
    @Environment(\.keptListScroll) private var scroll

    func makeNSView(context: Context) -> AnchorView { AnchorView() }

    func updateNSView(_ view: AnchorView, context: Context) {
        view.scroll = scroll
        view.attach()
    }

    final class AnchorView: NSView {
        weak var scroll: KeptListScroll?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            attach()
        }

        override func layout() {
            super.layout()
            // SwiftUI can put the list back on legacy scrollers after the first attach; every
            // layout pass puts it back on overlay ones, which take no width.
            if let scrollView = enclosingScrollView, scrollView.scrollerStyle != .overlay {
                scrollView.scrollerStyle = .overlay
            }
        }

        func attach() {
            guard window != nil, let scroll, let scrollView = enclosingScrollView else { return }
            scroll.attach(scrollView)
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func isAccessibilityElement() -> Bool { false }
    }
}
#endif
