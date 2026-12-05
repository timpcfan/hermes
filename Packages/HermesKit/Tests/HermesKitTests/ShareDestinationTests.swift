import Foundation
import Testing
@testable import HermesKit

/// Where a share goes once the app has it, checked against what the gateway says now
/// (`docs/share.md` §4): a profile that's gone, a chat that's gone, a Bot that's gone, a gateway
/// that's gone. The share never lands in a profile the person didn't choose, and every fallback is
/// spelled out for the line above the composer.
@Suite("Share destination")
struct ShareDestinationTests {
    private let gateway = UUID(uuidString: "6F1D2C3B-4A59-4E8F-9A1B-2C3D4E5F6A7B")!

    private func manifest(
        profile: String? = nil,
        destination: ShareManifest.Destination = .newChat
    ) -> ShareManifest {
        ShareManifest(
            inbox: "f824bf5c-467b-4284-816e-a72a294a7b5c",
            writtenAt: Date(timeIntervalSince1970: 1_796_450_000),
            gateway: gateway,
            profile: profile,
            destination: destination
        )
    }

    private func live(
        homeProfile: String? = "paimon",
        profiles: [String] = ["paimon", "work", "money"],
        chats: [String: String?] = ["s1": "work", "s2": nil],
        botChats: Set<String> = ["writer", "ops"]
    ) -> ShareDestination.Live {
        .init(gatewayName: "studio", homeProfile: homeProfile, profiles: profiles, chats: chats, botChats: botChats)
    }

    // MARK: As chosen

    @Test func aNewChatInTheGatewaysOwnProfileGoesWhereItWasTold() {
        let outcome = ShareDestination.resolve(manifest(), live: live())
        #expect(outcome.placement == .newChat(profile: "paimon"))
        #expect(outcome.isAsChosen)
    }

    @Test func aNewChatInAnotherProfileGoesWhereItWasTold() {
        let outcome = ShareDestination.resolve(manifest(profile: "money"), live: live())
        #expect(outcome.placement == .newChat(profile: "money"))
        #expect(outcome.isAsChosen)
    }

    @Test func aChatThatIsStillThereGetsThatChatsOwnProfile() {
        // The chat runs in `work` whatever the Profile row said: it is the chat that decides.
        let outcome = ShareDestination.resolve(manifest(profile: "money", destination: .session("s1")), live: live())
        #expect(outcome.placement == .chat(key: "s1", profile: "work"))
        #expect(outcome.isAsChosen)
    }

    @Test func aChatInTheGatewaysOwnProfileHasNoProfile() {
        let outcome = ShareDestination.resolve(manifest(destination: .session("s2")), live: live())
        #expect(outcome.placement == .chat(key: "s2", profile: nil))
        #expect(outcome.isAsChosen)
    }

    @Test func aBotChatIsThatBotsOwnProfile() {
        // Whatever the Profile row said, a Bot Chat runs in that Bot's profile.
        let outcome = ShareDestination.resolve(manifest(profile: "money", destination: .botChat("writer")), live: live())
        #expect(outcome.placement == .botChat(profile: "writer"))
        #expect(outcome.isAsChosen)
    }

    // MARK: A profile that's gone

    @Test func aProfileThatIsGoneFallsBackToTheGatewaysOwnAndSaysSo() {
        let outcome = ShareDestination.resolve(manifest(profile: "retired"), live: live())
        #expect(outcome.placement == .newChat(profile: "paimon"))
        #expect(outcome.changes == [.profileGone(name: "retired", fallback: "paimon")])
        #expect(ShareDestination.notice(for: outcome.changes).contains("retired"))
        #expect(ShareDestination.notice(for: outcome.changes).contains("paimon"))
    }

    @Test func aProfileThatIsGoneDoesNotMoveAChatThatIsStillThere() {
        let outcome = ShareDestination.resolve(manifest(profile: "retired", destination: .session("s1")), live: live())
        #expect(outcome.placement == .chat(key: "s1", profile: "work"))
        #expect(outcome.isAsChosen)
    }

    @Test func aProfileIsStillThereWhenTheRosterDoesNotNameTheHomeOne() {
        // The roster lists the other profiles only; the gateway's own is `homeProfile`.
        let outcome = ShareDestination.resolve(manifest(profile: "paimon"), live: live(profiles: ["work", "money"]))
        #expect(outcome.placement == .newChat(profile: "paimon"))
        #expect(outcome.isAsChosen)
    }

    @Test func aGatewayWithNoNamedHomeTakesTheMainProfile() {
        let outcome = ShareDestination.resolve(manifest(), live: live(homeProfile: nil, profiles: ["default", "work"]))
        #expect(outcome.placement == .newChat(profile: nil))
        #expect(outcome.isAsChosen)
    }

    @Test func aProfileThatIsNotKnownYetWaitsInsteadOfFallingBack() {
        // The roster hasn't answered: nothing says the profile is gone, so the share waits for it
        // rather than being sent to another profile.
        let outcome = ShareDestination.resolve(manifest(profile: "money"), live: live(profiles: []), profilesKnown: false)
        #expect(outcome.placement == .newChat(profile: "money"))
        #expect(outcome.changes == [.profileUnknown(name: "money")])
        #expect(!ShareDestination.notice(for: outcome.changes).isEmpty)
    }

    @Test func aRosterThatAnsweredWithoutTheProfileMeansItIsGone() {
        let outcome = ShareDestination.resolve(manifest(profile: "money"), live: live(profiles: ["paimon", "work"]), profilesKnown: true)
        #expect(outcome.placement == .newChat(profile: "paimon"))
        #expect(outcome.changes == [.profileGone(name: "money", fallback: "paimon")])
    }

    // MARK: A chat that's gone

    @Test func aChatThatIsGoneStartsANewChatAndSaysSo() {
        let outcome = ShareDestination.resolve(
            manifest(profile: "money", destination: .session("gone")),
            live: live(),
            chatTitle: { $0 == "gone" ? "Quarterly review" : nil }
        )
        #expect(outcome.placement == .newChat(profile: "money"))
        #expect(outcome.changes == [.chatGone(title: "Quarterly review", fallback: "money")])
        #expect(ShareDestination.notice(for: outcome.changes).contains("Quarterly review"))
    }

    @Test func aChatThatIsGoneWithNoTitleToShowNamesItsKey() {
        let outcome = ShareDestination.resolve(manifest(destination: .session("gone")), live: live())
        #expect(outcome.changes == [.chatGone(title: "gone", fallback: "paimon")])
    }

    @Test func anArchivedChatIsGone() {
        // An archived chat isn't in `chats`: the list the app shows has left it out.
        let outcome = ShareDestination.resolve(manifest(destination: .session("s1")), live: live(chats: [:]))
        #expect(outcome.placement == .newChat(profile: "paimon"))
        #expect(outcome.changes == [.chatGone(title: "s1", fallback: "paimon")])
    }

    @Test func aChatThatIsGoneWithItsProfileGoesToTheGatewaysOwnAndSaysBoth() {
        let outcome = ShareDestination.resolve(manifest(profile: "retired", destination: .session("gone")), live: live())
        #expect(outcome.placement == .newChat(profile: "paimon"))
        #expect(outcome.changes == [
            .profileGone(name: "retired", fallback: "paimon"),
            .chatGone(title: "gone", fallback: "paimon"),
        ])
        #expect(ShareDestination.notice(for: outcome.changes).contains("\n"))
    }

    // MARK: A Bot that's gone

    @Test func aBotThatIsGoneStartsANewChatInTheGatewaysOwnProfile() {
        let outcome = ShareDestination.resolve(manifest(destination: .botChat("retired")), live: live())
        #expect(outcome.placement == .newChat(profile: "paimon"))
        #expect(outcome.changes == [.botGone(name: "retired", fallback: "paimon")])
    }

    @Test func aBotThatIsGoneDoesNotGoToTheProfileRowEither() {
        // The Bot's profile is gone with it; the Profile row's choice isn't where it goes instead.
        let outcome = ShareDestination.resolve(manifest(profile: "money", destination: .botChat("retired")), live: live())
        #expect(outcome.placement == .newChat(profile: "paimon"))
    }

    // MARK: A gateway that's gone

    @Test func aGatewayThatIsGoneSaysSoAndLandsNowhere() {
        let outcome = ShareDestination.resolve(manifest(), live: nil)
        #expect(outcome.placement == .newChat(profile: nil))
        #expect(outcome.changes == [.gatewayGone])
        #expect(!ShareDestination.notice(for: outcome.changes).isEmpty)
    }

    // MARK: The lines the composer shows

    @Test func theSummaryLineSaysWhereTheShareGoes() {
        #expect(ShareDestination.summary(files: 2, profileName: "paimon", isExistingChat: false) == "From a share · 2 files · paimon")
        #expect(ShareDestination.summary(files: 1, profileName: "paimon", isExistingChat: false) == "From a share · 1 file · paimon")
        #expect(ShareDestination.summary(files: 2, profileName: "work", isExistingChat: true) == "From a share · 2 files · an existing chat")
        // A gateway with no named home still shows a name.
        #expect(ShareDestination.summary(files: 0, profileName: "default", isExistingChat: false) == "From a share · 0 files · default")
    }

    @Test func theSummaryLineSaysWhenMoreSharesAreWaiting() {
        #expect(ShareDestination.summary(files: 1, profileName: "paimon", isExistingChat: false, waiting: 2) == "From a share · 1 file · paimon · 2 more shares waiting to be sent")
        #expect(ShareDestination.summary(files: 1, profileName: "paimon", isExistingChat: false, waiting: 1).hasSuffix("· 1 more shares waiting to be sent"))
    }

    @Test func nothingChangedMeansNoNotice() {
        #expect(ShareDestination.notice(for: []).isEmpty)
    }

    @Test func everyChangeHasSomethingToSay() {
        let changes: [ShareDestination.Change] = [
            .gatewayGone,
            .profileGone(name: "a", fallback: "b"),
            .chatGone(title: "c", fallback: "b"),
            .botGone(name: "d", fallback: "b"),
            .profileUnknown(name: "e"),
        ]
        for change in changes {
            #expect(!ShareDestination.notice(for: [change]).isEmpty)
        }
    }
}
