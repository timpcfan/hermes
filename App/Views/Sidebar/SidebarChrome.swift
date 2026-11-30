import HermesKit
import SwiftUI

/// Sidebar sizes per platform, from the Elyx rows (`navRow`, `sessionRow`, `botRow`,
/// `sectionHeader` on iPhone and iPad; `macSidebarRow` on the Mac).
enum SidebarMetrics {
    #if os(macOS)
    static let rowHeight: CGFloat = 30
    static let botRowHeight: CGFloat = 44
    static let rowRadius: CGFloat = 8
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
    static let rowRadius: CGFloat = 12
    static let rowPadding: CGFloat = 12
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
    /// A chat in the sidebar (iPad and the Mac share one size): a 20 pt face — a thumbnail beside
    /// the profile's name, not a photo in its own column — a 15 pt semibold title that wraps to two
    /// lines, and 13 pt detail on two lines of its own (`docs/inbox.md` §2).
    static let chatFaceSize: CGFloat = 20
    static let chatRowHeight: CGFloat = 64
    /// Line three — the source and the model. 12 pt: a step under the profile's 13 pt, and small
    /// enough that "app" + "claude-sonnet-4.6" fit a 240 pt sidebar whole. Behind the longer
    /// "terminal" the model name is cut at the tail, which is the narrowest sidebar's price.
    static let chatMetaFont: Font = .system(size: 12)
    static let chatGlyphSize: CGFloat = 11
    static let chatLineSpacing: CGFloat = 3
    #if os(macOS)
    static let chatTitleFont = Font.system(size: 15, weight: .semibold)
    static let chatDetailFont = Font.system(size: 13)
    #else
    static let chatTitleFont = Font.subheadline.weight(.semibold)
    static let chatDetailFont = Font.footnote
    #endif

    /// The rows' inset from the sidebar's edges; the highlight sits inside it.
    static let listInset: CGFloat = 8
    static var rowInsets: EdgeInsets {
        EdgeInsets(top: 0, leading: listInset + rowPadding, bottom: 0, trailing: listInset + rowPadding)
    }
}

extension EnvironmentValues {
    /// Whether rows show which one is open. On iPhone the list is its own screen, so a row
    /// stays plain once its chat is pushed and the person comes back.
    @Entry var sidebarShowsSelection = true
    /// Whether the pointer is over a row (`SidebarRow`): a chat row swaps its state for Settle
    /// while it reads true (`docs/inbox.md` §2).
    @Entry var sidebarRowHovered = false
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
        .onHover { isHovered = $0 }
        .environment(\.sidebarRowHovered, isHovered)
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
    /// Draws the row's divider under its content, edge to edge, in the theme's quiet line colours.
    func sidebarRowDivider(_ divider: SidebarRowDivider) -> some View {
        modifier(SidebarRowDividerModifier(divider: divider))
    }
}

struct SidebarRowDividerModifier: ViewModifier {
    let divider: SidebarRowDivider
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
                        // The row's insets stay inside; the line runs the list's whole width.
                        .padding(.horizontal, -SidebarMetrics.rowInsets.leading)
                        .accessibilityHidden(true)
                }
            }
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
                isSelected: workspace.selection == .tasks,
                identifier: "sidebar.footer.tasks"
            ) {
                workspace.pick(.tasks)
            }
            SidebarFooterButton(
                label: String(localized: "Skills"),
                symbol: "book.closed",
                shortcut: "⇧⌘2",
                isSelected: workspace.selection == .skills,
                identifier: "sidebar.footer.skills"
            ) {
                workspace.pick(.skills)
            }
            SidebarFooterButton(
                label: statsString("Stats"),
                symbol: "chart.bar.xaxis",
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
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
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
    var isSelected = false
    let identifier: String
    let action: () -> Void

    @State private var isHovered = false
    #if os(macOS)
    private let iconSize: CGFloat = 15
    private let buttonHeight: CGFloat = 28
    #else
    @ScaledMetric(relativeTo: .body) private var scaledIcon: CGFloat = 17
    private var iconSize: CGFloat { min(scaledIcon, 24) }
    private var buttonHeight: CGFloat { max(36, iconSize + 14) }
    #endif

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(isSelected || isHovered ? Theme.primaryText : Theme.secondaryText)
                .frame(maxWidth: .infinity, minHeight: buttonHeight)
                .background(
                    RoundedRectangle(cornerRadius: SidebarMetrics.rowRadius, style: .continuous)
                        .fill(isSelected ? Theme.rowSelected : isHovered ? Theme.rowHover : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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
