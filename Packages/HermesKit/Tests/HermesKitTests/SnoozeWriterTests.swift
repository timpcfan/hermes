import Foundation
import Testing
@testable import HermesKit

/// A recorder an effect can append to from any concurrency domain, read once the write ended.
private actor Steps {
    private(set) var values: [String] = []
    func add(_ value: String) { values.append(value) }
    func all() -> [String] { values }
}

@Suite("Snooze writes")
struct SnoozeWriterTests {
    private static let base = Date(timeIntervalSince1970: 1_764_000_000)
    private static func t(_ seconds: Double) -> Date { base.addingTimeInterval(seconds) }

    private static let session = HermesSession(id: "s1", title: "Release prep")
    private static let entry = SnoozedEntry(stableID: "s1", sessionID: "s1", profile: "default",
                                            since: t(0), until: t(7200), updatedAt: t(0))

    private static func writer(
        _ steps: Steps,
        entry: SnoozedEntry = entry,
        snoozeRecord: (@Sendable (String, String, String, Date?) async throws -> SnoozedEntry)? = nil,
        removeRecord: (@Sendable (String, String, Date?) async throws -> UnsnoozeOutcome)? = nil,
        setArchived: (@Sendable (HermesSession, Bool) async throws -> Void)? = nil
    ) -> SnoozeWriter {
        SnoozeWriter(effects: SnoozeEffects(
            snoozeRecord: { stable, sessionID, profile, until in
                await steps.add("record \(stable) \(sessionID) \(profile) \(until.map { String($0.timeIntervalSince1970) } ?? "always")")
                if let snoozeRecord { return try await snoozeRecord(stable, sessionID, profile, until) }
                return entry
            },
            removeRecord: { stable, profile, expected in
                await steps.add("remove \(stable) \(profile) \(expected.map { String($0.timeIntervalSince1970) } ?? "always")")
                if let removeRecord { return try await removeRecord(stable, profile, expected) }
                return .deleted(true)
            },
            setArchived: { session, archived in
                await steps.add("archive \(archived) \(session.id)")
                if let setArchived { try await setArchived(session, archived) }
            }
        ))
    }

    // MARK: Snooze

    @Test func snoozeWritesTheRecordThenArchives() async throws {
        let steps = Steps()
        let writer = Self.writer(steps)
        let result = try await writer.snooze(Self.session, profile: "default", until: Self.t(7200))
        #expect(result == Self.entry)
        let recorded = await steps.all()
        #expect(recorded == ["record s1 s1 default 1764007200.0", "archive true s1"])
    }

    @Test func aFailedRecordNeverTouchesArchived() async {
        let steps = Steps()
        let writer = Self.writer(steps, snoozeRecord: { _, _, _, _ in throw SnoozeEffectError.unavailable })
        await #expect(throws: SnoozeWriteError.pluginUnavailable) {
            try await writer.snooze(Self.session, profile: "default", until: Self.t(7200))
        }
        let recorded = await steps.all()
        #expect(recorded == ["record s1 s1 default 1764007200.0"])
    }

    @Test func aFailedArchiveRemovesTheRecordAgain() async {
        let steps = Steps()
        let writer = Self.writer(steps, setArchived: { _, _ in throw SnoozeEffectError.unavailable })
        await #expect(throws: SnoozeWriteError.archiveFailed) {
            try await writer.snooze(Self.session, profile: "default", until: Self.t(7200))
        }
        let recorded = await steps.all()
        #expect(recorded == [
            "record s1 s1 default 1764007200.0",
            "archive true s1",
            "remove s1 default 1764007200.0",
        ])
    }

    @Test func anArchiveTheGatewayLostCompensatesTheSameWay() async {
        let steps = Steps()
        let writer = Self.writer(steps, setArchived: { _, _ in throw SnoozeEffectError.missingSession })
        await #expect(throws: SnoozeWriteError.archiveFailed) {
            try await writer.snooze(Self.session, profile: "default", until: nil)
        }
        let recorded = await steps.all()
        // The plugin's answer carries the countdown the record actually got; the compensation
        // locks on that, not on what the caller asked for.
        #expect(recorded == ["record s1 s1 default always", "archive true s1", "remove s1 default 1764007200.0"])
    }

    // MARK: Un-snooze

    @Test func unsnoozeUnarchivesThenRemovesTheRecord() async throws {
        let steps = Steps()
        let writer = Self.writer(steps)
        let result = try await writer.unsnooze(Self.session, profile: "default", entry: Self.entry)
        #expect(result == .done)
        let recorded = await steps.all()
        #expect(recorded == ["archive false s1", "remove s1 default 1764007200.0"])
    }

    @Test func aFailedUnarchiveLeavesTheRecordAlone() async {
        let steps = Steps()
        let writer = Self.writer(steps, setArchived: { _, _ in throw SnoozeEffectError.unavailable })
        await #expect(throws: SnoozeWriteError.archiveFailed) {
            try await writer.unsnooze(Self.session, profile: "default", entry: Self.entry)
        }
        let recorded = await steps.all()
        #expect(recorded == ["archive false s1"])
    }

    @Test func aRecordThatCouldNotGoIsACleanupForLater() async throws {
        let steps = Steps()
        let writer = Self.writer(steps, removeRecord: { _, _, _ in throw SnoozeEffectError.unavailable })
        let result = try await writer.unsnooze(Self.session, profile: "default", entry: Self.entry)
        #expect(result == .pendingCleanup)
        let recorded = await steps.all()
        #expect(recorded == ["archive false s1", "remove s1 default 1764007200.0"])
    }

    @Test func aDeletedChatJustLosesItsRecord() async throws {
        let steps = Steps()
        let writer = Self.writer(steps, setArchived: { _, _ in throw SnoozeEffectError.missingSession })
        let result = try await writer.unsnooze(Self.session, profile: "default", entry: Self.entry)
        #expect(result == .done)
        let recorded = await steps.all()
        #expect(recorded == ["archive false s1", "remove s1 default 1764007200.0"])
    }

    // MARK: Expiry

    @Test func expiryUnarchivesThenRemovesTheRecordWithItsUntilAsTheLock() async {
        let steps = Steps()
        let writer = Self.writer(steps)
        let result = await writer.expire(Self.session, profile: "default", entry: Self.entry)
        #expect(result == .restored)
        let recorded = await steps.all()
        #expect(recorded == ["archive false s1", "remove s1 default 1764007200.0"])
    }

    @Test func anExpiryConflictArchivesAgainAndAdoptsTheNewCountdown() async {
        let steps = Steps()
        let current = SnoozedEntry(stableID: "s1", sessionID: "s1", profile: "default",
                                   since: Self.t(10), until: Self.t(30_000), updatedAt: Self.t(10))
        let writer = Self.writer(steps, removeRecord: { _, _, _ in .conflict(current) })
        let result = await writer.expire(Self.session, profile: "default", entry: Self.entry)
        #expect(result == .conflict(current))
        let recorded = await steps.all()
        #expect(recorded == [
            "archive false s1",
            "remove s1 default 1764007200.0",
            "archive true s1",
        ])
    }

    @Test func anExpiryOnADeletedChatCleansUpTheRecord() async {
        let steps = Steps()
        let writer = Self.writer(steps, setArchived: { _, _ in throw SnoozeEffectError.missingSession })
        let result = await writer.expire(Self.session, profile: "default", entry: Self.entry)
        #expect(result == .deleted)
        let recorded = await steps.all()
        #expect(recorded == ["archive false s1", "remove s1 default 1764007200.0"])
    }

    @Test func anOfflineExpiryKeepsTheRecordForLater() async {
        let steps = Steps()
        let writer = Self.writer(steps, setArchived: { _, _ in throw SnoozeEffectError.unavailable })
        let result = await writer.expire(Self.session, profile: "default", entry: Self.entry)
        #expect(result == .retry)
        let recorded = await steps.all()
        #expect(recorded == ["archive false s1"])
    }

    @Test func aFailedRecordAfterAnExpiryIsRetried() async {
        let steps = Steps()
        let writer = Self.writer(steps, removeRecord: { _, _, _ in throw SnoozeEffectError.unavailable })
        let result = await writer.expire(Self.session, profile: "default", entry: Self.entry)
        #expect(result == .retry)
        let recorded = await steps.all()
        #expect(recorded == ["archive false s1", "remove s1 default 1764007200.0"])
    }
}

@Suite("Snooze hydration")
struct SnoozeHydratorTests {
    private static let entry = SnoozedEntry(stableID: "s1", sessionID: "s1", profile: "default",
                                            since: Date(timeIntervalSince1970: 1_764_000_000),
                                            until: nil, updatedAt: Date(timeIntervalSince1970: 1_764_000_000))

    private static func hydrator(
        _ steps: Steps,
        session: @escaping @Sendable (String, String) async throws -> HermesSession,
        latestDescendant: @escaping @Sendable (String, String) async throws -> String? = { _, _ in nil },
        removeRecord: @escaping @Sendable (String, String, Date?) async throws -> UnsnoozeOutcome = { _, _, _ in .deleted(true) }
    ) -> SnoozeHydrator {
        SnoozeHydrator(effects: SnoozeHydrationEffects(
            session: { id, profile in
                await steps.add("session \(id) \(profile)")
                return try await session(id, profile)
            },
            latestDescendant: { id, profile in
                await steps.add("descendant \(id) \(profile)")
                return try await latestDescendant(id, profile)
            },
            removeRecord: { stable, profile, expected in
                await steps.add("remove \(stable) \(profile)")
                return try await removeRecord(stable, profile, expected)
            }
        ))
    }

    @Test func aListedChatIsFetchedByItsCurrentId() async {
        let steps = Steps()
        let row = HermesSession(id: "s1", title: "Release prep")
        let result = await Self.hydrator(steps, session: { _, _ in row }).hydrate(Self.entry)
        #expect(result == .refreshed(row))
        let recorded = await steps.all()
        #expect(recorded == ["session s1 default"])
    }

    @Test func aRotatedIdFollowsTheLatestDescendant() async {
        let steps = Steps()
        let row = HermesSession(id: "s2", title: "Release prep")
        let result = await Self.hydrator(
            steps,
            session: { id, _ in
                if id == "s1" { throw SnoozeEffectError.missingSession }
                return row
            },
            latestDescendant: { _, _ in "s2" }
        ).hydrate(Self.entry)
        #expect(result == .moved(row, newSessionID: "s2"))
        let recorded = await steps.all()
        #expect(recorded == ["session s1 default", "descendant s1 default", "session s2 default"])
    }

    @Test func onlyWhenBothIdsAreGoneIsTheRecordRemoved() async {
        let steps = Steps()
        let result = await Self.hydrator(
            steps,
            session: { _, _ in throw SnoozeEffectError.missingSession },
            latestDescendant: { _, _ in nil }
        ).hydrate(Self.entry)
        #expect(result == .removed)
        let recorded = await steps.all()
        #expect(recorded == ["session s1 default", "descendant s1 default", "remove s1 default"])
    }

    @Test func aNetworkFailureNeverRemovesARecord() async {
        let steps = Steps()
        let result = await Self.hydrator(steps, session: { _, _ in throw SnoozeEffectError.unavailable })
            .hydrate(Self.entry)
        #expect(result == .retry)
        let recorded = await steps.all()
        #expect(recorded == ["session s1 default"])
    }

    @Test func aFailedDescendantLookupNeverRemovesARecord() async {
        let steps = Steps()
        let result = await Self.hydrator(
            steps,
            session: { _, _ in throw SnoozeEffectError.missingSession },
            latestDescendant: { _, _ in throw SnoozeEffectError.unavailable }
        ).hydrate(Self.entry)
        #expect(result == .retry)
        let recorded = await steps.all()
        #expect(recorded == ["session s1 default", "descendant s1 default"])
    }

    @Test func aDescendantThatIsAlsoGoneCleansUpTheRecord() async {
        let steps = Steps()
        let result = await Self.hydrator(
            steps,
            session: { _, _ in throw SnoozeEffectError.missingSession },
            latestDescendant: { _, _ in "s2" }
        ).hydrate(Self.entry)
        #expect(result == .removed)
        let recorded = await steps.all()
        #expect(recorded == ["session s1 default", "descendant s1 default", "session s2 default", "remove s1 default"])
    }
}
