import Foundation
@testable import HermesKit
import Testing

/// The chat list's scope (`docs/inbox.md` §5 Showing): which chats it leaves out, what always
/// stays, what the counts outside the list skip, and when paging stops.
@Suite("Chat scope")
struct ChatScopeTests {
    // MARK: Groups

    @Test func knownSourcesFallIntoTheirGroups() {
        let expected: [String?: ChatSourceGroup] = [
            nil: .hermesApp, "": .hermesApp, "api_server": .hermesApp, "desktop": .hermesApp, "hermes_app": .hermesApp,
            "cli": .terminal, "tui": .terminal,
            "telegram": .telegram, "discord": .discord,
            "slack": .messaging, "whatsapp": .messaging, "signal": .messaging, "email": .messaging, "sms": .messaging,
            "matrix": .messaging, "mattermost": .messaging, "teams": .messaging, "line": .messaging, "feishu": .messaging,
            "acp": .editor, "dashboard": .dashboard, "hermes_browser": .dashboard,
            "cron": .scheduled, "CRON": .scheduled,
        ]
        for (source, group) in expected {
            #expect(ChatSourceGroup(source: source) == group, "\(source ?? "nil")")
        }
    }

    /// Hermes' sources are an open set: a test harness's or a newer platform's land in Other,
    /// never among the person's own chats.
    @Test func unknownSourcesAreOther() {
        for source in ["oneshot", "speed-test", "model-eval-sonnet", "webhook", "something_new"] {
            #expect(ChatSourceGroup(source: source) == .other, "\(source)")
        }
    }

    @Test func groupsListInTheFiltersOrder() {
        #expect(ChatSourceGroup.ordered([.other, .scheduled, .telegram, .hermesApp, .telegram]) == [.hermesApp, .telegram, .scheduled, .other])
    }

    // MARK: Hiding

    private func row(_ source: String? = "api_server", messages: Int? = 4) -> ChatScope.Row {
        ChatScope.Row(source: source, messageCount: messages)
    }

    /// The default: scheduled runs and empty chats out, the rest in, nothing muted hidden.
    @Test func theStandardScopeHidesScheduledRunsAndEmptyChats() {
        let scope = ChatScope.standard
        #expect(scope.hidingReason(row("cron")) == .source(.scheduled))
        #expect(scope.hidingReason(row("cli", messages: 0)) == .empty)
        #expect(scope.shows(row("telegram")))
        #expect(scope.shows(row("oneshot")))
        var muted = row()
        muted.isMuted = true
        #expect(scope.shows(muted))
        // A row that didn't say how many messages it has isn't taken for empty.
        #expect(scope.shows(row(messages: nil)))
    }

    /// An empty scheduled run is hidden as a scheduled run: that's what the hidden line names.
    @Test func theSourceNamesTheReasonFirst() {
        #expect(ChatScope.standard.hidingReason(row("cron", messages: 0)) == .source(.scheduled))
        var scope = ChatScope.standard
        scope.hidesMuted = true
        var mutedEmpty = row(messages: 0)
        mutedEmpty.isMuted = true
        #expect(scope.hidingReason(mutedEmpty) == .empty)
    }

    @Test func pinnedRowsAlwaysShow() {
        var pinned = row("cron", messages: 0)
        pinned.isPinned = true
        var scope = ChatScope.standard
        scope.hidesMuted = true
        pinned.isMuted = true
        #expect(scope.shows(pinned))
    }

    /// Opened from Tasks, a notification or Quick Open, a hidden chat is in the list while it's
    /// open, so the selection always has its row.
    @Test func theOpenChatShows() {
        var open = row("cron", messages: 0)
        open.isOpen = true
        #expect(ChatScope.standard.shows(open))
    }

    /// Hide Empty Chats never takes a chat that has something going on.
    @Test func emptyChatsWithSomethingGoingOnShow() {
        // A new chat whose first message waits for the gateway.
        var waiting = row(messages: 0)
        waiting.isWaiting = true
        #expect(ChatScope.standard.shows(waiting))
        // A turn running: its first message is on its way.
        var live = row(messages: 0)
        live.isLive = true
        #expect(ChatScope.standard.shows(live))
        // Messages this device has that Hermes' row doesn't count yet.
        var here = row(messages: 0)
        here.hasMessagesHere = true
        #expect(ChatScope.standard.shows(here))
        // Running doesn't bring back a source that's hidden: each scheduled run would flash in.
        var running = row("cron", messages: 0)
        running.isLive = true
        #expect(ChatScope.standard.hidingReason(running) == .source(.scheduled))
    }

    /// A chat waiting on the person (an approval, a question) is never hidden, whatever its source.
    @Test func aChatThatNeedsYouShows() {
        var asking = row("cron")
        asking.needsYou = true
        #expect(ChatScope.standard.shows(asking))
    }

    @Test func hideMutedHidesMutedChats() {
        var scope = ChatScope.standard
        scope.hidesMuted = true
        var muted = row()
        muted.isMuted = true
        #expect(scope.hidingReason(muted) == .muted)
    }

    @Test func showingAndHidingAGroup() {
        var scope = ChatScope.standard
        scope.set(.scheduled, shown: true)
        #expect(scope.shows(row("cron")))
        #expect(!scope.isStandard)
        scope.set(.telegram, shown: false)
        #expect(scope.hidingReason(row("telegram")) == .source(.telegram))
        scope.set(.telegram, shown: true)
        scope.set(.scheduled, shown: false)
        #expect(scope.isStandard)
        #expect(ChatScope.everything.shows(row("cron", messages: 0)))
    }

    // MARK: Tally

    @Test func theTallyCountsGroupsAndWhatsHidden() {
        let rows = [row("cron", messages: 0), row("cron"), row("cron"), row("cli", messages: 0), row("cli"), row("telegram")]
        let tally = ChatScope.standard.tally(rows)
        #expect(tally.byGroup == [.scheduled: 3, .terminal: 2, .telegram: 1])
        #expect(tally.groups == [.terminal, .telegram, .scheduled])
        #expect(tally.hidden == [.source(.scheduled): 3, .empty: 1])
        #expect(tally.hiddenCount == 4)
        #expect(tally.soleReason == nil)
        #expect(tally.empty == 2)
        #expect(ChatScope.standard.tally(rows.prefix(3)).soleReason == .source(.scheduled))
        #expect(ChatScope.everything.tally(rows).hiddenCount == 0)
    }

    // MARK: Saving

    @Test func theScopeReadsBackAndSkipsGroupsItDoesntKnow() throws {
        var scope = ChatScope.standard
        scope.set(.other, shown: false)
        scope.hidesMuted = true
        let data = try JSONEncoder().encode(scope)
        #expect(try JSONDecoder().decode(ChatScope.self, from: data) == scope)
        let newer = Data(#"{"hiddenGroups":["scheduled","fromTheFuture"],"hidesEmpty":false}"#.utf8)
        let read = try JSONDecoder().decode(ChatScope.self, from: newer)
        #expect(read.hiddenGroups == [.scheduled])
        #expect(!read.hidesEmpty)
        #expect(!read.hidesMuted)
    }

    // MARK: Counts outside the list

    /// What the person saw: a badge of 3 on the drawer button with nothing unread in the list,
    /// the news being scheduled runs the list leaves out.
    @Test func chatsOutOfScopeDontCount() {
        let hidden: Set<String> = ["cron_a", "cron_b"]
        let rows = ["cron_a", "cron_b", "chat_a", "bot:ops"]
        let counted = rows.filter { BadgeScope.counts($0, isUnread: true, open: nil, isMuted: false, hiddenBots: [], outOfScope: hidden) }
        #expect(counted == ["chat_a", "bot:ops"])
        // Shown again, they count again.
        #expect(BadgeScope.counts("cron_a", isUnread: true, open: nil, isMuted: false, hiddenBots: []))
    }

    /// The service extension and the plugin don't count a hidden source's chats either, under
    /// its session id or its lineage key.
    @Test func chatsOutOfScopeArentCountable() {
        let ids: Set<String> = ["s1", "root1", "s2", "cron_9"]
        #expect(BadgeScope.countable(ids, outOfScope: [(id: "cron_9", key: "cron_9"), (id: "s1", key: "root1")]) == ["s2"])
    }

    // MARK: Paging

    /// Runs one fill the way the list does: a page, then more while it continues.
    private func fill(_ paging: inout ScopedPaging, shownPerPage: [Int], hasMoreAfter pages: Int) -> Int {
        var shown = 0
        var loaded = 0
        paging.begin()
        repeat {
            shown += shownPerPage[min(loaded, shownPerPage.count - 1)]
            loaded += 1
            paging.pageLoaded()
        } while paging.continues(shown: shown, hasMore: loaded < pages)
        paging.finish(shown: shown, hasMore: loaded < pages)
        return loaded
    }

    /// A gateway whose older pages are all scheduled runs: one fill fetches a few pages, then
    /// the list waits for the person instead of walking the whole history.
    @Test func aFillStopsAtItsLimitWhenNothingShows() {
        var paging = ScopedPaging(screenful: 40, pageLimit: 6)
        let loaded = fill(&paging, shownPerPage: [3, 0], hasMoreAfter: 100)
        #expect(loaded == 6)
        #expect(paging.waitsForPerson)
        // The person asks for more: another fill.
        #expect(fill(&paging, shownPerPage: [0], hasMoreAfter: 100) == 6)
        paging.reset()
        #expect(!paging.waitsForPerson)
    }

    /// Pages that fill the screen: one page, as without a scope.
    @Test func aFillStopsOnceAScreenfulShows() {
        var paging = ScopedPaging(screenful: 40, pageLimit: 6)
        #expect(fill(&paging, shownPerPage: [50], hasMoreAfter: 100) == 1)
        #expect(!paging.waitsForPerson)
        // Mostly hidden: it goes on until a screenful shows.
        #expect(fill(&paging, shownPerPage: [12], hasMoreAfter: 100) == 4)
        #expect(!paging.waitsForPerson)
    }

    /// Nothing more on the gateway: it stops, and there's nothing to wait for.
    @Test func aFillEndsWithTheList() {
        var paging = ScopedPaging(screenful: 40, pageLimit: 6)
        #expect(fill(&paging, shownPerPage: [0], hasMoreAfter: 2) == 2)
        #expect(!paging.waitsForPerson)
        #expect(!paging.continues(shown: 0, hasMore: false))
    }
}
