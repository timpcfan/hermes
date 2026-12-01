import Foundation

/// One chat set aside in the inbox (`docs/inbox.md` §2a Snoozed), as the gateway's
/// `hermes-snooze` plugin keeps it. The key is the chat's `stableID` (profile and lineage, so a
/// compressed chat keeps its record); `sessionID` is the stored id to archive and open today.
public struct SnoozedEntry: Codable, Equatable, Identifiable, Sendable {
    public var stableID: String
    /// The chat's stored id today: a compression rotates it, and `latest-descendant` finds the new
    /// one (`docs/inbox.md` §2a Snoozed).
    public var sessionID: String
    /// The profile the plugin was asked for ("default" for the gateway's own).
    public var profile: String
    /// When it was set aside, by the plugin's clock.
    public var since: Date
    /// When it comes back; nil means it stays aside until the person brings it back.
    public var until: Date?
    /// The plugin's last write, for reconciliation's grace (`SnoozedList.reconcileGrace`).
    public var updatedAt: Date

    public var id: String { stableID }

    public init(stableID: String, sessionID: String, profile: String, since: Date,
                until: Date? = nil, updatedAt: Date) {
        self.stableID = stableID
        self.sessionID = sessionID
        self.profile = profile
        self.since = since
        self.until = until
        self.updatedAt = updatedAt
    }

    /// Whether its time has come on the plugin's clock.
    public func isDue(at serverTime: Date) -> Bool {
        guard let until else { return false }
        return until <= serverTime
    }

    private enum Keys: String, CodingKey {
        case stableID = "stable_id"
        case sessionID = "session_id"
        case profile
        case since
        case until
        case updatedAt = "updated_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        stableID = try c.decode(String.self, forKey: .stableID)
        sessionID = try c.decode(String.self, forKey: .sessionID)
        profile = (try? c.decodeIfPresent(String.self, forKey: .profile)) ?? ""
        let since = (try? c.decodeIfPresent(Double.self, forKey: .since)) ?? 0
        self.since = Date(timeIntervalSince1970: since)
        let until = try? c.decodeIfPresent(Double.self, forKey: .until)
        self.until = until.map { Date(timeIntervalSince1970: $0) }
        let updated = (try? c.decodeIfPresent(Double.self, forKey: .updatedAt)) ?? since
        updatedAt = Date(timeIntervalSince1970: updated)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(stableID, forKey: .stableID)
        try c.encode(sessionID, forKey: .sessionID)
        try c.encode(profile, forKey: .profile)
        try c.encode(since.timeIntervalSince1970, forKey: .since)
        if let until {
            try c.encode(until.timeIntervalSince1970, forKey: .until)
        } else {
            try c.encodeNil(forKey: .until)
        }
        try c.encode(updatedAt.timeIntervalSince1970, forKey: .updatedAt)
    }
}

/// `GET /api/plugins/hermes-snooze/list?profile=` (`docs/notifications.md` has the plugin's other
/// side): the plugin's version, its clock, and every chat set aside in that profile.
public struct SnoozedPage: Decodable, Equatable, Sendable {
    public var schemaVersion: Int
    public var serverTime: Date
    public var entries: [SnoozedEntry]

    public init(schemaVersion: Int, serverTime: Date, entries: [SnoozedEntry]) {
        self.schemaVersion = schemaVersion
        self.serverTime = serverTime
        self.entries = entries
    }

    /// The version this app understands. Any other is a plugin it doesn't know: the region stays
    /// away and the menu grey until it's upgraded (`docs/inbox.md` §2a Snoozed).
    public static let supportedSchemaVersion = 1

    private enum Keys: String, CodingKey {
        case schemaVersion = "schema_version"
        case serverTime = "server_time"
        case entries
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        schemaVersion = (try? c.decodeIfPresent(Int.self, forKey: .schemaVersion)) ?? 0
        let seconds = (try? c.decodeIfPresent(Double.self, forKey: .serverTime)) ?? 0
        serverTime = Date(timeIntervalSince1970: seconds)
        let rows = (try? c.decode([LossyElement<SnoozedEntry>].self, forKey: .entries)) ?? []
        entries = rows.compactMap(\.value)
    }

    public var isSupported: Bool { schemaVersion == Self.supportedSchemaVersion }
}

/// What one profile's snooze plugin is doing (`docs/inbox.md` §2a Snoozed, degradation): a plugin
/// that isn't installed hides the region and greys the menu for that profile; a gateway that
/// can't be reached keeps the snapshot on screen, read-only.
public enum SnoozeAvailability: Equatable, Sendable {
    case unknown
    /// `/list` answered with a schema this app knows.
    case ready
    /// 404 (not installed) or a schema this app doesn't know: no region, no Snooze.
    case missing
    /// 5xx, a timeout, signed out: the snapshot draws the region; writes wait.
    case offline

    public static func classify(_ error: any Error) -> SnoozeAvailability {
        guard let failure = error as? BackendClient.Failure else { return .offline }
        if case .http(404, _) = failure { return .missing }
        return .offline
    }

    /// The region can show (its rows may still be empty).
    public var showsRegion: Bool { self == .ready || self == .offline }
    /// Snooze, Un-snooze and a new countdown can be written.
    public var allowsWrites: Bool { self == .ready }
}

/// `POST /api/plugins/hermes-snooze/snooze`'s answer: the record the plugin wrote.
struct SnoozeEnvelope: Decodable {
    var ok: Bool
    var entry: SnoozedEntry?
}

/// `POST /api/plugins/hermes-snooze/unsnooze`'s 200 answer.
struct UnsnoozeEnvelope: Decodable {
    var ok: Bool
    var deleted: Bool?
}

/// Every profile's snoozed records as one set, kept from the plugin's lists
/// (`docs/inbox.md` §2a Snoozed). Only a successful `/list` replaces a profile's records: offline,
/// the last list stands (and the snapshot on disk draws it), so a busy Mac never empties the
/// region.
public struct SnoozedList: Equatable, Sendable {
    /// How old a record must be before reconciliation trusts a chat's `archived == false`
    /// (`docs/inbox.md` §2a Snoozed): an archive still on its way, from this device or another,
    /// must land before the record is called an orphan.
    public static let reconcileGrace: TimeInterval = 30

    public private(set) var entries: [String: SnoozedEntry]
    /// The plugin's clock in the last list read, and when this device read it: the offset from
    /// this device's clock, so a wrong phone clock never expires a chat early
    /// (`SnoozedList.serverNow`).
    public private(set) var serverTime: Date?
    public private(set) var receivedAt: Date?

    public init(entries: [SnoozedEntry] = [], serverTime: Date? = nil, receivedAt: Date? = nil) {
        self.entries = Dictionary(entries.map { ($0.stableID, $0) }, uniquingKeysWith: { first, _ in first })
        self.serverTime = serverTime
        self.receivedAt = receivedAt
    }

    public var keys: Set<String> { Set(entries.keys) }
    public var isEmpty: Bool { entries.isEmpty }

    public func entry(forKey key: String) -> SnoozedEntry? { entries[key] }

    public func entry(forSessionID id: String) -> SnoozedEntry? {
        entries.values.first { $0.sessionID == id }
    }

    public func entries(of profile: String) -> [SnoozedEntry] {
        entries.values.filter { $0.profile == profile }
    }

    /// This device's clock against the plugin's, from the last successful list. The plugin's times
    /// are what `until` and `updated_at` mean, so every comparison goes through this.
    public func clockOffset(at now: Date = .now) -> TimeInterval {
        guard let serverTime, let receivedAt else { return 0 }
        return serverTime.timeIntervalSince(receivedAt)
    }

    public func serverNow(at now: Date = .now) -> Date {
        now.addingTimeInterval(clockOffset(at: now))
    }

    /// A fresh list for one profile replaces every record it had: a chat un-snoozed on another
    /// device is gone from this one too. Other profiles' records stay.
    public mutating func merge(_ page: SnoozedPage, profile: String, receivedAt: Date = .now) {
        for key in entries.values.filter({ $0.profile == profile }).map(\.stableID) {
            entries[key] = nil
        }
        for var entry in page.entries {
            entry.profile = profile
            entries[entry.stableID] = entry
        }
        serverTime = page.serverTime
        self.receivedAt = receivedAt
    }

    /// A write's own answer, before the next list: the plugin's entry says what it now is.
    public mutating func put(_ entry: SnoozedEntry) {
        entries[entry.stableID] = entry
    }

    public mutating func remove(_ stableID: String) {
        entries[stableID] = nil
    }

    /// The plugin there is gone (its route answers 404, or it is a version this app doesn't know):
    /// its records must not linger. Its snapshot goes with them (the caller removes the file).
    public mutating func removeAll(profile: String) {
        for key in entries.values.filter({ $0.profile == profile }).map(\.stableID) {
            entries[key] = nil
        }
    }

    /// The chats whose time has come on the plugin's clock, soonest first.
    public func due(at serverTime: Date) -> [SnoozedEntry] {
        entries.values
            .filter { $0.isDue(at: serverTime) }
            .sorted { lhs, rhs in
                let left = lhs.until ?? .distantPast
                let right = rhs.until ?? .distantPast
                return left != right ? left < right : lhs.stableID < rhs.stableID
            }
    }

    /// The next moment a chat comes back, for the foreground's one timer. Nil when every record
    /// stays until the person brings it back.
    public func nextDeadline(after serverTime: Date) -> Date? {
        entries.values.compactMap(\.until).filter { $0 > serverTime }.min()
    }

    /// Records whose chat the gateway says is not archived any more, and that are past the grace:
    /// someone un-archived it elsewhere (Desktop, another device, a script), so the record is an
    /// orphan. A chat this device is still writing (`inFlight`) is never one.
    public func orphans(archived: [String: Bool], inFlight: Set<String> = [],
                        at serverTime: Date, grace: TimeInterval = Self.reconcileGrace) -> [SnoozedEntry] {
        entries.values.filter { entry in
            guard !inFlight.contains(entry.stableID) else { return false }
            guard archived[entry.stableID] == false else { return false }
            return serverTime.timeIntervalSince(entry.updatedAt) > grace
        }
    }

    /// Snoozed rows in the region's order (`docs/inbox.md` §2a Snoozed): a chat with a time first,
    /// soonest on top; then the ones that stay, most recently set aside first. Ties keep the order
    /// they came in.
    public static func ordered<Row>(_ rows: [Row], key: (Row) -> String,
                                    entries: [String: SnoozedEntry]) -> [Row] {
        rows.indices.sorted { first, second in
            let left = entries[key(rows[first])]
            let right = entries[key(rows[second])]
            switch (left?.until, right?.until) {
            case let (leftUntil?, rightUntil?):
                if leftUntil != rightUntil { return leftUntil < rightUntil }
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                let leftSince = left?.since ?? .distantPast
                let rightSince = right?.since ?? .distantPast
                if leftSince != rightSince { return leftSince > rightSince }
            }
            return first < second
        }.map { rows[$0] }
    }
}

/// What a Snoozed row says at its end (`docs/inbox.md` §2a Snoozed): "2h", "3d", "Tomorrow",
/// "Indefinitely".
public enum SnoozeTimeText {
    public static func short(until: Date?, now: Date) -> String {
        guard let until else { return String(localized: "Indefinitely") }
        let seconds = until.timeIntervalSince(now)
        guard seconds > 0 else { return String(localized: "now") }
        // Round up once, in minutes, and count hours and days from that: a length set a moment ago
        // is a second or two short by the time the row draws, and "60m" should read "1h".
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        if minutes < 60 { return "\(minutes)m" }
        if minutes < 1440 { return "\(Int((Double(minutes) / 60).rounded(.up)))h" }
        if minutes < 7 * 1440 { return "\(Int((Double(minutes) / 1440).rounded(.up)))d" }
        return until.formatted(.dateTime.month(.abbreviated).day())
    }
}

/// The menu's snooze lengths (`docs/inbox.md` §5 Snooze). "Tonight" is offered only before 19:30
/// local: after that it would come back within minutes, so the menu leaves it out rather than
/// quietly moving it to tomorrow.
public enum SnoozeDuration: String, CaseIterable, Identifiable, Sendable {
    case hour
    case tonight
    case tomorrow
    case threeDays
    case week
    case always

    public var id: String { rawValue }

    /// Local 19:30, after which "Tonight" is no longer offered.
    private static let tonightCutoffHour = 19
    private static let tonightCutoffMinute = 30
    /// "Tonight" itself: 20:00 local.
    private static let tonightHour = 20

    public static func offered(now: Date, calendar: Calendar = .current) -> [SnoozeDuration] {
        allCases.filter { duration in
            duration != .tonight || tonightIsOffered(now: now, calendar: calendar)
        }
    }

    public static func tonightIsOffered(now: Date, calendar: Calendar = .current) -> Bool {
        guard let cutoff = calendar.date(bySettingHour: tonightCutoffHour, minute: tonightCutoffMinute,
                                         second: 0, of: now) else { return false }
        return now < cutoff
    }

    /// The moment the chat comes back, or nil for "Indefinitely".
    public func until(from now: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case .hour:
            return now.addingTimeInterval(3600)
        case .tonight:
            return calendar.date(bySettingHour: Self.tonightHour, minute: 0, second: 0, of: now)
        case .tomorrow:
            guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) else {
                return now.addingTimeInterval(86_400)
            }
            return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow)
        case .threeDays:
            return now.addingTimeInterval(3 * 86_400)
        case .week:
            return now.addingTimeInterval(7 * 86_400)
        case .always:
            return nil
        }
    }

    /// A custom time must be far enough out to be a snooze, not a slower way to close the menu.
    public static func isCustomValid(_ until: Date, now: Date) -> Bool {
        until > now.addingTimeInterval(60)
    }
}

/// The Snoozed region as this device last saw it, written to Application Support so a cold launch
/// with the gateway asleep still shows its rows (`docs/inbox.md` §2a Snoozed). One file per gateway
/// and profile.
public struct SnoozedSnapshot: Codable, Equatable, Sendable {
    public var savedAt: Date
    public var serverTime: Date?
    public var entries: [SnoozedEntry]
    /// The rows the entries pointed at when the snapshot was written: the region draws these
    /// while hydration can't reach the gateway.
    public var sessions: [HermesSession]

    public init(savedAt: Date = .now, serverTime: Date? = nil, entries: [SnoozedEntry],
                sessions: [HermesSession]) {
        self.savedAt = savedAt
        self.serverTime = serverTime
        self.entries = entries
        self.sessions = sessions
    }
}

/// Reads and writes `SnoozedSnapshot`s. The directory is passed in so tests use a temporary one;
/// the app passes `HermesStorage.applicationSupport/Snoozed`.
public enum SnoozedSnapshotStore {
    public static func file(gateway: UUID, profile: String, in directory: URL) -> URL {
        let safe = profile.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        return directory.appending(path: "\(gateway.uuidString)-\(safe).json")
    }

    public static func load(gateway: UUID, profile: String, in directory: URL) -> SnoozedSnapshot? {
        guard let data = try? Data(contentsOf: file(gateway: gateway, profile: profile, in: directory)) else {
            return nil
        }
        return try? JSONDecoder().decode(SnoozedSnapshot.self, from: data)
    }

    public static func save(_ snapshot: SnoozedSnapshot, gateway: UUID, profile: String, in directory: URL) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file(gateway: gateway, profile: profile, in: directory), options: .atomic)
    }

    public static func remove(gateway: UUID, profile: String, in directory: URL) {
        try? FileManager.default.removeItem(at: file(gateway: gateway, profile: profile, in: directory))
    }

    public static func removeAll(gateway: UUID, in directory: URL) {
        let prefix = gateway.uuidString + "-"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false)) else {
            return
        }
        for name in names where name.hasPrefix(prefix) && name.hasSuffix(".json") {
            try? FileManager.default.removeItem(at: directory.appending(path: name))
        }
    }
}
