import HermesKit
import SwiftUI

/// A chat in the split view's sidebar, on iPad and the Mac: three lines (`docs/inbox.md` §2).
///
/// ```
/// [•] default                                    2h
///     Fix the RSS feed dates
///     app                                  qwen4-max
/// ```
///
/// Line one is whose chat it is — the profile's face at thumbnail size and its name — with the
/// state in the corner. Line two is the title, which wraps to two lines. Line three is where the
/// chat came from, with the model that ran it at the line's end. No last-message preview: the
/// sidebar's rows are about which chat and what state.
///
/// The words and the state come from the shared `ChatRowReading`, so the two lists can't say
/// different things.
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

    var body: some View {
        let row = ChatRowReading(session: session, workspace: workspace)
        VStack(alignment: .leading, spacing: SidebarMetrics.chatLineSpacing) {
            HStack(alignment: .center, spacing: 6) {
                if session.pinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: SidebarMetrics.chatGlyphSize))
                        .foregroundStyle(Theme.warning)
                        .accessibilityHidden(true)
                }
                ChatProfileAvatar(profile: row.profile, workspace: workspace,
                                  size: SidebarMetrics.chatFaceSize)
                Text(row.profile)
                    .font(SidebarMetrics.chatDetailFont.weight(.medium))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    // A short name ("default") stays whole beside a long state ("Needs you") by
                    // giving up a little size rather than its last letters (`docs/inbox.md` §2).
                    .minimumScaleFactor(0.8)
                    .layoutPriority(1)
                Spacer(minLength: 6)
                // Under the pointer the state gives way to the row's action (`docs/inbox.md` §2):
                // the same corner, one click to settle or un-settle the chat.
                if rowHovered, let hoverAction {
                    ChatRowHoverButton(action: hoverAction)
                        .transition(.opacity)
                } else if let trailingText {
                    Text(trailingText)
                        .font(SidebarMetrics.chatDetailFont.weight(.medium))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                        .transition(.opacity)
                } else {
                    ChatRowStatusBadge(state: row.state, startedAt: row.startedAt,
                                       font: SidebarMetrics.chatDetailFont.weight(.semibold),
                                       showsWorkingWord: true)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.12), value: rowHovered)
            title(row)
                .padding(.top, 1)
            HStack(spacing: 4) {
                Image(systemName: InboxSourceGroup(source: session.source).symbol)
                    .font(.system(size: SidebarMetrics.chatGlyphSize))
                    .foregroundStyle(Theme.tertiaryText)
                    .accessibilityHidden(true)
                Text(SidebarChatRow.sourceText(session))
                    .font(SidebarMetrics.chatMetaFont)
                    .foregroundStyle(Theme.tertiaryText)
                    // A source word is short ("app", "terminal"): it never gives up letters, the
                    // long model name beside it truncates first (`docs/inbox.md` §2).
                    .fixedSize(horizontal: true, vertical: false)
                // The model and any live-work counts close the line, flush right (`docs/inbox.md`
                // §2). In a 240 pt sidebar a long model id truncates first while the live-work
                // chip keeps its full width.
                if row.modelLine != nil || row.liveWork != nil {
                    Spacer(minLength: 8)
                }
                if let modelLine = row.modelLine {
                    Text(modelLine)
                        .font(SidebarMetrics.chatMetaFont)
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .accessibilityHidden(true)
                }
                if let liveWork = row.liveWork {
                    LiveWorkChip(counts: liveWork, font: SidebarMetrics.chatMetaFont)
                        .layoutPriority(1)
                        .padding(.leading, row.modelLine != nil ? 2 : 0)
                }
            }
            .padding(.top, 2)
            if case .failed(let reason) = row.state {
                Text(reason)
                    .font(SidebarMetrics.chatDetailFont)
                    .foregroundStyle(Theme.danger)
                    .lineLimit(1)
                    .padding(.top, 1)
            }
        }
        .padding(.vertical, 7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(trailingText.map { "\(row.spoken), \($0)" } ?? row.spoken)
    }

    /// Line three's left side: where the chat came from — "app", "terminal", "telegram". The
    /// profile already speaks for itself on line one, so it isn't repeated here.
    static func sourceText(_ session: HermesSession) -> String {
        ChatRowSubtitle.platformName(session.source) ?? ""
    }

    private func title(_ row: ChatRowReading) -> some View {
        Text(session.displayTitle)
            .font(SidebarMetrics.chatTitleFont)
            .fixedSize(horizontal: false, vertical: true)
            // While Hermes works the status in the corner is the thing to read.
            .foregroundStyle(row.state == .running ? Theme.secondaryText : Theme.primaryText)
            .lineLimit(2)
    }
}

/// What a chat row offers under the pointer, where its state was (`docs/inbox.md` §2): the verb
/// and its glyph. Main's rows settle, Settled's un-settle.
struct ChatRowHoverAction {
    let title: LocalizedStringKey
    let symbol: String
    let action: () -> Void

    static func settle(_ action: @escaping () -> Void) -> ChatRowHoverAction {
        ChatRowHoverAction(title: "Settle", symbol: "checkmark.circle", action: action)
    }

    static func unsettle(_ action: @escaping () -> Void) -> ChatRowHoverAction {
        ChatRowHoverAction(title: "Un-settle", symbol: "tray.and.arrow.up", action: action)
    }

    static func unsnooze(_ action: @escaping () -> Void) -> ChatRowHoverAction {
        ChatRowHoverAction(title: "Un-snooze", symbol: "bell", action: action)
    }
}

/// The affordance a chat row shows under the pointer, where its state was (`docs/inbox.md` §2):
/// a glyph and the word, one click. It reads as quiet as the state it replaces, and warms to
/// primary ink under its own pointer.
struct ChatRowHoverButton: View {
    let action: ChatRowHoverAction
    @State private var isHovered = false

    var body: some View {
        Button(action: action.action) {
            HStack(spacing: 4) {
                Image(systemName: action.symbol)
                    .font(.system(size: 12, weight: .regular))
                Text(action.title)
                    .font(SidebarMetrics.chatDetailFont)
            }
            .foregroundStyle(isHovered ? Theme.primaryText : Theme.secondaryText)
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(action.title)
        .accessibilityLabel(Text(action.title))
    }
}
