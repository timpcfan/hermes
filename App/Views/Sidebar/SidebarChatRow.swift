import HermesKit
import SwiftUI

/// A chat in the split view's sidebar, on iPad and the Mac: two slim lines once a single profile
/// is selected in the Profile Rail.
///
/// ```
/// [pin] Fix the RSS feed dates                   ✓ Done
/// app                                        qwen4-max
/// ```
///
/// Line one is the optional pin mark, the title (semibold while unread, regular once read, up to
/// two lines), and the trailing status (or Settle / Un-settle on pointer hover). Line two is where
/// the chat came from on the left and the model plus any live-work chip on the right.
struct SidebarChatRow: View {
    let session: HermesSession
    let workspace: BotWorkspace
    /// What the row offers at the line's end under the pointer, in place of its state
    /// (`docs/inbox.md` §2): Settle in Main, Un-settle in Settled. Nil where there's nothing to
    /// offer yet — a chat whose first message still waits for the gateway.
    var hoverAction: ChatRowHoverAction?
    /// The corner's words in place of the chat's state: "2h", "Indefinitely" on a Snoozed row
    /// (`docs/inbox.md` §2a Snoozed). Nil elsewhere.
    var trailingText: String?

    @Environment(\.sidebarRowHovered) private var rowHovered
    @Environment(\.sidebarRowSelected) private var rowSelected

    var body: some View {
        let row = ChatRowReading(session: session, workspace: workspace)
        let showsHoverButton = rowHovered && hoverAction != nil
        let sourceGroup = InboxSourceGroup(source: session.source)
        let showsSource = sourceGroup != .thisApp
        let sourceWord = SidebarChatRow.sourceText(session)
        let hasMetaLine = showsSource || row.modelLine != nil || row.liveWork != nil

        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if session.pinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: SidebarMetrics.chatGlyphSize))
                        .foregroundStyle(Theme.warning)
                        .accessibilityHidden(true)
                }
                title(row)
                Spacer(minLength: 6)
                // Always keep the regular status/timestamp in layout so hovering never narrows the
                // title or reflows a 1-line title into 2 lines.
                trailingStatus(row)
                    .opacity(showsHoverButton ? 0 : 1)
            }
            .overlay(alignment: .trailing) {
                if let hoverAction {
                    let fadeColor = rowSelected ? Theme.rowSelectedOpaque : Theme.rowHoverOpaque
                    HStack(spacing: 0) {
                        LinearGradient(
                            colors: [.clear, fadeColor],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 18)
                        .allowsHitTesting(false)
                        VStack {
                            ChatRowHoverButton(action: hoverAction)
                        }
                        .frame(maxHeight: .infinity)
                        .background(fadeColor)
                    }
                    .opacity(showsHoverButton ? 1 : 0)
                    .allowsHitTesting(showsHoverButton)
                }
            }
            .animation(.easeOut(duration: 0.12), value: showsHoverButton)

            if hasMetaLine {
                HStack(spacing: 4) {
                    if showsSource {
                        Image(systemName: sourceGroup.symbol)
                            .font(.system(size: SidebarMetrics.chatGlyphSize))
                            .foregroundStyle(Theme.mutedMetaText)
                            .accessibilityHidden(true)
                        if !sourceWord.isEmpty {
                            Text(sourceWord)
                                .font(SidebarMetrics.chatMetaFont)
                                .foregroundStyle(Theme.mutedMetaText)
                                // A source word is short ("terminal", "telegram"): it never gives
                                // up letters, the long model name beside it truncates first.
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        if row.modelLine != nil || row.liveWork != nil {
                            Spacer(minLength: 8)
                        }
                    }
                    if let modelLine = row.modelLine {
                        Text(modelLine)
                            .font(SidebarMetrics.chatMetaFont)
                            .foregroundStyle(Theme.mutedMetaText)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .accessibilityHidden(true)
                    }
                    if !showsSource, row.liveWork != nil {
                        Spacer(minLength: row.modelLine != nil ? 8 : 0)
                    }
                    if let liveWork = row.liveWork {
                        LiveWorkChip(counts: liveWork, font: SidebarMetrics.chatMetaFont)
                            .layoutPriority(2)
                            .padding(.leading, showsSource && row.modelLine != nil ? 2 : 0)
                    }
                }
            }
            if case .failed(let reason) = row.state {
                Text(reason)
                    .font(SidebarMetrics.chatDetailFont)
                    .foregroundStyle(Theme.danger)
                    .lineLimit(1)
                    .padding(.top, 1)
            }
        }
        .padding(.vertical, 8.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(trailingText.map { "\(row.spoken), \($0)" } ?? row.spoken)
    }

    @ViewBuilder
    private func trailingStatus(_ row: ChatRowReading) -> some View {
        if let trailingText {
            Text(trailingText)
                .font(SidebarMetrics.chatDetailFont.weight(.medium))
                .foregroundStyle(Theme.mutedMetaText)
                .lineLimit(1)
        } else {
            ChatRowStatusBadge(
                state: row.state,
                startedAt: row.startedAt,
                font: SidebarMetrics.chatDetailFont.weight(.semibold),
                symbolSize: 12,
                showsWorkingWord: false
            )
        }
    }

    /// Line two's left side: where the chat came from — "app", "terminal", "telegram".
    static func sourceText(_ session: HermesSession) -> String {
        ChatRowSubtitle.platformName(session.source) ?? ""
    }

    private func title(_ row: ChatRowReading) -> some View {
        Text(session.displayTitle)
            .font(row.isUnread ? SidebarMetrics.chatUnreadTitleFont : SidebarMetrics.chatReadTitleFont)
            .fixedSize(horizontal: false, vertical: true)
            // While Hermes works the status in the corner is the thing to read.
            .foregroundStyle(row.state == .running ? Theme.secondaryText : Theme.primaryText)
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What a chat row offers under the pointer, where its state was (`docs/inbox.md` §2): the verb
/// and its glyph. Main's rows settle, Settled's un-settle.
struct ChatRowHoverAction {
    let title: LocalizedStringKey
    let symbol: String
    let action: () -> Void

    static func settle(_ action: @escaping () -> Void) -> ChatRowHoverAction {
        ChatRowHoverAction(title: "Settle", symbol: "tray.and.arrow.down", action: action)
    }

    static func unsettle(_ action: @escaping () -> Void) -> ChatRowHoverAction {
        ChatRowHoverAction(title: "Un-settle", symbol: "tray.and.arrow.up", action: action)
    }

    static func unsnooze(_ action: @escaping () -> Void) -> ChatRowHoverAction {
        ChatRowHoverAction(title: "Un-snooze", symbol: "bell", action: action)
    }
}

/// The affordance a chat row floats at the trailing edge of line one under the pointer
/// (`docs/inbox.md` §2): a subtle pill over a fade mask, flush with the timestamp axis so hovering
/// never reflows the title.
struct ChatRowHoverButton: View {
    let action: ChatRowHoverAction
    @Environment(\.appearsActive) private var appearsActive
    @State private var isHovered = false

    var body: some View {
        Button(action: action.action) {
            HStack(spacing: 4) {
                Image(systemName: action.symbol)
                    .font(.system(size: 12, weight: .regular))
                Text(action.title)
                    .font(SidebarMetrics.chatDetailFont.weight(.medium))
            }
            .foregroundStyle(isHovered ? Theme.primaryText : Theme.secondaryText)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(
                Capsule()
                    .fill(isHovered ? Theme.hoverPillFillHover : Theme.hoverPillFill)
            )
            .overlay(
                Capsule()
                    .strokeBorder(isHovered ? Theme.separator.opacity(0.45) : Theme.hairline, lineWidth: 0.5)
            )
            .shadow(color: Color.black.opacity(0.06), radius: 2, y: 1)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 }
        .onDisappear { isHovered = false }
        .onChange(of: appearsActive) { _, active in
            if !active { isHovered = false }
        }
        .help(action.title)
        .accessibilityLabel(Text(action.title))
    }
}
