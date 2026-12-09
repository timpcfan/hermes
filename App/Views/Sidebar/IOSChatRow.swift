import HermesKit
import SwiftUI

/// A chat in the iPhone's list (`ux-design-v4.html` Panel 5, `INTERFACES.md` §3.4): slim 2-line
/// layout with the repeated Profile avatar and name removed (the horizontal Profile strip above
/// already names the single active Profile).
///
/// ```
/// [pin] Fix the RSS feed dates                        2h
///       [icon] terminal                        qwen4-max
/// ```
///
/// Line one is the title (semibold when unread, regular when read, secondary ink while running;
/// up to two lines) with the status badge flush right. Line two opens with the source icon and
/// word (`app`, `terminal`, `telegram`…) and closes with the model name and any `LiveWorkChip`
/// flush right.
///
/// The row reads its own state through `ChatRowReading`, so a reply streaming in another chat
/// redraws that row, not this one (`docs/inbox.md` §3).
struct IOSChatRow: View {
    let session: HermesSession
    let workspace: BotWorkspace
    /// The corner's words in place of the chat's state: "2h", "Indefinitely" on a Snoozed row
    /// (`docs/inbox.md` §2a Snoozed). Nil elsewhere.
    var trailingText: String?

    /// The width a pinned row's pin takes on both lines, so a pinned chat's title and its source
    /// line start at the same x (`docs/inbox.md` §10).
    private static let pinWidth: CGFloat = 10

    var body: some View {
        let row = ChatRowReading(session: session, workspace: workspace)
        VStack(alignment: .leading, spacing: InboxMetrics.lineSpacing) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                pinSlot
                title(row)
                Spacer(minLength: 8)
                if let trailingText {
                    Text(trailingText)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.top, 1)
                } else {
                    ChatRowStatusBadge(state: row.state, startedAt: row.startedAt)
                        .padding(.top, 1)
                }
            }
            subtitleLine(row)
            if case .failed(let reason) = row.state {
                HStack(spacing: 8) {
                    pinGutter
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(Theme.danger)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(trailingText.map { "\(row.spoken), \($0)" } ?? row.spoken)
    }

    /// The pin, in a slot of its own on line one. Line two leaves the same slot empty
    /// (`pinGutter`), which keeps a pinned chat's two lines flush (`pinWidth`).
    @ViewBuilder private var pinSlot: some View {
        if session.pinned {
            Image(systemName: "pin.fill")
                .font(.caption2)
                .foregroundStyle(Theme.warning)
                .frame(width: Self.pinWidth)
                .accessibilityHidden(true)
        }
    }

    /// Line two's half of a pinned row's pin slot: as wide as the pin, and invisible.
    @ViewBuilder private var pinGutter: some View {
        if session.pinned {
            Color.clear
                .frame(width: Self.pinWidth, height: 1)
                .accessibilityHidden(true)
        }
    }

    private func title(_ row: ChatRowReading) -> some View {
        Text(session.displayTitle)
            // Unread titles stand out in semibold; read titles step back to regular weight
            // (`INTERFACES.md` §3.4).
            .font(row.isUnread ? InboxMetrics.unreadTitleFont : InboxMetrics.titleFont)
            .fixedSize(horizontal: false, vertical: true)
            // Running fades the title, so the status on the right leads while Hermes works.
            .foregroundStyle(row.state == .running ? Theme.secondaryText : Theme.primaryText)
            .lineLimit(2)
    }

    /// Line two: external source icon and word (`terminal`, `telegram`…; omitted for the default
    /// app/desktop source), then the model name and any live-work counts (`INTERFACES.md` §3.4).
    /// `LiveWorkChip` always sits flush trailing, aligned with line one's timestamp/status axis.
    ///
    /// TODO(FIX-A): `LiveActivity.swift` data-side causes for missing iPhone live-work counts:
    /// 1. `triggerRosterPoll()` cancels `rosterTask` and spawns a new poll while `isPollingRoster`
    ///    is still `true` on the suspended task, causing `guard !isPollingRoster` to drop the
    ///    initial multi-profile poll triggered by `sessionsListUpdated()` after `rosterConnected()`.
    /// 2. `rosterProfiles(in:home:)` derives targets solely from `allSessions` (omitting
    ///    `selectedProfile` / `roster.profiles` and pruning them), and a single profile's transient
    ///    error breaks the loop into global backoff (`20s…300s`).
    /// 3. `poll()` awaits `projects.activeSessions()` before `pollRosterIfNeeded`, serializing
    ///    roster updates behind `session.active_list`.
    /// 4. Attached Bot Main Chats (`bot:<name>`) miss `LiveWorkRoster.read(forKey:)` (parsed under
    ///    `homeProfile` with literal `"bot:<name>"`), and unattached Snoozed rows are skipped in
    ///    `refresh()` (`allSessions` excludes archived/snoozed rows).
    /// 5. On iPhone push/pop, `IOSChatList.onAppear` → `listAppeared()` runs `poll(forceRoster: false)`
    ///    which skips `subagent.roster` for up to 10 s after returning from a chat.
    @ViewBuilder
    private func subtitleLine(_ row: ChatRowReading) -> some View {
        let sourceGroup = InboxSourceGroup(source: session.source)
        let showsSource = sourceGroup != .thisApp
        let sourceWord = ChatRowSubtitle.platformName(session.source) ?? ""
        if showsSource || row.modelLine != nil || row.liveWork != nil {
            HStack(spacing: 5) {
                pinGutter
                if showsSource {
                    Image(systemName: sourceGroup.symbol)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.mutedMetaText)
                        .accessibilityHidden(true)
                    if !sourceWord.isEmpty {
                        Text(sourceWord)
                            .font(.footnote)
                            .foregroundStyle(Theme.mutedMetaText)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    if row.modelLine != nil || row.liveWork != nil {
                        Spacer(minLength: 8)
                    }
                }
                if let modelLine = row.modelLine {
                    Text(modelLine)
                        .font(.footnote)
                        .foregroundStyle(Theme.mutedMetaText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .accessibilityHidden(true)
                }
                if !showsSource, row.liveWork != nil {
                    Spacer(minLength: 8)
                }
                if let liveWork = row.liveWork {
                    liveWorkView(liveWork, leadingPad: showsSource && row.modelLine != nil ? 2 : 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func liveWorkView(_ counts: LiveWorkCounts, leadingPad: CGFloat) -> some View {
        #if DEBUG
        assert(!counts.isEmpty, "IOSChatRow rendered liveWorkView with empty counts for \(session.stableID)")
        return LiveWorkChip(counts: counts, font: .footnote)
            .layoutPriority(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.leading, leadingPad)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.yellow.opacity(0.2))
            )
            .accessibilityIdentifier("chatRow.liveWork.\(session.stableID)")
        #else
        return LiveWorkChip(counts: counts, font: .footnote)
            .layoutPriority(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.leading, leadingPad)
        #endif
    }
}
