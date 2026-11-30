import Foundation
import Testing
@testable import HermesKit

@Suite("Inbox scope")
struct InboxScopeTests {
    private static func session(source: String?, messages: Int? = 3, pinned: Bool = false) -> HermesSession {
        var session = HermesSession(id: UUID().uuidString)
        session.source = source
        session.messageCount = messages
        session.pinned = pinned
        return session
    }

    @Test func sourcesFallIntoTheirGroups() {
        #expect(InboxSourceGroup(source: nil) == .thisApp)
        #expect(InboxSourceGroup(source: "api_server") == .thisApp)
        #expect(InboxSourceGroup(source: " Desktop ") == .thisApp)
        #expect(InboxSourceGroup(source: "telegram") == .telegram)
        #expect(InboxSourceGroup(source: "discord") == .discord)
        #expect(InboxSourceGroup(source: "cli") == .terminal)
        #expect(InboxSourceGroup(source: "tui") == .terminal)
        #expect(InboxSourceGroup(source: "acp") == .editor)
        #expect(InboxSourceGroup(source: "cron") == .scheduled)
        #expect(InboxSourceGroup(source: "slack") == .other)
    }

    @Test func theStandardScopeHoldsEveryChatButRunsAndEmptyOnes() {
        let scope = InboxScope.standard
        #expect(scope.isStandard)
        #expect(scope.holds(Self.session(source: "telegram")))
        #expect(scope.holds(Self.session(source: nil)))
        #expect(!scope.holds(Self.session(source: "cron")))
        #expect(!scope.holds(Self.session(source: nil, messages: 0)))
        // A count Hermes didn't give isn't taken for empty.
        #expect(scope.holds(Self.session(source: nil, messages: nil)))
        #expect(!scope.narrowsMain)
        #expect(scope.changes.isEmpty)
    }

    @Test func pinnedAndRunningEmptyChatsStay() {
        let scope = InboxScope.standard
        #expect(scope.holds(Self.session(source: nil, messages: 0, pinned: true)))
        // A new chat while its first turn runs: no messages stored yet.
        #expect(scope.holds(Self.session(source: nil, messages: 0), keep: true))
    }

    @Test func hidingASourceAndShowingEmptyChats() {
        var scope = InboxScope.standard
        scope.set(.telegram, shown: false)
        scope.set(.scheduled, shown: true)
        scope.hidesEmpty = false
        #expect(!scope.holds(Self.session(source: "telegram")))
        #expect(scope.holds(Self.session(source: "cron")))
        #expect(scope.holds(Self.session(source: nil, messages: 0)))
        #expect(scope.changes == [.source(.telegram, shown: false), .source(.scheduled, shown: true), .showsEmpty])
        #expect(!scope.isStandard)
    }

    @Test func statesNarrowWithEitherOneOn() {
        var scope = InboxScope.standard
        #expect(scope.narrowsIn(unread: false, needsYou: false))
        scope.unreadOnly = true
        #expect(scope.narrowsIn(unread: true, needsYou: false))
        #expect(!scope.narrowsIn(unread: false, needsYou: true))
        scope.needsYouOnly = true
        #expect(scope.narrowsIn(unread: false, needsYou: true))
        #expect(!scope.narrowsIn(unread: false, needsYou: false))
        #expect(scope.changes == [.unread, .needsYou])
    }

    @Test func storedScopesReadLeniently() throws {
        var scope = InboxScope.standard
        scope.set(.discord, shown: false)
        scope.unreadOnly = true
        let again = try JSONDecoder().decode(InboxScope.self, from: JSONEncoder().encode(scope))
        #expect(again == scope)
        // A group this version doesn't know is dropped; missing keys take their defaults.
        let older = try JSONDecoder().decode(InboxScope.self, from: Data(#"{"hiddenSources": ["cron-ish", "discord"], "extra": 1}"#.utf8))
        #expect(older.hiddenSources == [.discord])
        #expect(older.hidesEmpty)
        #expect(!older.unreadOnly)
        let empty = try JSONDecoder().decode(InboxScope.self, from: Data("{}".utf8))
        #expect(empty == .standard)
    }

    @Test func theSourcesFilterChangesSourcesAndTheStatesThatNarrowMain() {
        #expect(InboxScope.standard.sourceChanges.isEmpty)
        var scope = InboxScope.standard
        scope.profile = "money"
        scope.hidesEmpty = false
        // The profile has its own filter, and showing empty chats narrows nothing.
        #expect(scope.sourceChanges.isEmpty)
        scope.set(.telegram, shown: false)
        scope.set(.scheduled, shown: true)
        #expect(scope.sourceChanges == [.source(.telegram, shown: false), .source(.scheduled, shown: true)])
        var narrowed = InboxScope.standard
        narrowed.unreadOnly = true
        #expect(narrowed.sourceChanges == [.unread])
        narrowed.needsYouOnly = true
        #expect(narrowed.sourceChanges == [.unread, .needsYou])
    }

    @Test func sourceLabelPartsNameWhatNarrowsTheList() {
        #expect(InboxScope.standard.sourceLabelParts == [.all])

        // Profile and empty chats don't affect the Sources pill's words.
        var unrelated = InboxScope.standard
        unrelated.profile = "scout"
        unrelated.hidesEmpty = false
        #expect(unrelated.sourceLabelParts == [.all])

        // Turning Scheduled on keeps all non-standard groups shown.
        var withScheduled = InboxScope.standard
        withScheduled.set(.scheduled, shown: true)
        #expect(withScheduled.sourceLabelParts == [.all])

        // Dropping one source off the standard names it rather than counting the rest.
        var noTelegram = InboxScope.standard
        noTelegram.set(.telegram, shown: false)
        #expect(noTelegram.sourceLabelParts == [.except(.telegram)])

        // Dropping two sources counts the remaining visible ones, Scheduled included when shown.
        var twoHidden = InboxScope.standard
        twoHidden.set(.telegram, shown: false)
        twoHidden.set(.discord, shown: false)
        #expect(twoHidden.sourceLabelParts == [.count(InboxSourceGroup.allCases.count - 3)])
        twoHidden.set(.scheduled, shown: true)
        #expect(twoHidden.sourceLabelParts == [.count(InboxSourceGroup.allCases.count - 2)])

        // Unread and Needs You lead, replacing "All sources" when no source is dropped.
        var unreadOnly = InboxScope.standard
        unreadOnly.unreadOnly = true
        #expect(unreadOnly.sourceLabelParts == [.unread])

        unreadOnly.needsYouOnly = true
        #expect(unreadOnly.sourceLabelParts == [.unread, .needsYou])

        unreadOnly.set(.telegram, shown: false)
        #expect(unreadOnly.sourceLabelParts == [.unread, .needsYou, .except(.telegram)])

        // Hiding every source still reports zero cleanly.
        var noneShown = InboxScope.standard
        noneShown.hiddenSources = Set(InboxSourceGroup.allCases)
        #expect(noneShown.sourceLabelParts == [.count(0)])
    }
}
