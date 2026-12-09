import Foundation
import HermesKit
import Testing

@Suite("Live work roster")
struct LiveWorkRosterTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(
        id: String,
        lineageRootID: String? = nil,
        keyProfile: String? = nil
    ) -> HermesSession {
        var row = HermesSession(id: id)
        row.lineageRootID = lineageRootID
        row.keyProfile = keyProfile
        return row
    }

    @Test func countsClampNegativesAndSumTotal() {
        let counts = LiveWorkCounts(subagents: 2, processes: 3)
        #expect(counts.subagents == 2)
        #expect(counts.processes == 3)
        #expect(counts.total == 5)
        #expect(!counts.isEmpty)

        let clamped = LiveWorkCounts(subagents: -4, processes: -1)
        #expect(clamped == .zero)
        #expect(clamped.total == 0)
        #expect(clamped.isEmpty)
    }

    @Test func emptyRosterAndEmptyBucketDistinguishUnreadFromZero() {
        var roster = LiveWorkRoster()
        let chat = session(id: "sess_1")

        // Unread profile returns nil from read(for:) so event-fed state is preserved.
        #expect(roster.read(for: chat, homeProfile: "default") == nil)
        #expect(roster.counts(for: chat, homeProfile: "default") == .zero)
        #expect(!roster.hasLiveWork)

        // Read profile with zero sessions returns a Snapshot(.zero, at:) so stale events clear.
        roster.set(profile: "default", at: t0, sessions: [:])
        let snap = roster.read(for: chat, homeProfile: "default")
        #expect(snap == LiveWorkRoster.Snapshot(counts: .zero, at: t0))
        #expect(!roster.hasLiveWork)

        // Zero-only entries are stripped from the stored bucket.
        roster.set(profile: "default", at: t0, sessions: ["sess_1": .zero])
        #expect(roster.bucket(for: "default")?.sessions.isEmpty == true)
        #expect(!roster.hasLiveWork)
    }

    @Test func lineageOldTipMatchesStoredRosterID() {
        var roster = LiveWorkRoster()
        roster.set(profile: "default", at: t0, sessions: [
            "sess_root": LiveWorkCounts(subagents: 2, processes: 1),
        ])

        // Compression rotated the live id, while the running child still names the older root id.
        let rotated = session(id: "sess_tip_2", lineageRootID: "sess_root")
        #expect(roster.counts(for: rotated, homeProfile: "default") == LiveWorkCounts(subagents: 2, processes: 1))

        // Lookup by row key (O(1) via sessionsByKey) resolves the same lineage.
        let byKey = [rotated.stableID: rotated]
        #expect(roster.counts(forKey: rotated.stableID, sessionsByKey: byKey, homeProfile: "default")
                == LiveWorkCounts(subagents: 2, processes: 1))

        // When work runs on both the old tip and the new tip, counts combine.
        roster.set(profile: "default", at: t0, sessions: [
            "sess_root": LiveWorkCounts(subagents: 1, processes: 0),
            "sess_tip_2": LiveWorkCounts(subagents: 0, processes: 2),
        ])
        #expect(roster.counts(for: rotated, homeProfile: "default") == LiveWorkCounts(subagents: 1, processes: 2))

        // Fallback when the key isn't in sessionsByKey parses ProfileRowKey directly.
        roster.set(profile: "work", at: t0, sessions: ["sess_w": LiveWorkCounts(subagents: 3, processes: 0)])
        let workKey = ProfileRowKey.key(profile: "work", lineageID: "sess_w")
        #expect(roster.counts(forKey: workKey, sessionsByKey: [:], homeProfile: "default")
                == LiveWorkCounts(subagents: 3, processes: 0))
    }

    @Test func mergeCoversAllFourEventVsRosterDirections() {
        let tRead = t0
        let tOlder = t0.addingTimeInterval(-5)
        let tNewer = t0.addingTimeInterval(5)

        let liveRoster = LiveWorkRoster.Snapshot(counts: LiveWorkCounts(subagents: 2, processes: 1), at: tRead)
        let idleRoster = LiveWorkRoster.Snapshot(counts: .zero, at: tRead)

        // 1. Event newer (live) vs roster (idle) → event wins.
        let startedAfterRead = LiveWorkRoster.EventState(counts: LiveWorkCounts(subagents: 3, processes: 0), updatedAt: tNewer)
        #expect(LiveWorkRoster.merge(event: startedAfterRead, roster: idleRoster) == LiveWorkCounts(subagents: 3, processes: 0))

        // 2. Event newer (idle) vs roster (live) → event wins (finished after read was sent).
        let finishedAfterRead = LiveWorkRoster.EventState(counts: .zero, updatedAt: tNewer)
        #expect(LiveWorkRoster.merge(event: finishedAfterRead, roster: liveRoster) == .zero)

        // Exact tie (event.updatedAt == roster.at) → event wins.
        let tiedIdle = LiveWorkRoster.EventState(counts: .zero, updatedAt: tRead)
        #expect(LiveWorkRoster.merge(event: tiedIdle, roster: liveRoster) == .zero)

        // 3. Event older (live) vs roster (idle) → roster clears stale event state (rosterSaysIdle).
        let staleLive = LiveWorkRoster.EventState(counts: LiveWorkCounts(subagents: 2, processes: 0), updatedAt: tOlder)
        #expect(LiveWorkRoster.merge(event: staleLive, roster: idleRoster) == .zero)

        // 4. Event older (idle) vs roster (live) → roster brings back newly started work (rosterLiveIds).
        let staleIdle = LiveWorkRoster.EventState(counts: .zero, updatedAt: tOlder)
        #expect(LiveWorkRoster.merge(event: staleIdle, roster: liveRoster) == LiveWorkCounts(subagents: 2, processes: 1))

        // 5. No event source → roster applies directly.
        #expect(LiveWorkRoster.merge(event: nil, roster: liveRoster) == LiveWorkCounts(subagents: 2, processes: 1))
        #expect(LiveWorkRoster.merge(event: nil, roster: nil) == .zero)

        // 6. No roster bucket → event applies directly.
        #expect(LiveWorkRoster.merge(event: staleLive, roster: nil) == LiveWorkCounts(subagents: 2, processes: 0))
    }

    @Test func mergeKeepsRosterProcessesWhenOnlySubagentsAreEventFed() {
        let tRead = t0
        let tNewer = t0.addingTimeInterval(5)
        let roster = LiveWorkRoster.Snapshot(counts: LiveWorkCounts(subagents: 2, processes: 1), at: tRead)

        // Attached helper events finished after the read, but processes have no event feed yet:
        // subagents clear to 0 while the roster's background process stays visible.
        let merged = LiveWorkRoster.merge(
            eventSubagents: (count: 0, at: tNewer),
            eventProcesses: nil,
            roster: roster
        )
        #expect(merged == LiveWorkCounts(subagents: 0, processes: 1))
    }

    @Test func differentProfilesNeverCrossContaminate() {
        var roster = LiveWorkRoster()
        roster.set(profile: "default", at: t0, sessions: [
            "shared_id": LiveWorkCounts(subagents: 1, processes: 0),
        ])
        roster.set(profile: "work", at: t0, sessions: [
            "shared_id": LiveWorkCounts(subagents: 0, processes: 3),
        ])

        let homeChat = session(id: "shared_id", keyProfile: nil)
        let workChat = session(id: "shared_id", keyProfile: "work")
        let otherChat = session(id: "shared_id", keyProfile: "researcher")

        #expect(roster.counts(for: homeChat, homeProfile: "default") == LiveWorkCounts(subagents: 1, processes: 0))
        #expect(roster.counts(for: workChat, homeProfile: "default") == LiveWorkCounts(subagents: 0, processes: 3))
        #expect(roster.read(for: otherChat, homeProfile: "default") == nil)

        // Clearing or pruning one profile keeps the other intact.
        roster.clear(profile: "work")
        #expect(roster.read(for: workChat, homeProfile: "default") == nil)
        #expect(roster.counts(for: homeChat, homeProfile: "default") == LiveWorkCounts(subagents: 1, processes: 0))

        roster.set(profile: "ops", at: t0, sessions: ["ops_1": LiveWorkCounts(subagents: 2, processes: 0)])
        roster.prune(keeping: ["default"])
        #expect(roster.bucket(for: "ops") == nil)
        #expect(roster.bucket(for: "default") != nil)
    }

    @Test func unverifiedBucketsPreserveCountsAcrossDisconnectUntilReplaced() {
        var roster = LiveWorkRoster()
        let chat = session(id: "sess_live")
        #expect(roster.needsRefresh(for: "default"))

        roster.set(profile: "default", at: t0, sessions: [
            "sess_live": LiveWorkCounts(subagents: 2, processes: 1),
        ])
        #expect(!roster.needsRefresh(for: "default"))
        #expect(roster.bucket(for: "default")?.verified == true)

        // Disconnect/reconnect marks buckets unverified without clearing counts, so rows do not
        // flash back to Done or falsely trigger unread recounts while reconnecting.
        roster.markAllUnverified()
        #expect(roster.needsRefresh(for: "default"))
        #expect(roster.bucket(for: "default")?.verified == false)
        #expect(roster.counts(for: chat, homeProfile: "default") == LiveWorkCounts(subagents: 2, processes: 1))
        #expect(roster.read(for: chat, homeProfile: "default") == LiveWorkRoster.Snapshot(
            counts: LiveWorkCounts(subagents: 2, processes: 1), at: t0
        ))

        // First successful read after reconnect replaces the bucket and restores verified state.
        let t1 = t0.addingTimeInterval(15)
        roster.set(profile: "default", at: t1, sessions: [:])
        #expect(!roster.needsRefresh(for: "default"))
        #expect(roster.bucket(for: "default")?.verified == true)
        #expect(roster.counts(for: chat, homeProfile: "default") == .zero)
    }

    @Test func backoffCapsAtFiveMinutesAndResetsOnSuccess() {
        var backoff = LiveWorkRoster.Backoff()
        #expect(backoff.isAllowed(at: t0))

        let expectedDelays: [TimeInterval] = [20, 40, 80, 160, 300, 300]
        for delay in expectedDelays {
            backoff.recordFailure(at: t0)
            #expect(!backoff.isAllowed(at: t0.addingTimeInterval(delay - 1)))
            #expect(backoff.isAllowed(at: t0.addingTimeInterval(delay)))
        }

        backoff.recordSuccess()
        #expect(backoff.failures == 0)
        #expect(backoff.isAllowed(at: t0))
    }

    @Test func helpersClientRosterDecodesTolerantlyAndPassesProfile() async throws {
        actor Calls {
            var list: [(String, [String: JSONValue])] = []
            func add(_ m: String, _ p: [String: JSONValue]) { list.append((m, p)) }
        }
        let calls = Calls()
        let client = HelpersClient { method, params in
            await calls.add(method, params)
            let profile = params["profile"]?.stringValue
            switch profile {
            case "work":
                return JSONValue.parse("""
                {"sessions": [
                    {"session_id": "s1", "subagents": 2, "background": 1},
                    {"session_id": "s2", "subagents": 3},
                    {"session_id": "s3", "background": 2},
                    {"session_id": "s4", "subagents": -2, "background": "bad"},
                    {"session_id": "", "subagents": 5},
                    {"subagents": 4},
                    "not-an-object"
                ]}
                """)!
            case "malformed":
                return JSONValue.parse(#"{"sessions": "not-an-array"}"#)!
            case "missing":
                throw GatewayRPCError(code: 4064, message: "Profile 'missing' does not exist.")
            case "old-gateway":
                throw GatewayRPCError(code: -32601, message: "Method not found: subagent.roster")
            default:
                return .object([:])
            }
        }

        let work = try await client.roster(profile: "work")
        #expect(work == [
            "s1": LiveWorkCounts(subagents: 2, processes: 1),
            "s2": LiveWorkCounts(subagents: 3, processes: 0),
            "s3": LiveWorkCounts(subagents: 0, processes: 2),
            "s4": LiveWorkCounts(subagents: 0, processes: 0),
        ])

        let malformed = try await client.roster(profile: "malformed")
        #expect(malformed.isEmpty)

        let empty = try await client.roster(profile: nil)
        #expect(empty.isEmpty)

        do {
            _ = try await client.roster(profile: "missing")
            Issue.record("expected 4064 error")
        } catch let error as GatewayRPCError {
            #expect(error.code == 4064)
            #expect(error.isProfileNotFound)
        }

        do {
            _ = try await client.roster(profile: "old-gateway")
            Issue.record("expected -32601 error")
        } catch let error as GatewayRPCError {
            #expect(error.code == -32601)
            #expect(error.isMethodNotFound)
        }

        let recorded = await calls.list
        #expect(recorded[0].0 == "subagent.roster")
        #expect(recorded[0].1 == ["profile": .string("work")])
        #expect(recorded[2].0 == "subagent.roster")
        #expect(recorded[2].1.isEmpty)
    }

    @Test func blankKeyProfileAndHomeResolutionNormalizeToHomeBucket() {
        var roster = LiveWorkRoster()
        roster.set(profile: "default", at: t0, sessions: [
            "sess_home": LiveWorkCounts(subagents: 2, processes: 1),
        ])

        // Empty or whitespace keyProfile must fall back to homeProfile instead of missing on "".
        let emptyKeyProfile = session(id: "sess_home", keyProfile: "")
        let whitespaceKeyProfile = session(id: "sess_home", keyProfile: "   ")
        #expect(roster.counts(for: emptyKeyProfile, homeProfile: "default") == LiveWorkCounts(subagents: 2, processes: 1))
        #expect(roster.counts(for: whitespaceKeyProfile, homeProfile: "default") == LiveWorkCounts(subagents: 2, processes: 1))

        #expect(LiveWorkRoster.resolveHomeProfile(configured: "   ", firstHomeSessionProfile: "", defaultRosterProfile: "main") == "main")
        #expect(LiveWorkRoster.resolveHomeProfile(configured: "", firstHomeSessionProfile: nil, defaultRosterProfile: nil) == "default")
        #expect(LiveWorkRoster.resolveHomeProfile(configured: " work ", firstHomeSessionProfile: "default", defaultRosterProfile: "main") == "work")
    }

    @Test func readStoredIDsResolvesBotCanonicalSessionAndDeduplicates() {
        var roster = LiveWorkRoster()
        roster.set(profile: "engineer", at: t0, sessions: [
            "bot_root": LiveWorkCounts(subagents: 1, processes: 2),
            "bot_tip": LiveWorkCounts(subagents: 2, processes: 0),
        ])

        // Same id passed twice is counted once.
        let sameID = roster.read(storedIDs: ["bot_root", "bot_root"], profile: "engineer")
        #expect(sameID == LiveWorkRoster.Snapshot(counts: LiveWorkCounts(subagents: 1, processes: 2), at: t0))

        // Distinct canonical id + resolvedID combine counts.
        let rotated = roster.read(storedIDs: ["bot_root", "bot_tip"], profile: "engineer")
        #expect(rotated == LiveWorkRoster.Snapshot(counts: LiveWorkCounts(subagents: 3, processes: 2), at: t0))

        // Unread profile returns nil.
        #expect(roster.read(storedIDs: ["bot_root"], profile: "unknown") == nil)
    }
}
