import HermesKit
import SwiftUI

// The Chats inbox's region parts (`docs/inbox.md` §2a, after t3code's sidebar): the Working,
// Snoozed and Settled headers, Settled's slim rows and its paging, and the snooze menus. They are
// plain rows of the one sidebar `List`, not `Section`s, so the list keeps one identity and a
// collapsed region keeps no rows.

/// "Working 2 ⌄" / "Settled 73 ›": a region's header, which folds it. The count sits by the
/// chevron, as in t3code; a dot says something moved in a folded Settled.
struct InboxRegionHeader: View {
    let title: String
    let count: Int?
    @Binding var isExpanded: Bool
    /// A settled chat ran elsewhere since it was settled (never an unread count).
    var showsActivity = false

    var body: some View {
        Button {
            withAnimation(Theme.snappy) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 6) {
                Text(title)
                if showsActivity {
                    Circle()
                        .fill(Theme.secondaryText)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 8)
                if let count {
                    Text(count, format: .number)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .font(SidebarMetrics.sectionFont)
            .foregroundStyle(Theme.tertiaryText)
            .padding(.top, 14)
            .padding(.bottom, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(SidebarRowInsets())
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

/// A settled chat (`docs/inbox.md` §2a): one slim line, a shade quieter than the inbox's rows,
/// with its title and time. It reads the selection itself, like the inbox's rows.
struct SettledRow: View {
    let session: HermesSession
    let workspace: BotWorkspace

    var body: some View {
        let item = SidebarItem.session(session.stableID)
        let date = session.lastActive ?? session.startedAt
        // Every profile's chats in one list: the row says whose it is (`docs/inbox.md` §9).
        let mark = workspace.listsEveryProfile
            ? ProfileRows.badge(profile: ProfileRows.profileName(of: session, home: workspace.bot.profileName), project: session.projectName)
            : nil
        SidebarRow(isSelected: workspace.selection == item, height: InboxMetrics.slimRowHeight) {
            workspace.pick(item)
        } label: {
            HStack(spacing: 8) {
                Text(session.displayTitle)
                    .font(InboxMetrics.titleFont)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                if session.pinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: InboxMetrics.glyphSize))
                        .foregroundStyle(Theme.tertiaryText)
                        .accessibilityHidden(true)
                }
                if let mark { RowProfileMark(text: mark) }
                Spacer(minLength: 8)
                if let date { InboxTimeText(date: date) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(session, date: date, mark: mark))
    }

    /// "Router firmware update, money, settled, pinned, Yesterday".
    static func spoken(_ session: HermesSession, date: Date?, mark: String? = nil) -> String {
        var parts = [session.displayTitle]
        if let mark { parts.append(mark) }
        parts.append(String(localized: "settled"))
        if session.pinned { parts.append(String(localized: "pinned")) }
        if let date { parts.append(InboxTimeText.spoken(date)) }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Snoozed (`docs/inbox.md` §2a Snoozed, §5 Snooze)

extension SnoozeDuration {
    /// What the menu calls it.
    var title: String {
        switch self {
        case .hour: String(localized: "1 hour")
        case .tonight: String(localized: "Tonight")
        case .tomorrow: String(localized: "Tomorrow")
        case .threeDays: String(localized: "3 days")
        case .week: String(localized: "1 week")
        case .always: String(localized: "Indefinitely")
        }
    }
}

/// What a Snoozed row says at its end: the plugin's own clock, so a phone whose clock is off never
/// says "2h" for a chat that has minutes left (`docs/inbox.md` §2a Snoozed).
enum SnoozedTimeText {
    static func short(for session: HermesSession, workspace: BotWorkspace) -> String? {
        guard let entry = workspace.snoozed.entry(forKey: session.stableID) else { return nil }
        return SnoozeTimeText.short(until: entry.until, now: workspace.snoozed.list.serverNow())
    }
}

/// The lengths a chat can be set aside for (`docs/inbox.md` §5 Snooze), as a submenu: Main's
/// Snooze, and a snoozed chat's Change Snooze. Every item greys out when the plugin can't take the
/// write — not installed, a schema this app doesn't know, or a gateway that's away.
struct SnoozeMenuContent: View {
    let workspace: BotWorkspace
    let session: HermesSession
    /// The chat is already snoozed: the pick changes its countdown.
    var isChange = false
    let onPick: (SnoozeDuration) -> Void
    let onCustom: () -> Void

    var body: some View {
        let now = Date.now
        let canSnooze = workspace.snoozed.canWrite(session)
        ForEach(SnoozeDuration.offered(now: now)) { duration in
            Button(duration.title) { onPick(duration) }
                .disabled(!canSnooze)
        }
        Divider()
        Button("Custom…") { onCustom() }
            .disabled(!canSnooze)
    }
}

/// A custom snooze being set, for the sheet's identity: which chat, whether its countdown is being
/// changed, and the time the picker starts at.
struct SnoozeCustom: Identifiable {
    let session: HermesSession
    var isChange = false
    var date = Date.now.addingTimeInterval(3600)

    var id: String { session.stableID }
}

/// "Snooze until": a date and time for the chat to come back, at least a minute out
/// (`docs/inbox.md` §5 Snooze).
struct SnoozeCustomSheet: View {
    let title: String
    let isChange: Bool
    let onSnooze: (Date) -> Void

    @State private var date: Date
    @Environment(\.dismiss) private var dismiss

    init(title: String, isChange: Bool, date: Date, onSnooze: @escaping (Date) -> Void) {
        self.title = title
        self.isChange = isChange
        self.onSnooze = onSnooze
        _date = State(initialValue: date)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Bring back", selection: $date, in: Date.now.addingTimeInterval(61)...)
                        .datePickerStyle(.compact)
                } footer: {
                    Text(title)
                        .lineLimit(2)
                }
            }
            .navigationTitle(isChange ? "Change Snooze" : "Snooze")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isChange ? "Change" : "Snooze") {
                        onSnooze(date)
                        dismiss()
                    }
                    .disabled(!SnoozeDuration.isCustomValid(date, now: .now))
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
    }
}

/// "Show 25 more" at the end of an open Settled region, while Hermes has more (a page on its way
/// shows skeleton rows on first load, and an inline spinner + disabled state on subsequent pages).
struct SettledMoreRow: View {
    let settled: SettledChats

    @Environment(SidebarHoverModel.self) private var hoverModel: SidebarHoverModel?

    var body: some View {
        let hoverTarget = SidebarHoverModel.Target.row("sidebar.settledMore")
        let isHovered = !settled.isLoading && (hoverModel?.isHovered(hoverTarget) ?? false)
        Button {
            Task { await settled.loadMore() }
        } label: {
            HStack(spacing: 6) {
                if settled.isLoading {
                    Spinner(size: .small)
                    Text("Loading…")
                } else {
                    Text("Show \(SettledList.morePage) more")
                }
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(isHovered ? Theme.primaryText : Theme.secondaryText)
            .frame(maxWidth: .infinity, minHeight: InboxMetrics.slimRowHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(settled.isLoading)
        .onHover { hoverModel?.set(hoverTarget, hovering: $0 && !settled.isLoading) }
        .listRowInsets(SidebarMetrics.rowInsets)
        .listRowSeparator(.hidden)
        .listRowBackground(
            RoundedRectangle(cornerRadius: SidebarMetrics.rowRadius, style: .continuous)
                .fill(isHovered ? Theme.rowHover : .clear)
                .padding(.horizontal, SidebarMetrics.listInset)
                .animation(.easeOut(duration: 0.12), value: isHovered)
        )
    }
}
