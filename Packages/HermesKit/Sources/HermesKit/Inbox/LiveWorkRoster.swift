import Foundation

/// Counts of background work still running outside a conversation's main turn: delegated helpers
/// (`subagents`) and running background processes (`processes`), as reported by `subagent.roster`
/// (`tui_gateway/methods_subagents.py`).
public struct LiveWorkCounts: Equatable, Hashable, Sendable {
    public var subagents: Int
    public var processes: Int

    public var total: Int { subagents + processes }
    public var isEmpty: Bool { subagents == 0 && processes == 0 }

    public static let zero = LiveWorkCounts()

    public init(subagents: Int = 0, processes: Int = 0) {
        self.subagents = max(0, subagents)
        self.processes = max(0, processes)
    }
}

/// App-wide sidebar snapshot of which conversations still have helpers or background processes
/// running (`subagent.roster`), bucketed per profile so a failing profile never clears another's
/// rows and two profiles with the same stored session id never collide.
///
/// Mirrors Hermes Desktop's `live-work-roster.ts`: each bucket stamps `at` when its read was
/// **sent**, so an attached conversation's event-fed state wins when it is newer than `at`, while
/// an older event-fed state yields to the fresher roster read (clearing stale rows from panes that
/// stopped listening).
public struct LiveWorkRoster: Equatable, Sendable {
    /// One profile's last successful `subagent.roster` read.
    public struct Bucket: Equatable, Sendable {
        /// When the `subagent.roster` request was sent (not when it arrived).
        public var at: Date
        /// Stored session id → non-empty counts.
        public var sessions: [String: LiveWorkCounts]
        /// False after a socket disconnect/reconnect until a fresh read replaces this bucket.
        /// Counts stay readable while unverified so rows never flash back to Done on brief drops.
        public var verified: Bool

        public init(at: Date, sessions: [String: LiveWorkCounts], verified: Bool = true) {
            self.at = at
            self.sessions = sessions
            self.verified = verified
        }
    }

    /// A profile bucket's answer for one conversation, paired with when that bucket's read was sent.
    public struct Snapshot: Equatable, Sendable {
        public var counts: LiveWorkCounts
        public var at: Date

        public init(counts: LiveWorkCounts, at: Date) {
            self.counts = counts
            self.at = at
        }
    }

    /// Event-fed live-work state for an attached conversation, paired with when it last heard from
    /// Hermes (`subagent.*` event or `subagent.list` reconcile).
    public struct EventState: Equatable, Sendable {
        public var counts: LiveWorkCounts
        public var updatedAt: Date

        public init(counts: LiveWorkCounts, updatedAt: Date) {
            self.counts = counts
            self.updatedAt = updatedAt
        }
    }

    /// Exponential backoff for transient `subagent.roster` failures, capped at 5 minutes.
    public struct Backoff: Equatable, Sendable {
        public static let baseInterval: TimeInterval = 10
        public static let maxInterval: TimeInterval = 300

        public private(set) var failures = 0
        public private(set) var nextAllowedAt: Date = .distantPast

        public init() {}

        public func isAllowed(at now: Date) -> Bool {
            now >= nextAllowedAt
        }

        public mutating func recordFailure(at now: Date) {
            failures += 1
            let shift = min(failures, 10)
            let delay = min(Self.baseInterval * Double(1 << shift), Self.maxInterval)
            nextAllowedAt = now.addingTimeInterval(delay)
        }

        public mutating func recordSuccess() {
            reset()
        }

        public mutating func reset() {
            failures = 0
            nextAllowedAt = .distantPast
        }
    }

    public private(set) var buckets: [String: Bucket] = [:]

    public init() {}

    /// True when at least one profile bucket holds a session with live work.
    public var hasLiveWork: Bool {
        buckets.values.contains { !$0.sessions.isEmpty }
    }

    public func bucket(for profile: String) -> Bucket? {
        buckets[Self.bucketKey(profile)]
    }

    /// True when `profile` has never been read or its cached bucket was marked unverified after a
    /// disconnect/reconnect and awaits replacement by a fresh read.
    public func needsRefresh(for profile: String) -> Bool {
        guard let bucket = buckets[Self.bucketKey(profile)] else { return true }
        return !bucket.verified
    }

    /// Replaces one profile's bucket with the non-empty counts from a read sent at `at`.
    public mutating func set(profile: String, at: Date, sessions: [String: LiveWorkCounts]) {
        let nonEmpty = sessions.filter { !$0.value.isEmpty }
        buckets[Self.bucketKey(profile)] = Bucket(at: at, sessions: nonEmpty, verified: true)
    }

    /// Marks every bucket unverified (e.g. on socket disconnect or reconnect) while keeping the
    /// last known counts intact so rows do not flash back to Done/ended before the next read lands.
    public mutating func markAllUnverified() {
        for key in buckets.keys {
            buckets[key]?.verified = false
        }
    }

    /// Drops one profile's bucket (e.g. after an authoritative `4064` unknown-profile response).
    public mutating func clear(profile: String) {
        buckets.removeValue(forKey: Self.bucketKey(profile))
    }

    /// Drops every bucket (e.g. when the gateway reports `-32601` unsupported method).
    public mutating func clearAll() {
        buckets.removeAll()
    }

    /// Drops buckets for profiles no longer present in the chat list.
    public mutating func prune(keeping profiles: Set<String>) {
        let normalized = Set(profiles.map(Self.bucketKey))
        buckets = buckets.filter { normalized.contains($0.key) }
    }

    // MARK: O(1) lookup

    /// O(1) lookup for one session in its profile's bucket, matching both its current stored `id`
    /// and its `lineageID` (a child started before compression still names the older tip id).
    /// Returns `nil` when this session's profile has no bucket yet.
    public func read(for session: HermesSession, homeProfile: String = "default") -> Snapshot? {
        let profile = Self.bucketKey(Self.normalizedProfile(session.keyProfile) ?? homeProfile)
        guard let bucket = buckets[profile] else { return nil }
        return Snapshot(counts: Self.lookup(id: session.id, lineageID: session.lineageID, in: bucket.sessions), at: bucket.at)
    }

    /// O(1) lookup for explicit stored session ids in one profile (e.g. a Bot's canonical chat,
    /// whose row key is `bot:<name>` rather than a stored session id).
    public func read(storedIDs: [String], profile: String) -> Snapshot? {
        let key = Self.bucketKey(profile)
        guard let bucket = buckets[key] else { return nil }
        var seen = Set<String>()
        var subagents = 0
        var processes = 0
        for id in storedIDs where !id.isEmpty && seen.insert(id).inserted {
            if let counts = bucket.sessions[id] {
                subagents += counts.subagents
                processes += counts.processes
            }
        }
        return Snapshot(counts: LiveWorkCounts(subagents: subagents, processes: processes), at: bucket.at)
    }

    /// O(1) counts for one session (`.zero` when its profile has no bucket or no live work).
    public func counts(for session: HermesSession, homeProfile: String = "default") -> LiveWorkCounts {
        read(for: session, homeProfile: homeProfile)?.counts ?? .zero
    }

    /// O(1) lookup by row key (`HermesSession.stableID`) against an indexed session map. Falls
    /// back to parsing `ProfileRowKey` when the row isn't in `sessionsByKey`.
    public func read(
        forKey key: String,
        sessionsByKey: [String: HermesSession],
        homeProfile: String = "default"
    ) -> Snapshot? {
        if let session = sessionsByKey[key] {
            return read(for: session, homeProfile: homeProfile)
        }
        let parsed = ProfileRowKey.parse(key)
        let profile = Self.bucketKey(Self.normalizedProfile(parsed.profile) ?? homeProfile)
        guard let bucket = buckets[profile] else { return nil }
        return Snapshot(counts: bucket.sessions[parsed.lineageID] ?? .zero, at: bucket.at)
    }

    /// O(1) counts by row key against an indexed session map.
    public func counts(
        forKey key: String,
        sessionsByKey: [String: HermesSession],
        homeProfile: String = "default"
    ) -> LiveWorkCounts {
        read(forKey: key, sessionsByKey: sessionsByKey, homeProfile: homeProfile)?.counts ?? .zero
    }

    // MARK: Merge (Desktop `rosterLiveIds` / `rosterSaysIdle`)

    /// Combines an attached conversation's event-fed counts with a profile bucket's roster read.
    ///
    /// - When an event source is newer than or equal to the roster read's send time (`at`), the
    ///   event source wins (work started or finished after the read was sent).
    /// - When an event source is older than `at`, the roster read wins (clearing stale event state
    ///   when the roster reports zero, or picking up work that started out of sight).
    /// - When there is no event source for a kind, the roster count applies directly.
    /// - When there is no roster bucket for the profile yet, the event source applies directly.
    public static func merge(
        eventSubagents: (count: Int, at: Date)?,
        eventProcesses: (count: Int, at: Date)? = nil,
        roster: Snapshot?
    ) -> LiveWorkCounts {
        let subagents = resolve(event: eventSubagents, rosterCount: roster?.counts.subagents, rosterAt: roster?.at)
        let processes = resolve(event: eventProcesses, rosterCount: roster?.counts.processes, rosterAt: roster?.at)
        return LiveWorkCounts(subagents: subagents, processes: processes)
    }

    /// Convenience merge when both counts share one event timestamp.
    public static func merge(event: EventState?, roster: Snapshot?) -> LiveWorkCounts {
        merge(
            eventSubagents: event.map { ($0.counts.subagents, $0.updatedAt) },
            eventProcesses: event.map { ($0.counts.processes, $0.updatedAt) },
            roster: roster
        )
    }

    private static func resolve(event: (count: Int, at: Date)?, rosterCount: Int?, rosterAt: Date?) -> Int {
        guard let event else { return max(0, rosterCount ?? 0) }
        guard let rosterAt, let rosterCount else { return max(0, event.count) }
        return event.at >= rosterAt ? max(0, event.count) : max(0, rosterCount)
    }

    private static func lookup(id: String, lineageID: String, in sessions: [String: LiveWorkCounts]) -> LiveWorkCounts {
        let current = sessions[id]
        guard lineageID != id else { return current ?? .zero }
        let root = sessions[lineageID]
        switch (current, root) {
        case (nil, nil): return .zero
        case (let a?, nil): return a
        case (nil, let b?): return b
        case (let a?, let b?):
            return LiveWorkCounts(subagents: a.subagents + b.subagents, processes: a.processes + b.processes)
        }
    }

    /// Trims a profile candidate and treats empty/whitespace strings as absent.
    public static func normalizedProfile(_ candidate: String?) -> String? {
        guard let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// Resolves the gateway's home profile name while rejecting blank strings.
    public static func resolveHomeProfile(
        configured: String?,
        firstHomeSessionProfile: String?,
        defaultRosterProfile: String?
    ) -> String {
        normalizedProfile(configured)
            ?? normalizedProfile(firstHomeSessionProfile)
            ?? normalizedProfile(defaultRosterProfile)
            ?? "default"
    }

    private static func bucketKey(_ profile: String) -> String {
        profile.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
