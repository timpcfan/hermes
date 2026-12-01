import Foundation
import Testing
@testable import HermesKit

@Suite("Snoozed records")
struct SnoozedListTests {
    private static let base = Date(timeIntervalSince1970: 1_764_000_000)
    private static func t(_ seconds: Double) -> Date { base.addingTimeInterval(seconds) }

    private static func entry(_ key: String, profile: String = "default", since: Double,
                              until: Double? = nil, updated: Double? = nil, session: String? = nil) -> SnoozedEntry {
        SnoozedEntry(stableID: key, sessionID: session ?? key, profile: profile,
                     since: t(since), until: until.map(t), updatedAt: t(updated ?? since))
    }

    private struct Row: Equatable {
        var key: String
    }

    // MARK: Wire

    @Test func decodesThePluginsEntryAndPage() throws {
        let json = """
        {
          "schema_version": 1,
          "server_time": 1764000300,
          "entries": [
            {"stable_id": "a", "session_id": "a1", "since": 1764000000, "until": 1764003600, "updated_at": 1764000000},
            {"stable_id": "b", "session_id": "b1", "since": 1764000100, "until": null, "updated_at": 1764000100},
            {"not_an_entry": true}
          ]
        }
        """
        let page = try JSONDecoder().decode(SnoozedPage.self, from: Data(json.utf8))
        #expect(page.schemaVersion == 1)
        #expect(page.isSupported)
        #expect(page.serverTime == Self.t(300))
        #expect(page.entries.map(\.stableID) == ["a", "b"])
        #expect(page.entries[0].until == Self.t(3600))
        #expect(page.entries[1].until == nil)
    }

    @Test func anotherSchemaVersionIsNotSupported() throws {
        let page = try JSONDecoder().decode(SnoozedPage.self, from: Data(#"{"schema_version": 2, "server_time": 1764000300, "entries": []}"#.utf8))
        #expect(!page.isSupported)
        let missing = try JSONDecoder().decode(SnoozedPage.self, from: Data(#"{"entries": []}"#.utf8))
        #expect(!missing.isSupported)
    }

    @Test func aRecordRoundTripsThroughTheSnapshotEncoding() throws {
        let entry = Self.entry("p:ada:chat", profile: "ada", since: 10, until: 20, updated: 12)
        let data = try JSONEncoder().encode(entry)
        let again = try JSONDecoder().decode(SnoozedEntry.self, from: data)
        #expect(again == entry)
    }

    // MARK: Degradation

    @Test func onlyAnUnroutedListHidesTheRegionAndOnlyAGoneChatIsMissing() {
        #expect(SnoozeAvailability.classify(BackendClient.Failure.http(404, nil)) == .missing)
        #expect(SnoozeAvailability.classify(BackendClient.Failure.http(503, "busy")) == .offline)
        #expect(SnoozeAvailability.classify(BackendClient.Failure.signInRequired) == .offline)
        #expect(SnoozeAvailability.classify(URLError(.timedOut)) == .offline)
        #expect(SnoozeAvailability.ready.showsRegion)
        #expect(SnoozeAvailability.offline.showsRegion)
        #expect(!SnoozeAvailability.missing.showsRegion)
        #expect(!SnoozeAvailability.offline.allowsWrites)
        #expect(SnoozeAvailability.ready.allowsWrites)

        #expect(SnoozeEffectError.from(BackendClient.Failure.http(404, "Session not found")) == .missingSession)
        #expect(SnoozeEffectError.from(BackendClient.Failure.http(500, "boom")) == .unavailable)
        #expect(SnoozeEffectError.from(URLError(.notConnectedToInternet)) == .unavailable)
    }

    // MARK: Merge and clock

    @Test func aFreshListReplacesOneProfilesRecordsOnly() {
        var list = SnoozedList(entries: [
            Self.entry("home", profile: "default", since: 1),
            Self.entry("old", profile: "ada", since: 2),
        ])
        let page = SnoozedPage(schemaVersion: 1, serverTime: Self.t(100),
                               entries: [Self.entry("new", profile: "", since: 3, session: "new-1")])
        list.merge(page, profile: "ada", receivedAt: Self.t(90))
        #expect(list.keys == ["home", "new"])
        #expect(list.entry(forKey: "new")?.profile == "ada")
        #expect(list.entry(forKey: "new")?.sessionID == "new-1")
        #expect(list.serverTime == Self.t(100))
    }

    @Test func theServerClockCorrectsThisDevicesClock() {
        var list = SnoozedList(entries: [])
        list.merge(SnoozedPage(schemaVersion: 1, serverTime: Self.t(1_000), entries: []),
                   profile: "default", receivedAt: Self.t(940))
        // The server is a minute ahead: its now is this device's now plus 60.
        #expect(list.clockOffset(at: Self.t(940)) == 60)
        #expect(list.serverNow(at: Self.t(940)) == Self.t(1_000))
        // Without a list, the device's clock stands alone.
        #expect(SnoozedList().clockOffset(at: Self.t(940)) == 0)
    }

    @Test func removingAProfileLeavesTheOthers() {
        var list = SnoozedList(entries: [
            Self.entry("home", profile: "default", since: 1),
            Self.entry("other", profile: "ada", since: 2),
        ])
        list.removeAll(profile: "ada")
        #expect(list.keys == ["home"])
    }

    // MARK: Order

    @Test func timedRecordsComeFirstSoonestOnTopThenTheOnesThatStay() {
        let rows = [Row(key: "always-old"), Row(key: "late"), Row(key: "always-new"), Row(key: "soon")]
        let entries = [
            "always-old": Self.entry("always-old", since: 10),
            "late": Self.entry("late", since: 1, until: 900),
            "always-new": Self.entry("always-new", since: 30),
            "soon": Self.entry("soon", since: 2, until: 300),
        ]
        #expect(SnoozedList.ordered(rows, key: \.key, entries: entries).map(\.key) == ["soon", "late", "always-new", "always-old"])
    }

    @Test func tiesAndMissingRecordsKeepTheirOrder() {
        let rows = [Row(key: "b"), Row(key: "a"), Row(key: "unknown"), Row(key: "c")]
        let entries = [
            "a": Self.entry("a", since: 1, until: 500),
            "b": Self.entry("b", since: 2, until: 500),
            "c": Self.entry("c", since: 2),
        ]
        // Equal times keep the list's order; a record the app hasn't read yet sits last.
        #expect(SnoozedList.ordered(rows, key: \.key, entries: entries).map(\.key) == ["b", "a", "c", "unknown"])
    }

    // MARK: Expiry

    @Test func dueRecordsAreTheOnesAtOrPastTheirTime() {
        let list = SnoozedList(entries: [
            Self.entry("past", since: 1, until: 100),
            Self.entry("exact", since: 1, until: 200),
            Self.entry("later", since: 1, until: 300),
            Self.entry("always", since: 1),
        ])
        #expect(list.due(at: Self.t(150)).map(\.stableID) == ["past"])
        #expect(list.due(at: Self.t(200)).map(\.stableID) == ["past", "exact"])
        #expect(list.due(at: Self.t(400)).map(\.stableID) == ["past", "exact", "later"])
        #expect(list.nextDeadline(after: Self.t(200)) == Self.t(300))
        #expect(SnoozedList(entries: [Self.entry("always", since: 1)]).nextDeadline(after: Self.t(0)) == nil)
    }

    // MARK: Reconciliation

    @Test func anUnarchivedChatPastTheGraceIsAnOrphan() {
        let list = SnoozedList(entries: [
            Self.entry("orphan", since: 1, updated: 10),
            Self.entry("young", since: 1, updated: 95),
            Self.entry("archived", since: 1, updated: 10),
            Self.entry("unknown", since: 1, updated: 10),
            Self.entry("in-flight", since: 1, updated: 10),
        ])
        let archived = ["orphan": false, "young": false, "archived": true, "in-flight": false]
        let orphans = list.orphans(archived: archived, inFlight: ["in-flight"], at: Self.t(100), grace: 30)
        #expect(orphans.map(\.stableID) == ["orphan"])
    }

    @Test func exactlyAtTheGraceIsNotYetAnOrphan() {
        let list = SnoozedList(entries: [Self.entry("a", since: 1, updated: 70)])
        #expect(list.orphans(archived: ["a": false], at: Self.t(100), grace: 30).isEmpty)
        #expect(list.orphans(archived: ["a": false], at: Self.t(100.5), grace: 30).map(\.stableID) == ["a"])
    }

    // MARK: Snapshot

    @Test func aSnapshotRoundTripsInItsOwnFileAndIsRemovedPerProfile() throws {
        let directory = URL.temporaryDirectory.appending(path: "snoozed-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let gateway = UUID()
        let session = HermesSession(id: "a1", title: "Release prep")
        let snapshot = SnoozedSnapshot(savedAt: Self.t(5), serverTime: Self.t(4),
                                       entries: [Self.entry("a", since: 1, updated: 2)], sessions: [session])
        SnoozedSnapshotStore.save(snapshot, gateway: gateway, profile: "ada", in: directory)
        // Dates cross the file as Unix seconds and back, so they can differ below a printed
        // second; what matters is that the records and rows are the ones written.
        let loaded = try #require(SnoozedSnapshotStore.load(gateway: gateway, profile: "ada", in: directory))
        #expect(loaded.entries == snapshot.entries)
        #expect(loaded.sessions.map(\.id) == snapshot.sessions.map(\.id))
        #expect(loaded.sessions.map(\.title) == snapshot.sessions.map(\.title))
        #expect(SnoozedSnapshotStore.load(gateway: gateway, profile: "default", in: directory) == nil)

        SnoozedSnapshotStore.save(snapshot, gateway: gateway, profile: "default", in: directory)
        SnoozedSnapshotStore.remove(gateway: gateway, profile: "ada", in: directory)
        #expect(SnoozedSnapshotStore.load(gateway: gateway, profile: "ada", in: directory) == nil)
        #expect(SnoozedSnapshotStore.load(gateway: gateway, profile: "default", in: directory) != nil)

        SnoozedSnapshotStore.removeAll(gateway: gateway, in: directory)
        #expect(SnoozedSnapshotStore.load(gateway: gateway, profile: "default", in: directory) == nil)
    }

    // MARK: Durations and words

    @Test func tonightIsOfferedOnlyBeforeHalfPastSeven() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        func local(_ hour: Int, _ minute: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: hour, minute: minute))!
        }
        #expect(SnoozeDuration.offered(now: local(19, 29), calendar: calendar).contains(.tonight))
        #expect(!SnoozeDuration.offered(now: local(19, 30), calendar: calendar).contains(.tonight))
        #expect(SnoozeDuration.offered(now: local(21, 0), calendar: calendar) == [.hour, .tomorrow, .threeDays, .week, .always])
    }

    @Test func durationsLandAtTheirLocalTimes() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 14, minute: 10))!
        #expect(SnoozeDuration.hour.until(from: now, calendar: calendar) == now.addingTimeInterval(3600))
        #expect(SnoozeDuration.tonight.until(from: now, calendar: calendar)
            == calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 20))!)
        #expect(SnoozeDuration.tomorrow.until(from: now, calendar: calendar)
            == calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 9))!)
        #expect(SnoozeDuration.threeDays.until(from: now, calendar: calendar) == now.addingTimeInterval(3 * 86_400))
        #expect(SnoozeDuration.week.until(from: now, calendar: calendar) == now.addingTimeInterval(7 * 86_400))
        #expect(SnoozeDuration.always.until(from: now, calendar: calendar) == nil)
    }

    @Test func aCustomTimeMustBeMoreThanAMinuteOut() {
        let now = Self.base
        #expect(SnoozeDuration.isCustomValid(now.addingTimeInterval(61), now: now))
        #expect(!SnoozeDuration.isCustomValid(now.addingTimeInterval(60), now: now))
        #expect(!SnoozeDuration.isCustomValid(now.addingTimeInterval(-3600), now: now))
    }

    @Test func aRowsEndSaysWhenItComesBack() {
        let now = Self.base
        #expect(SnoozeTimeText.short(until: nil, now: now) == String(localized: "Indefinitely"))
        #expect(SnoozeTimeText.short(until: now.addingTimeInterval(30), now: now) == "1m")
        #expect(SnoozeTimeText.short(until: now.addingTimeInterval(2 * 3600), now: now) == "2h")
        #expect(SnoozeTimeText.short(until: now.addingTimeInterval(3 * 86_400), now: now) == "3d")
        #expect(SnoozeTimeText.short(until: now.addingTimeInterval(-1), now: now) == String(localized: "now"))
        // A length picked a moment ago: its whole unit, not 60m or 24h.
        #expect(SnoozeTimeText.short(until: now.addingTimeInterval(3600 - 1), now: now) == "1h")
        #expect(SnoozeTimeText.short(until: now.addingTimeInterval(86_400 - 1), now: now) == "1d")
        #expect(SnoozeTimeText.short(until: now.addingTimeInterval(6 * 86_400), now: now) == "6d")
        // A week out, the row names the day instead of counting down.
        let far = now.addingTimeInterval(7 * 86_400)
        #expect(SnoozeTimeText.short(until: far, now: now) == far.formatted(.dateTime.month(.abbreviated).day()))
    }
}
