import Foundation
import Testing
@testable import HermesKit

@Suite("Profile rail")
struct ProfileRailTests {

    // MARK: - ProfileRailOrder: ordering & merging

    @Test func defaultOrderPutsHomeFirstThenAlphabetical() {
        let available = ["writer", "money", "paimon", "work"]
        #expect(ProfileRailOrder.ordered(available: available, saved: [], home: "paimon")
                == ["paimon", "money", "work", "writer"])
        #expect(ProfileRailOrder.ordered(available: ["work", "default", "alpha"], saved: [], home: nil)
                == ["default", "alpha", "work"])
    }

    @Test func emptyOrMissingHomeDoesNotInventProfiles() {
        #expect(ProfileRailOrder.ordered(available: [], saved: ["paimon"], home: "paimon") == [])
        #expect(ProfileRailOrder.ordered(available: ["work", "alpha"], saved: [], home: "paimon")
                == ["alpha", "work"])
    }

    @Test func savedOrderIsPreservedAndDeletedRemovedAndNewAppended() {
        let available = ["paimon", "work", "money", "travel", "alpha"]
        let saved = ["money", "deleted", "work"]
        // Saved items stay first in their saved order; new items append with `home` before others, then alphabetical.
        #expect(ProfileRailOrder.ordered(available: available, saved: saved, home: "paimon")
                == ["money", "work", "paimon", "alpha", "travel"])
    }

    @Test func orderingDeduplicatesAndDropsEmptyNames() {
        let available = ["", "  ", "work", "paimon", "work", "money"]
        let saved = ["", "money", "money", "   ", "paimon"]
        #expect(ProfileRailOrder.ordered(available: available, saved: saved, home: "paimon")
                == ["money", "paimon", "work"])
    }

    // MARK: - ProfileRailOrder: drag-and-drop moving

    @Test func movingByIndexHandlesForwardBackwardEndAndBounds() {
        let list = ["paimon", "work", "money", "phone"]
        #expect(ProfileRailOrder.moving(list, from: 0, to: 1) == ["work", "paimon", "money", "phone"])
        #expect(ProfileRailOrder.moving(list, from: 0, to: 2) == ["work", "money", "paimon", "phone"])
        #expect(ProfileRailOrder.moving(list, from: 0, to: 4) == ["work", "money", "phone", "paimon"])
        #expect(ProfileRailOrder.moving(list, from: 3, to: 0) == ["phone", "paimon", "work", "money"])
        #expect(ProfileRailOrder.moving(list, from: 2, to: 1) == ["paimon", "money", "work", "phone"])
        #expect(ProfileRailOrder.moving(list, from: 1, to: 1) == list)
        #expect(ProfileRailOrder.moving(list, from: -1, to: 2) == list)
        #expect(ProfileRailOrder.moving(list, from: 4, to: 1) == list)
        #expect(ProfileRailOrder.moving(list, from: 1, to: -1) == list)
        #expect(ProfileRailOrder.moving(list, from: 1, to: 5) == list)
    }

    @Test func movingByProfileNameHandlesForwardBackwardAndMissing() {
        let list = ["paimon", "work", "money", "phone"]
        #expect(ProfileRailOrder.moving(list, profile: "paimon", to: "money") == ["work", "money", "paimon", "phone"])
        #expect(ProfileRailOrder.moving(list, profile: "phone", to: "paimon") == ["phone", "paimon", "work", "money"])
        #expect(ProfileRailOrder.moving(list, profile: "paimon", to: "work") == ["work", "paimon", "money", "phone"])
        #expect(ProfileRailOrder.moving(list, profile: "work", to: "work") == list)
        #expect(ProfileRailOrder.moving(list, profile: "ghost", to: "work") == list)
        #expect(ProfileRailOrder.moving(list, profile: "work", to: "ghost") == list)
    }

    // MARK: - ProfileRailOrder: ⌘1…⌘9 shortcuts

    @Test func shortcutLookupCoversOneThroughNineAndRejectsOutOfRange() {
        let ten = (1...10).map { "p\($0)" }
        #expect(ProfileRailOrder.profile(atShortcut: 1, in: ten) == "p1")
        #expect(ProfileRailOrder.profile(atShortcut: 5, in: ten) == "p5")
        #expect(ProfileRailOrder.profile(atShortcut: 9, in: ten) == "p9")
        #expect(ProfileRailOrder.profile(atShortcut: 0, in: ten) == nil)
        #expect(ProfileRailOrder.profile(atShortcut: -2, in: ten) == nil)
        #expect(ProfileRailOrder.profile(atShortcut: 10, in: ten) == nil)

        let short = ["paimon", "work"]
        #expect(ProfileRailOrder.profile(atShortcut: 2, in: short) == "work")
        #expect(ProfileRailOrder.profile(atShortcut: 3, in: short) == nil)
        #expect(ProfileRailOrder.profile(atShortcut: 1, in: []) == nil)
    }

    // MARK: - ProfileAvatarState: all 6 states & strict priority

    @Test func idleStateHasNoCornerAndIdleWork() {
        let state = ProfileAvatarState.compute(profile: "travel", rows: [])
        #expect(state == ProfileAvatarState(profile: "travel", corner: .none, work: .idle, isOffline: false))
        #expect(state.unreadText == nil)
    }

    @Test func unreadUsesPureDigitsAndPrefersUnmutedOverMuted() {
        let one = ProfileAvatarState.compute(
            profile: "paimon",
            rows: [ProfileSessionSignal(isUnread: true)]
        )
        #expect(one.corner == .unread(1))
        #expect(one.unreadText == "1")

        let mixed = ProfileAvatarState.compute(
            profile: "work",
            rows: [
                ProfileSessionSignal(isUnread: true),
                ProfileSessionSignal(isUnread: true),
                ProfileSessionSignal(isUnread: true, isMuted: true),
                ProfileSessionSignal(isUnread: false),
            ]
        )
        #expect(mixed.corner == .unread(2))
        #expect(mixed.unreadText == "2")

        let mutedOnly = ProfileAvatarState.compute(
            profile: "quiet",
            rows: [
                ProfileSessionSignal(isUnread: true, isMuted: true),
                ProfileSessionSignal(isUnread: true, isMuted: true),
            ]
        )
        #expect(mutedOnly.corner == .mutedUnread(2))
        #expect(mutedOnly.unreadText == "2")
    }

    @Test func workingAndBackgroundOnlyIndicators() {
        let backgroundOnly = ProfileAvatarState.compute(
            profile: "hacker",
            rows: [ProfileSessionSignal(hasLiveWork: true)]
        )
        #expect(backgroundOnly.corner == .none)
        #expect(backgroundOnly.work == .backgroundOnly)

        let workingWins = ProfileAvatarState.compute(
            profile: "paimon",
            rows: [
                ProfileSessionSignal(hasLiveWork: true),
                ProfileSessionSignal(isWorking: true),
            ]
        )
        #expect(workingWins.work == .working)
    }

    @Test func cornerPriorityIsNeedsYouOverFailedOverUnreadOverMutedOverNone() {
        // needsYou beats failed, unread, and mutedUnread.
        let needsYou = ProfileAvatarState.compute(
            profile: "money",
            rows: [
                ProfileSessionSignal(isUnread: true, isMuted: true),
                ProfileSessionSignal(isUnread: true),
                ProfileSessionSignal(isFailedUnread: true),
                ProfileSessionSignal(isNeedsYou: true),
            ]
        )
        #expect(needsYou.corner == .needsYou)
        #expect(needsYou.unreadText == nil)

        // failed beats unread and mutedUnread.
        let failed = ProfileAvatarState.compute(
            profile: "phone",
            rows: [
                ProfileSessionSignal(isUnread: true, isMuted: true),
                ProfileSessionSignal(isUnread: true),
                ProfileSessionSignal(isFailedUnread: true),
            ]
        )
        #expect(failed.corner == .failed)
        #expect(failed.unreadText == nil)
    }

    // MARK: - ProfileAvatarState: dual-corner orthogonal coexistence

    @Test func topRightBadgeAndBottomRightWorkCoexistOrthogonally() {
        let unreadAndWorking = ProfileAvatarState.compute(
            profile: "paimon",
            rows: [
                ProfileSessionSignal(isUnread: true),
                ProfileSessionSignal(isUnread: true),
                ProfileSessionSignal(isWorking: true),
            ]
        )
        #expect(unreadAndWorking.corner == .unread(2))
        #expect(unreadAndWorking.unreadText == "2")
        #expect(unreadAndWorking.work == .working)

        let needsAndWorking = ProfileAvatarState.compute(
            profile: "money",
            rows: [
                ProfileSessionSignal(isNeedsYou: true),
                ProfileSessionSignal(isWorking: true),
            ]
        )
        #expect(needsAndWorking.corner == .needsYou)
        #expect(needsAndWorking.work == .working)

        let failedAndBackground = ProfileAvatarState.compute(
            profile: "phone",
            rows: [
                ProfileSessionSignal(isFailedUnread: true),
                ProfileSessionSignal(hasLiveWork: true),
            ]
        )
        #expect(failedAndBackground.corner == .failed)
        #expect(failedAndBackground.work == .backgroundOnly)

        let mutedAndBackground = ProfileAvatarState.compute(
            profile: "quiet",
            rows: [
                ProfileSessionSignal(isUnread: true, isMuted: true),
                ProfileSessionSignal(hasLiveWork: true),
            ]
        )
        #expect(mutedAndBackground.corner == .mutedUnread(1))
        #expect(mutedAndBackground.work == .backgroundOnly)
    }

    // MARK: - ProfileAvatarState: Bot main chat aggregation, offline & 99+ cap

    @Test func botChatSignalsMergeIntoAvatarState() {
        let combinedUnread = ProfileAvatarState.compute(
            profile: "work",
            rows: [ProfileSessionSignal(isUnread: true), ProfileSessionSignal(isUnread: true)],
            botChatUnreadCount: 1
        )
        #expect(combinedUnread.corner == .unread(3))
        #expect(combinedUnread.unreadText == "3")

        let negativeBotUnread = ProfileAvatarState.compute(
            profile: "work",
            rows: [],
            botChatUnreadCount: -5
        )
        #expect(negativeBotUnread.corner == .none)

        let botNeedsAndWorks = ProfileAvatarState.compute(
            profile: "work",
            rows: [ProfileSessionSignal(isFailedUnread: true), ProfileSessionSignal(hasLiveWork: true)],
            botChatNeedsYou: true,
            botChatWorking: true
        )
        #expect(botNeedsAndWorks.corner == .needsYou)
        #expect(botNeedsAndWorks.work == .working)
    }

    @Test func offlineStateSetsFlagWhileKeepingComputedData() {
        let offline = ProfileAvatarState.compute(
            profile: "paimon",
            rows: [ProfileSessionSignal(isUnread: true), ProfileSessionSignal(isWorking: true)],
            isOffline: true
        )
        #expect(offline.isOffline)
        #expect(offline.corner == .unread(1))
        #expect(offline.work == .working)
    }

    @Test func unreadTextCapsAtNinetyNinePlus() {
        let ninetyNine = ProfileAvatarState(profile: "work", corner: .unread(99))
        #expect(ninetyNine.unreadText == "99")

        let hundred = ProfileAvatarState(profile: "work", corner: .unread(100))
        #expect(hundred.unreadText == "99+")

        let manyRows = Array(repeating: ProfileSessionSignal(isUnread: true), count: 120)
        let computed = ProfileAvatarState.compute(profile: "work", rows: manyRows)
        #expect(computed.corner == .unread(120))
        #expect(computed.unreadText == "99+")

        let mutedCapped = ProfileAvatarState(profile: "quiet", corner: .mutedUnread(150))
        #expect(mutedCapped.unreadText == "99+")

        let zeroUnread = ProfileAvatarState(profile: "work", corner: .unread(0))
        #expect(zeroUnread.unreadText == nil)
    }

    // MARK: - InboxScope: profile-preserving filter helpers

    @Test func inboxScopeFilterStandardAndChangesIgnoreProfile() {
        var scope = InboxScope.standard
        #expect(scope.isFilterStandard)
        #expect(scope.filterChanges.isEmpty)

        scope.profile = "money"
        #expect(!scope.isStandard)
        #expect(scope.changes == [.profile("money")])
        #expect(scope.isFilterStandard)
        #expect(scope.filterChanges.isEmpty)

        scope.set(.telegram, shown: false)
        scope.unreadOnly = true
        scope.hidesEmpty = false
        #expect(!scope.isFilterStandard)
        #expect(scope.filterChanges == [.source(.telegram, shown: false), .unread, .showsEmpty])
        #expect(scope.changes == [.source(.telegram, shown: false), .unread, .showsEmpty, .profile("money")])
    }

    @Test func resetFiltersKeepingProfilePreservesSelectedProfile() throws {
        var scope = InboxScope.standard
        scope.profile = "money"
        scope.set(.discord, shown: false)
        scope.set(.scheduled, shown: true)
        scope.unreadOnly = true
        scope.needsYouOnly = true
        scope.hidesEmpty = false

        scope.resetFiltersKeepingProfile()
        #expect(scope.profile == "money")
        #expect(scope.hiddenSources == InboxScope.standard.hiddenSources)
        #expect(!scope.unreadOnly)
        #expect(!scope.needsYouOnly)
        #expect(scope.hidesEmpty)
        #expect(scope.isFilterStandard)
        #expect(scope.filterChanges.isEmpty)

        // Codable compatibility with `profile` stays intact.
        let decoded = try JSONDecoder().decode(InboxScope.self, from: JSONEncoder().encode(scope))
        #expect(decoded == scope)

        // Also works cleanly when profile is nil.
        var noProfile = InboxScope.standard
        noProfile.unreadOnly = true
        noProfile.resetFiltersKeepingProfile()
        #expect(noProfile == .standard)
    }
}
