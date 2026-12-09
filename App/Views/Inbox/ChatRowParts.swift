import HermesKit
import HermesPush
import SwiftUI

/// What a chat row shows, read from the workspace in one place so the iPhone's list and the
/// split view's sidebar draw the same words and state (`docs/inbox.md` §10). Every value is read
/// while the row draws, so an activity line or an unread mark moving redraws the row that owns it.
struct ChatRowReading {
    let session: HermesSession
    let workspace: BotWorkspace

    var key: String { session.stableID }

    var line: ActivityLine? { workspace.activity.line(for: key) }

    /// Running helpers and/or background processes for this chat (`subagent.roster` merged with
    /// attached events), isolated to this row's `Slot` (`docs/inbox.md` §2, §10).
    var liveWork: LiveWorkCounts? {
        guard let counts = workspace.activity.liveWork(for: key), !counts.isEmpty else { return nil }
        return counts
    }

    var isWaiting: Bool { workspace.waitingChat(forKey: key) != nil }

    var state: ChatRowState {
        ChatRowState(line: line, isWaiting: isWaiting, isUnread: isUnread,
                     endedAt: session.endedAt, lastActive: session.lastActive)
    }

    var profile: String {
        ProfileRows.profileName(of: session, home: workspace.bot.profileName)
    }

    var subtitle: String {
        ChatRowSubtitle.text(source: session.source, profile: profile, project: session.projectName)
    }

    var isUnread: Bool {
        let badge = workspace.unread.badge(for: key)
        let marked = badge.isUnread || workspace.unread.readMark(for: key) == .markedUnread
        // A running turn is its own news; the dot comes back when it lands.
        return marked && !(line?.isLive == true)
    }

    var isMuted: Bool { workspace.unread.isMuted(key) }

    /// The chat's model, when the gateway serves one. The reasoning level stays out of the row
    /// (`docs/inbox.md` §10): beside the profile it read as noise.
    var modelLine: String? {
        ChatRowSubtitle.modelLine(model: session.model)
    }

    /// When the running turn started, best first: the attached conversation's turn, the moment the
    /// message went out here, the first sight of the chat running this launch, then the session's
    /// own last activity (the prompt that started the turn). The earliest of the fallbacks wins, so
    /// a session that updates while a reply streams doesn't restart the clock.
    var startedAt: Date? {
        if let started = workspace.loadedConversation(forKey: key)?.live?.turn.startedAt { return started }
        if isWaiting, let sent = workspace.lastSentAt[key] { return sent }
        let seen = workspace.activity.runningStart(for: key)
        return [seen, session.lastActive].compactMap { $0 }.min()
    }

    /// The row as VoiceOver reads it: the title, where it came from, its model, its marks, then
    /// what it is doing.
    var spoken: String {
        var parts = [session.displayTitle, subtitle]
        if let modelLine { parts.append(modelLine) }
        if isUnread { parts.append(String(localized: "unread")) }
        if session.pinned { parts.append(String(localized: "pinned")) }
        if isMuted { parts.append(String(localized: "muted")) }
        switch state {
        case .running:
            if let startedAt {
                parts.append(String(localized: "running for \(ChatRowDuration.short(Date.now.timeIntervalSince(startedAt)))"))
            } else {
                parts.append(String(localized: "running"))
            }
        case .done:
            parts.append(String(localized: "done"))
        case .ended(let date):
            if let date { parts.append(String(localized: "ended \(Formatting.relativePhrase(date))")) }
        case .needsYou:
            parts.append(String(localized: "needs you"))
        case .failed(let reason):
            parts.append(String(localized: "failed"))
            parts.append(reason)
        }
        if let liveWork {
            if liveWork.subagents > 0 {
                parts.append(liveWork.subagents == 1
                    ? String(localized: "1 helper")
                    : String(localized: "\(liveWork.subagents) helpers"))
            }
            if liveWork.processes > 0 {
                parts.append(liveWork.processes == 1
                    ? String(localized: "1 background process")
                    : String(localized: "\(liveWork.processes) background processes"))
            }
        }
        return parts.joined(separator: ", ")
    }
}

/// Running helpers (`person.2`) and background processes (`apple.terminal`) at a chat row's
/// trailing end (`docs/inbox.md` §2, §10): working blue, monospaced digits, fixed width so a long
/// model name beside it truncates first. Renders nothing when both counts are zero.
struct LiveWorkChip: View {
    let counts: LiveWorkCounts
    var font: Font = .footnote

    var body: some View {
        if !counts.isEmpty {
            HStack(spacing: 6) {
                if counts.subagents > 0 {
                    badge(symbol: "person.2", count: counts.subagents)
                }
                if counts.processes > 0 {
                    badge(symbol: "apple.terminal", count: counts.processes)
                }
            }
            .font(font)
            .foregroundStyle(Theme.working)
            .fixedSize()
            .accessibilityHidden(true)
        }
    }

    private func badge(symbol: String, count: Int) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .imageScale(.small)
            Text("\(count)")
                .monospacedDigit()
        }
    }
}

/// The profile's avatar: its Bot's photo or drawn face when it has one, otherwise its first letter
/// on the name's stable colour. No unread dot: an unread chat's state already says Done, and a
/// second mark on the same row repeated it (`docs/inbox.md` §2).
struct ChatProfileAvatar: View {
    let profile: String
    let workspace: BotWorkspace
    var size: CGFloat = InboxMetrics.faceSize

    private var appearance: BotAppearance? {
        guard let roster = workspace.roster, let bot = roster.bot(named: profile) else { return nil }
        return roster.appearance(for: bot)
    }

    var body: some View {
        Group {
            if let appearance, let source = appearance.imageURL, FaceImageCache.canDraw(source),
               let image = FaceImageCache.image(for: source) {
                Image(platformImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            } else if let appearance {
                StillFace(look: appearance.look, size: size)
                    .frame(width: size, height: size)
            } else {
                monogram
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var monogram: some View {
        let color = ProfileMonogram.color(for: profile)
        return RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(Color(color))
            .overlay {
                Text(ProfileMonogram.initial(profile))
                    .font(.system(size: size * 0.44, weight: .bold))
                    .foregroundStyle(Color(color.eye))
            }
    }
}

/// The row's trailing state: a dashed green ring and the running time, a green check and Done, how
/// long ago a read chat ended, an orange mark and Needs you, or a red mark and Failed.
struct ChatRowStatusBadge: View {
    let state: ChatRowState
    let startedAt: Date?
    /// The iPhone's `.footnote`; the sidebar's smaller type passes its own.
    var font = Font.footnote.weight(.semibold)
    /// Glyph size for status symbols (`Done`, `Needs you`, `Failed`).
    var symbolSize: CGFloat = 13.5
    /// The Mac's sidebar writes the word "Working" beside the ring; the iPhone and iPad show the
    /// ring and the running time alone (`docs/inbox.md` §2, §10).
    var showsWorkingWord = false

    var body: some View {
        Group {
            switch state {
            case .running:
                if let startedAt {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        runningLabel(text: runningText(ChatRowDuration.short(context.date.timeIntervalSince(startedAt))))
                    }
                } else {
                    runningLabel(text: runningText(nil))
                }
            case .done:
                label(symbol: "checkmark.circle", text: String(localized: "Done"), color: Theme.success)
            case .ended(let date):
                if let date { ChatRowAgoText(date: date) }
            case .needsYou:
                label(symbol: "exclamationmark.circle.fill", text: String(localized: "Needs you"), color: Theme.warning)
            case .failed:
                label(symbol: "exclamationmark.circle.fill", text: String(localized: "Failed"), color: Theme.danger)
            }
        }
        .font(font)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityHidden(true)
    }

    private func label(symbol: String, text: String, color: Color) -> some View {
        label(text: text, color: color) {
            Image(systemName: symbol)
                .font(.system(size: symbolSize, weight: .regular))
        }
    }

    /// A running chat: the dashed ring in the working blue, with the time, or the word "Working"
    /// where the sidebar asks for it. With neither, the ring stands alone.
    private func runningLabel(text: String?) -> some View {
        label(text: text, color: Theme.working) {
            DashedStatusRing()
        }
    }

    /// What a running chat says: its time, and on the Mac the word before it — "Working · 4m 12s".
    /// Without a start time the word stands alone where the sidebar asks for it.
    private func runningText(_ duration: String?) -> String? {
        let word = showsWorkingWord ? String(localized: "Working") : nil
        switch (word, duration) {
        case let (word?, duration?): return "\(word) · \(duration)"
        case let (word?, nil): return word
        case let (nil, duration?): return duration
        case (nil, nil): return nil
        }
    }

    private func label(text: String?, color: Color, @ViewBuilder icon: () -> some View) -> some View {
        HStack(spacing: 5) {
            icon()
            if let text {
                Text(text)
                    .monospacedDigit()
            }
        }
        .foregroundStyle(color)
    }
}

/// How long ago a read chat ended ("2h", "3d"), quiet beside the other states. It redraws only
/// when its words change, never on a clock.
struct ChatRowAgoText: View {
    let date: Date

    var body: some View {
        TimelineView(Schedule(date: date)) { context in
            Text(ChatRowAgo.text(context.date.timeIntervalSince(date)))
                .fontWeight(.regular)
                .monospacedDigit()
                .foregroundStyle(Theme.mutedMetaText)
        }
    }

    /// The moments the words change (`ChatRowAgo.nextChange`), and only those.
    nonisolated struct Schedule: TimelineSchedule {
        let date: Date

        func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
            AnySequence(sequence(first: startDate) { [date] now in
                date.addingTimeInterval(ChatRowAgo.nextChange(after: now.timeIntervalSince(date)))
            })
        }
    }
}

/// The running turn's dashed ring (`mockup-v2.html`): still, never a spinner.
struct DashedStatusRing: View {
    var body: some View {
        Circle()
            .stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [3.4, 2.8]))
            .frame(width: 15, height: 15)
    }
}
