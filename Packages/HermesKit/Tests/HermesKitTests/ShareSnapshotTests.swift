import Foundation
import Testing
@testable import HermesKit

/// What the app tells its share extension about where a share can go (`docs/share.md` §3): only
/// non-secret fields, a clear rule for when the snapshot is too old to trust, and the share's own
/// memory of the profile it last went to.
@Suite("Share snapshot")
struct ShareSnapshotTests {
    private let gateway = UUID(uuidString: "6F1D2C3B-4A59-4E8F-9A1B-2C3D4E5F6A7B")!
    private let now = Date(timeIntervalSince1970: 1_796_450_000)

    private func profile(_ name: String, isHome: Bool = false) -> ShareSnapshot.Profile {
        .init(name: name, isHome: isHome)
    }

    private func chat(_ id: String, title: String, profile: String? = nil, isBotChat: Bool = false) -> ShareSnapshot.Chat {
        .init(id: id, title: title, profile: profile, isBotChat: isBotChat, lastActive: now)
    }

    private func snapshot(
        writtenAt: Date? = nil,
        version: Int = ShareSnapshot.currentVersion,
        lastShareProfile: String? = nil,
        profiles: [ShareSnapshot.Profile]? = nil,
        recentChats: [ShareSnapshot.Chat] = []
    ) -> ShareSnapshot {
        ShareSnapshot(
            version: version,
            writtenAt: writtenAt ?? now,
            appBuild: "1",
            gateways: [
                .init(
                    id: gateway,
                    name: "studio",
                    homeProfile: "paimon",
                    lastShareProfile: lastShareProfile,
                    profiles: profiles ?? [profile("work"), profile("money"), profile("paimon", isHome: true)],
                    recentChats: recentChats
                )
            ]
        )
    }

    private func defaults() -> UserDefaults {
        let suite = "hermes-share-snapshot-\(UUID().uuidString)"
        return UserDefaults(suiteName: suite)!
    }

    // MARK: Reading and writing

    @Test func aSnapshotReadsBackAsItWasWritten() throws {
        let store = defaults()
        let written = snapshot(recentChats: [chat("s1", title: "Quarterly review", profile: "work"), chat("writer", title: "Ada", isBotChat: true)])
        try ShareSnapshotStore.write(written, to: store)
        #expect(ShareSnapshotStore.read(from: store) == written)
        store.removePersistentDomain(forName: store.description)
    }

    @Test func nothingWrittenReadsAsNoSnapshot() {
        #expect(ShareSnapshotStore.read(from: defaults()) == nil)
    }

    @Test func aSnapshotFromANewerAppIsNotRead() throws {
        let store = defaults()
        try ShareSnapshotStore.write(snapshot(version: ShareSnapshot.currentVersion + 1), to: store)
        #expect(ShareSnapshotStore.read(from: store) == nil)
        store.removePersistentDomain(forName: store.description)
    }

    @Test func garbageInTheDefaultsIsNotASnapshot() {
        let store = defaults()
        store.set(Data("not json".utf8), forKey: "share.snapshot")
        #expect(ShareSnapshotStore.read(from: store) == nil)
        store.removePersistentDomain(forName: store.description)
    }

    // MARK: Going stale

    @Test func aSnapshotIsGoodForAWeek() {
        #expect(!snapshot().isStale(at: now))
        #expect(!snapshot(writtenAt: now.addingTimeInterval(-ShareSnapshot.lifetime + 1)).isStale(at: now))
        #expect(snapshot(writtenAt: now.addingTimeInterval(-ShareSnapshot.lifetime)).isStale(at: now), "a week old is stale")
        #expect(snapshot(writtenAt: now.addingTimeInterval(-ShareSnapshot.lifetime - 1)).isStale(at: now))
    }

    @Test func aSnapshotFromTheFutureIsStaleToo() {
        // A clock that moved back, or a device whose date is wrong: as little to trust as an old one.
        #expect(snapshot(writtenAt: now.addingTimeInterval(60)).isStale(at: now))
    }

    @Test func aStaleSnapshotOffersNothing() {
        let old = snapshot(writtenAt: now.addingTimeInterval(-8 * 24 * 60 * 60))
        #expect(old.offeredGateways(at: now).isEmpty)
        #expect(!snapshot().offeredGateways(at: now).isEmpty)
    }

    @Test func anUnreadableSnapshotOffersNothing() {
        #expect(snapshot(version: ShareSnapshot.currentVersion + 1).offeredGateways(at: now).isEmpty)
    }

    // MARK: The starting profile

    @Test func aShareStartsInTheProfileTheLastOneWentTo() {
        #expect(snapshot(lastShareProfile: "money").gateways[0].defaultProfile == "money")
    }

    @Test func aShareStartsInTheGatewaysOwnProfileWithoutAMemory() {
        #expect(snapshot().gateways[0].defaultProfile == "paimon")
    }

    @Test func aRememberedProfileThatIsGoneFallsBackToTheGatewaysOwn() {
        #expect(snapshot(lastShareProfile: "retired").gateways[0].defaultProfile == "paimon")
    }

    @Test func aGatewayWithNoNamedHomeStartsInTheMainProfile() {
        var gateway = snapshot().gateways[0]
        gateway.homeProfile = nil
        #expect(gateway.defaultProfile == nil)
    }

    @Test func theLastShareProfileIsKeptApartPerGateway() {
        let store = defaults()
        let other = UUID()
        ShareSnapshotStore.rememberLastShareProfile("money", for: gateway, in: store)
        ShareSnapshotStore.rememberLastShareProfile("work", for: other, in: store)
        #expect(ShareSnapshotStore.lastShareProfile(for: gateway, in: store) == "money")
        #expect(ShareSnapshotStore.lastShareProfile(for: other, in: store) == "work")
        ShareSnapshotStore.rememberLastShareProfile(nil, for: gateway, in: store)
        #expect(ShareSnapshotStore.lastShareProfile(for: gateway, in: store) == nil)
        store.removePersistentDomain(forName: store.description)
    }

    @Test func theShareMemoryNeverTouchesTheNewChatProfile() {
        let store = defaults()
        let newChatKey = "newChatProfile.\(gateway.uuidString)"
        store.set("work", forKey: newChatKey)
        ShareSnapshotStore.rememberLastShareProfile("money", for: gateway, in: store)
        #expect(store.string(forKey: newChatKey) == "work")
        #expect(ShareSnapshotStore.lastShareProfile(for: gateway, in: store) == "money")
        store.removePersistentDomain(forName: store.description)
    }

    // MARK: What it carries

    @Test func aSnapshotCarriesNoAddressKeyOrMessageText() throws {
        let written = snapshot(recentChats: [chat("s1", title: "Quarterly review", profile: "work")])
        let text = String(decoding: try written.encoded(), as: UTF8.self)
        for secret in ["http://", "https://", "apiKey", "api_key", "token", "Bearer", "password", "127.0.0.1", "baseURL", "backend"] {
            #expect(!text.contains(secret), "snapshot holds \(secret)")
        }
    }

    @Test func aSnapshotNamesTheGatewayByIdAndNameOnly() throws {
        let data = try snapshot().encoded()
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(json.keys) == ["version", "writtenAt", "appBuild", "gateways"])
        let gateways = try #require(json["gateways"] as? [[String: Any]])
        // `lastShareProfile` is nil for a gateway no share has gone to yet, so the key is absent.
        #expect(Set(gateways[0].keys) == ["id", "name", "homeProfile", "profiles", "recentChats"])
        let remembered = try #require(try JSONSerialization.jsonObject(with: snapshot(lastShareProfile: "money").encoded()) as? [String: Any])
        let gateway = try #require((remembered["gateways"] as? [[String: Any]])?[0])
        #expect(Set(gateway.keys) == ["id", "name", "homeProfile", "lastShareProfile", "profiles", "recentChats"])
    }

    @Test func fiveChatsAreTheMostASnapshotHolds() {
        #expect(ShareSnapshot.recentChatCount == 5)
    }
}

/// The recent session chats a snapshot adds once its Bot Chats are in. A gateway can list more Bot
/// Chats than the cap, and the count must never go negative: taking a prefix of a negative length
/// traps, which crashed the app on a gateway with more than `recentChatCount` Bots.
@Suite("Share snapshot recent sessions")
struct ShareSnapshotRecentSessionsTests {
    @Test func recentSessionCountNeverGoesNegative() {
        #expect(ShareSnapshot.recentSessionCount(botChats: 0) == ShareSnapshot.recentChatCount)
        #expect(ShareSnapshot.recentSessionCount(botChats: 3) == 2)
        #expect(ShareSnapshot.recentSessionCount(botChats: 5) == 0)
        #expect(ShareSnapshot.recentSessionCount(botChats: 8) == 0)
        #expect(ShareSnapshot.recentSessionCount(botChats: 500) == 0)
    }
}
