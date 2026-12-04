import Foundation
import HermesKit
import os

/// The inbox's Snoozed region for one gateway (`docs/inbox.md` §2a Snoozed): chats set aside with
/// the gateway's `hermes-snooze` plugin, out of Main and above Settled until their time comes.
///
/// The plugin is the truth: its `/list` is read per profile, merged here, and every write goes
/// through `SnoozeWriter` so the record and Hermes' `archived` flag never disagree. A chat the
/// regular list doesn't hold (a snoozed chat is archived, so it never does) is fetched by id; the
/// rows also go to an Application Support snapshot so a cold launch with the gateway away still
/// draws the region, read-only.
@MainActor
@Observable
final class SnoozedChats {
    /// One profile the sidebar is listing: `name` is what the plugin route is asked for, `isHome`
    /// only marks the gateway's own (the logical profile is the name either way).
    private struct Profile: Hashable, Sendable {
        var name: String
        var isHome: Bool
    }

    @ObservationIgnored private weak var workspace: BotWorkspace?
    private(set) var list = SnoozedList()
    /// Rows for entries the regular chat list doesn't hold. Keyed by the record's `stableID`.
    private(set) var rows: [String: HermesSession] = [:]
    /// What each active profile's plugin is doing (`docs/inbox.md` §2a Snoozed, degradation).
    private(set) var availability: [String: SnoozeAvailability] = [:]
    private(set) var activeProfiles: [String] = []
    /// Bumped when the records or their rows change: the inbox's built regions read it.
    private(set) var revision = 0
    /// Open on this device, per gateway; Snoozed starts open, unlike Settled.
    var isExpanded: Bool {
        didSet {
            guard isExpanded != oldValue else { return }
            UserDefaults.standard.set(isExpanded, forKey: Self.expandedKey(gateway))
        }
    }
    /// A snoozed chat opened from search: it shows in the region while it's the one open.
    var revealed: HermesSession?
    /// Chats with a snooze write on its way: reconciliation leaves their records alone.
    private(set) var inFlight: Set<String> = []
    /// Records whose chat came back but whose removal didn't land: retried on the next refresh,
    /// without the reconciliation grace.
    private(set) var pendingCleanup: Set<String> = []

    @ObservationIgnored private let gateway: UUID
    @ObservationIgnored private let snapshotDirectory: URL
    @ObservationIgnored private var reloadTask: Task<Void, Never>?
    @ObservationIgnored private var reloadGeneration = 0
    @ObservationIgnored private var reloadAgain = false
    @ObservationIgnored private var refreshHydration = false
    @ObservationIgnored private var expiryTimer: Task<Void, Never>?
    /// Entries a hydration call is already out for (single-flight).
    @ObservationIgnored private var hydrating: Set<String> = []
    @ObservationIgnored private var hydratedAt: [String: Date] = [:]
    /// Ids already rewritten in the plugin after a compression moved a chat (once per launch).
    @ObservationIgnored private var movedRewrites: Set<String> = []
    @ObservationIgnored private static let log = Logger(subsystem: "co.caffeinatedcode.hermes", category: "snoozed")
    /// A hydrated row is fetched again after this long, for its title and last activity.
    private static let hydrationAge: TimeInterval = 60

    init(workspace: BotWorkspace, snapshotDirectory: URL = HermesStorage.applicationSupport.appending(path: "Snoozed", directoryHint: .isDirectory)) {
        self.workspace = workspace
        gateway = workspace.id
        self.snapshotDirectory = snapshotDirectory
        isExpanded = UserDefaults.standard.object(forKey: Self.expandedKey(workspace.id)) as? Bool ?? true
    }

    private static func expandedKey(_ id: UUID) -> String { "inbox.snoozedExpanded.\(id.uuidString)" }

    private var client: BackendClient? { workspace?.roster?.boardClient }
    private var homeProfile: String {
        workspace?.bot.profileName
            ?? workspace?.roster?.profiles.first(where: \.isDefault)?.name
            ?? "default"
    }

    // MARK: Reading

    /// The chat list (or the foreground) moved: one read, shared by calls close together.
    func refresh(forceHydration: Bool = false) {
        guard workspace != nil else { return }
        if forceHydration { refreshHydration = true }
        guard reloadTask == nil else {
            reloadAgain = true
            return
        }
        reloadGeneration += 1
        let generation = reloadGeneration
        reloadTask = Task { [weak self] in
            // A refresh right behind another (a turn's, a list read's) shares one round trip.
            try? await Task.sleep(for: .milliseconds(300))
            while let self, !Task.isCancelled {
                let force = self.refreshHydration
                self.refreshHydration = false
                self.reloadAgain = false
                await self.reload(forceHydration: force)
                guard self.reloadAgain else { break }
            }
            guard let self, self.reloadGeneration == generation else { return }
            self.reloadTask = nil
        }
    }

    private func reload(forceHydration: Bool) async {
        let profiles = profileTargets()
        activeProfiles = profiles.map(\.name)
        guard let client else {
            // Without Bot Mode there is no backend to carry the plugin's routes.
            availability = Dictionary(uniqueKeysWithValues: profiles.map { ($0.name, .missing) })
            list.removeAll(profiles: profiles.map(\.name))
            return
        }
        let reads = await readLists(profiles, with: client)
        var fresh: Set<String> = []
        for read in reads {
            switch read.availability {
            case .ready:
                if let page = read.page { list.merge(page, profile: read.profile, receivedAt: .now) }
                availability[read.profile] = .ready
                fresh.insert(read.profile)
            case .missing:
                list.removeAll(profile: read.profile)
                for key in rows.keys where list.entry(forKey: key) == nil { rows[key] = nil }
                SnoozedSnapshotStore.remove(gateway: gateway, profile: read.profile, in: snapshotDirectory)
                availability[read.profile] = .missing
            case .offline, .unknown:
                availability[read.profile] = .offline
                loadSnapshot(for: read.profile)
            }
        }
        await hydrateMissing(force: forceHydration)
        await reconcile(profiles: Set(profiles.map(\.name)))
        for profile in fresh {
            await expireDue(profile: profile)
        }
        saveSnapshots(profiles: Set(profiles.map(\.name)))
        scheduleExpiry()
        revision &+= 1
    }

    private struct ProfileRead: Sendable {
        var profile: String
        var page: SnoozedPage?
        var availability: SnoozeAvailability
    }

    private func readLists(_ profiles: [Profile], with client: BackendClient) async -> [ProfileRead] {
        await withTaskGroup(of: ProfileRead.self) { group in
            for profile in profiles {
                group.addTask {
                    do {
                        let page = try await client.snoozedList(profile: profile.name)
                        return ProfileRead(profile: profile.name, page: page,
                                           availability: page.isSupported ? .ready : .missing)
                    } catch {
                        return ProfileRead(profile: profile.name, page: nil,
                                           availability: SnoozeAvailability.classify(error))
                    }
                }
            }
            var reads: [ProfileRead] = []
            for await read in group { reads.append(read) }
            return reads
        }
    }

    /// The profiles this sidebar is showing: the one profile filter, every Bot's when the list
    /// holds every profile, else the gateway's own.
    private func profileTargets() -> [Profile] {
        guard let workspace else { return [] }
        let home = Profile(name: homeProfile, isHome: true)
        if !workspace.listsEveryProfile { return [home] }
        if let filtered = workspace.inboxScope.profile {
            return [Profile(name: filtered, isHome: filtered == home.name)]
        }
        let names = workspace.roster?.profiles.map(\.name) ?? []
        var profiles = [home]
        for name in names where name != home.name {
            profiles.append(Profile(name: name, isHome: false))
        }
        return profiles
    }

    // MARK: Snapshot

    private func loadSnapshot(for profile: String) {
        guard let snapshot = SnoozedSnapshotStore.load(gateway: gateway, profile: profile, in: snapshotDirectory) else {
            return
        }
        if list.entries(of: profile).isEmpty {
            var page = SnoozedPage(schemaVersion: SnoozedPage.supportedSchemaVersion,
                                   serverTime: snapshot.serverTime ?? snapshot.savedAt,
                                   entries: snapshot.entries)
            page.entries = page.entries.map { entry in
                var entry = entry
                entry.profile = profile
                return entry
            }
            list.merge(page, profile: profile, receivedAt: snapshot.savedAt)
        }
        for row in snapshot.sessions {
            let key = ProfileRowKey.key(profile: profile == homeProfile ? nil : profile, lineageID: row.lineageID)
            if rows[key] == nil { rows[key] = row }
        }
    }

    private func saveSnapshots(profiles: Set<String>) {
        for profile in profiles {
            guard availability[profile]?.showsRegion == true else { continue }
            let entries = list.entries(of: profile)
            guard !entries.isEmpty else {
                SnoozedSnapshotStore.remove(gateway: gateway, profile: profile, in: snapshotDirectory)
                continue
            }
            let sessions = entries.compactMap { rows[$0.stableID] }
            let snapshot = SnoozedSnapshot(savedAt: .now, serverTime: list.serverTime,
                                           entries: entries, sessions: sessions)
            SnoozedSnapshotStore.save(snapshot, gateway: gateway, profile: profile, in: snapshotDirectory)
        }
    }

    // MARK: Hydration

    private func hydrateMissing(force: Bool) async {
        let listed = Set(workspace?.allSessions.map(\.stableID) ?? [])
        let now = Date.now
        let candidates = visibleEntries.filter { entry in
            guard !listed.contains(entry.stableID), !hydrating.contains(entry.stableID) else { return false }
            guard let hydrated = hydratedAt[entry.stableID] else { return true }
            return force && now.timeIntervalSince(hydrated) > Self.hydrationAge
        }
        guard !candidates.isEmpty, let client else { return }
        let byKey = Dictionary(uniqueKeysWithValues: candidates.map { ($0.stableID, $0) })
        let hydrator = makeHydrator(client)
        await withTaskGroup(of: (String, SnoozeHydrationOutcome).self) { group in
            var pending = candidates.makeIterator()
            var running = 0
            while running < 4, let entry = pending.next() {
                hydrating.insert(entry.stableID)
                group.addTask { (entry.stableID, await hydrator.hydrate(entry)) }
                running += 1
            }
            while let (key, outcome) = await group.next() {
                running -= 1
                hydrating.remove(key)
                if let entry = byKey[key] { apply(outcome, to: entry, with: client) }
                if let entry = pending.next() {
                    hydrating.insert(entry.stableID)
                    group.addTask { (entry.stableID, await hydrator.hydrate(entry)) }
                    running += 1
                }
            }
        }
    }

    private func makeHydrator(_ client: BackendClient) -> SnoozeHydrator {
        SnoozeHydrator(effects: SnoozeHydrationEffects(
            session: { id, profile in
                do {
                    return try await client.session(id: id, profile: profile)
                } catch {
                    throw SnoozeEffectError.from(error)
                }
            },
            latestDescendant: { id, profile in
                do {
                    return try await client.latestDescendant(sessionID: id, profile: profile)
                } catch {
                    throw SnoozeEffectError.from(error)
                }
            },
            removeRecord: { stable, profile, expected in
                do {
                    return try await client.unsnooze(stableID: stable, profile: profile, expectedUntil: expected)
                } catch {
                    throw SnoozeEffectError.from(error)
                }
            }
        ))
    }

    private func apply(_ outcome: SnoozeHydrationOutcome, to entry: SnoozedEntry, with client: BackendClient) {
        switch outcome {
        case .refreshed(let row):
            rows[entry.stableID] = tagged(row, profile: entry.profile)
            hydratedAt[entry.stableID] = .now
        case .moved(let row, let newSessionID):
            rows[entry.stableID] = tagged(row, profile: entry.profile)
            hydratedAt[entry.stableID] = .now
            if var current = list.entry(forKey: entry.stableID) {
                current.sessionID = newSessionID
                list.put(current)
            }
            // The plugin keeps the id it was given: write the rotated one back once, so the next
            // list doesn't send every reader through `latest-descendant` again.
            if movedRewrites.insert(entry.stableID).inserted {
                Task {
                    _ = try? await client.snooze(stableID: entry.stableID, sessionID: newSessionID,
                                                 profile: entry.profile, until: entry.until)
                }
            }
        case .removed:
            list.remove(entry.stableID)
            rows[entry.stableID] = nil
            hydratedAt[entry.stableID] = nil
        case .retry:
            break
        }
    }

    private func tagged(_ row: HermesSession, profile: String) -> HermesSession {
        var row = row
        row.archived = true
        if profile == homeProfile {
            row.keyProfile = nil
            row.profile = nil
        } else {
            row.keyProfile = profile
            row.profile = profile
        }
        return row
    }

    // MARK: Reconciliation

    /// Records whose chat Hermes says isn't archived any more (someone un-archived it on another
    /// device or in Desktop), past the grace, are removed; so are the pending cleanups.
    private func reconcile(profiles: Set<String>) async {
        guard let client else { return }
        let now = list.serverNow()
        var archived: [String: Bool] = [:]
        for key in list.entries.keys where profiles.contains(list.entry(forKey: key)?.profile ?? "") {
            if let row = currentRow(forKey: key) { archived[key] = row.archived }
        }
        let due = list.orphans(archived: archived, inFlight: inFlight, at: now)
            .filter { profiles.contains($0.profile) }
        var cleanups: [SnoozedEntry] = []
        for key in Array(pendingCleanup) {
            guard let entry = list.entry(forKey: key) else {
                pendingCleanup.remove(key)
                continue
            }
            cleanups.append(entry)
        }
        for entry in due + cleanups {
            do {
                _ = try await client.unsnooze(stableID: entry.stableID, profile: entry.profile,
                                              expectedUntil: entry.until)
                list.remove(entry.stableID)
                pendingCleanup.remove(entry.stableID)
                rows[entry.stableID] = nil
            } catch {
                // Offline: the next refresh tries again. A pending cleanup stays pending.
                let nsError = error as NSError
                Self.log.error("snoozed cleanup: \(nsError.domain, privacy: .public) \(nsError.code)")
            }
        }
    }

    // MARK: Expiry

    private func scheduleExpiry() {
        expiryTimer?.cancel()
        expiryTimer = nil
        let now = list.serverNow()
        guard let next = list.nextDeadline(after: now) else { return }
        // A countdown that moved while this ran rebuilds the timer on the next list.
        expiryTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, next.timeIntervalSince(now))))
            guard let self, !Task.isCancelled else { return }
            self.refresh()
        }
    }

    /// The chats whose time has come, from the list just read: Hermes un-archives each, then the
    /// plugin's record goes with its countdown as the lock (`SnoozeWriter.expire`).
    private func expireDue(profile: String) async {
        guard availability[profile] == .ready, let client else { return }
        let due = list.due(at: list.serverNow()).filter { $0.profile == profile }
        guard !due.isEmpty else { return }
        let writer = makeWriter(client)
        let sessions = Dictionary(uniqueKeysWithValues: due.compactMap { entry in
            currentRow(forKey: entry.stableID).map { (entry.stableID, $0) }
        })
        await withTaskGroup(of: (String, ExpireResult).self) { group in
            var pending = due.makeIterator()
            var running = 0
            while running < 3, let entry = pending.next() {
                guard let session = sessions[entry.stableID] else { continue }
                group.addTask { (entry.stableID, await writer.expire(session, profile: entry.profile, entry: entry)) }
                running += 1
            }
            while let (key, result) = await group.next() {
                running -= 1
                apply(result, key: key)
                if let entry = pending.next(), let session = sessions[entry.stableID] {
                    group.addTask { (entry.stableID, await writer.expire(session, profile: entry.profile, entry: entry)) }
                    running += 1
                }
            }
        }
    }

    private func apply(_ result: ExpireResult, key: String) {
        switch result {
        case .restored:
            let row = rows[key] ?? workspace?.session(forKey: key)
            remove(key)
            if let row { workspace?.noteSnoozeRestored(row) }
        case .deleted:
            remove(key)
        case .conflict(let current):
            if let current {
                list.put(taggedProfile(current))
            } else {
                remove(key)
            }
        case .retry:
            break
        }
    }

    private func remove(_ key: String) {
        list.remove(key)
        rows[key] = nil
        hydratedAt[key] = nil
        pendingCleanup.remove(key)
    }

    private func taggedProfile(_ entry: SnoozedEntry) -> SnoozedEntry {
        var entry = entry
        if entry.profile.isEmpty { entry.profile = homeProfile }
        return entry
    }

    // MARK: Writing

    /// Sets a chat aside: the plugin's record first, then `archived` (`SnoozeWriter`). The chat
    /// leaves the list once both landed; a plugin that can't be reached changes nothing.
    @discardableResult
    func snooze(_ session: HermesSession, until: Date?) async throws -> SnoozedEntry {
        guard let client, let workspace else { throw SnoozeWriteError.pluginUnavailable }
        let profile = profile(for: session)
        guard availability[profile]?.allowsWrites ?? false else { throw SnoozeWriteError.pluginUnavailable }
        let writer = makeWriter(client)
        inFlight.insert(session.stableID)
        defer { inFlight.remove(session.stableID) }
        let entry = try await writer.snooze(session, profile: profile, until: until)
        list.put(taggedProfile(entry))
        rows[session.stableID] = tagged(session, profile: profile)
        workspace.noteSnoozed(session)
        scheduleExpiry()
        revision &+= 1
        return entry
    }

    /// Brings a chat back: `archived: false`, then the record. A record that couldn't go is a
    /// pending cleanup, retried on the next refresh; the chat is in Main either way.
    func unsnooze(_ session: HermesSession) async throws {
        guard let client, workspace != nil else { return }
        let profile = profile(for: session)
        guard availability[profile]?.allowsWrites ?? false else { throw SnoozeWriteError.pluginUnavailable }
        let writer = makeWriter(client)
        let entry = list.entry(forKey: session.stableID)
        inFlight.insert(session.stableID)
        defer { inFlight.remove(session.stableID) }
        let result = try await writer.unsnooze(session, profile: profile, entry: entry)
        remove(session.stableID)
        if result == .pendingCleanup { pendingCleanup.insert(session.stableID) }
        workspace?.noteSnoozeRestored(session)
        scheduleExpiry()
        revision &+= 1
    }

    /// Changes how long a snoozed chat stays aside. Only the record moves: the chat is archived
    /// already, and a failed write leaves the old countdown in place.
    @discardableResult
    func changeDuration(_ session: HermesSession, until: Date?) async throws -> SnoozedEntry {
        guard let client else { throw SnoozeWriteError.pluginUnavailable }
        let profile = profile(for: session)
        guard availability[profile]?.allowsWrites ?? false else { throw SnoozeWriteError.pluginUnavailable }
        do {
            let entry = try await client.snooze(stableID: session.stableID, sessionID: session.id,
                                                profile: profile, until: until)
            list.put(taggedProfile(entry))
            scheduleExpiry()
            revision &+= 1
            return entry
        } catch {
            throw SnoozeWriteError.pluginUnavailable
        }
    }

    /// The chat was deleted here: its record goes too, without waiting for a list to call it an
    /// orphan (`docs/inbox.md` §2a Snoozed).
    func forget(_ session: HermesSession) {
        guard let entry = list.entry(forKey: session.stableID) else { return }
        remove(session.stableID)
        if let client {
            Task {
                _ = try? await client.unsnooze(stableID: entry.stableID, profile: entry.profile,
                                               expectedUntil: entry.until)
            }
        }
        revision &+= 1
    }

    private func makeWriter(_ client: BackendClient) -> SnoozeWriter {
        SnoozeWriter(effects: SnoozeEffects(
            snoozeRecord: { stable, sessionID, profile, until in
                do {
                    return try await client.snooze(stableID: stable, sessionID: sessionID,
                                                   profile: profile, until: until)
                } catch {
                    throw SnoozeEffectError.from(error)
                }
            },
            removeRecord: { stable, profile, expected in
                do {
                    return try await client.unsnooze(stableID: stable, profile: profile, expectedUntil: expected)
                } catch {
                    throw SnoozeEffectError.from(error)
                }
            },
            setArchived: { [weak self] session, archived in
                guard let self else { throw SnoozeEffectError.unavailable }
                try await self.workspace?.setArchivedForSnooze(session, archived: archived)
            }
        ))
    }

    // MARK: For the list

    /// The key a chat is filed under: its profile, else the gateway's own.
    func profile(for session: HermesSession) -> String {
        session.keyProfile ?? homeProfile
    }

    /// Every record the region draws: its profile is active and its plugin is known or offline.
    var visibleEntries: [SnoozedEntry] {
        let active = Set(activeProfiles)
        return list.entries.values.filter { entry in
            active.contains(entry.profile) && availability[entry.profile]?.showsRegion == true
        }
    }

    var visibleKeys: Set<String> { Set(visibleEntries.map(\.stableID)) }

    func entry(forKey key: String) -> SnoozedEntry? { list.entry(forKey: key) }

    func session(forKey key: String) -> HermesSession? {
        if let revealed, revealed.stableID == key { return revealed }
        return rows[key]
    }

    func update(_ updated: HermesSession) {
        let key = updated.stableID
        var changed = false
        if let existing = rows[key] {
            rows[key] = SettledList.merged(existing: existing, updated: updated)
            changed = true
        }
        if let revealed, revealed.stableID == key {
            self.revealed = SettledList.merged(existing: revealed, updated: updated)
            changed = true
        }
        if changed { revision &+= 1 }
    }

    func contains(_ key: String) -> Bool {
        visibleKeys.contains(key)
    }

    /// The region shows: a plugin answered (or is only away) and it has rows, or search is showing
    /// one.
    var isVisible: Bool { !visibleKeys.isEmpty || revealed != nil }

    /// Any profile's plugin is missing: a row or menu for it must not be offered.
    private var hasMissingProfile: Bool {
        activeProfiles.contains { availability[$0] == .missing }
    }

    /// Snooze can be written for this chat's profile, now.
    func canWrite(_ session: HermesSession) -> Bool {
        availability[profile(for: session)]?.allowsWrites ?? false
    }

    /// The region's header dot: a snoozed chat had activity since it was set aside.
    var hasActivity: Bool {
        visibleEntries.contains { entry in
            guard let row = rows[entry.stableID] ?? workspace?.session(forKey: entry.stableID) else { return false }
            return (row.lastActive ?? .distantPast) > entry.since
        }
    }

    /// The rows the inbox adds to its list for the Snoozed region (archived, so the regular list
    /// never holds them): the entry's own row, marked archived.
    var inboxRows: [HermesSession] {
        visibleEntries.compactMap { entry in
            guard let row = rows[entry.stableID] ?? workspace?.session(forKey: entry.stableID) else { return nil }
            var copy = row
            copy.archived = true
            return copy
        }
    }

    /// How many snoozed chats are archived in one profile: Settled's count leaves them out
    /// (`docs/inbox.md` §2a Snoozed).
    func settledDeduction(profile: String?) -> Int {
        list.entries.values.filter { entry in
            guard profile == nil || entry.profile == profile else { return false }
            return rows[entry.stableID]?.archived ?? true
        }.count
    }

    var menuReportsMissingProfile: Bool { hasMissingProfile }

    private func currentRow(forKey key: String) -> HermesSession? {
        rows[key] ?? workspace?.session(forKey: key)
    }

    // MARK: Lifecycle

    /// The gateway or its profile changed: nothing read here holds.
    func reset() {
        cancelInFlight()
        list = SnoozedList()
        rows = [:]
        availability = [:]
        activeProfiles = []
        hydratedAt = [:]
        pendingCleanup = []
        movedRewrites = []
        revealed = nil
        revision &+= 1
    }

    /// Stops every call on its way; answers that come back later find a newer generation or
    /// nothing to land on.
    func cancelInFlight() {
        reloadGeneration += 1
        reloadTask?.cancel()
        reloadTask = nil
        reloadAgain = false
        expiryTimer?.cancel()
        expiryTimer = nil
        hydrating = []
    }

    func tearDown() {
        cancelInFlight()
    }
}

private extension SnoozedList {
    mutating func removeAll(profiles: [String]) {
        for profile in profiles { removeAll(profile: profile) }
    }
}
