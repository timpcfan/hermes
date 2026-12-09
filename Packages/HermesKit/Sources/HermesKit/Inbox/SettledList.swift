import Foundation

/// One page of the settled chats as Hermes answered it: only rows that say they're archived, and
/// the count of all of them (`BackendClient.archivedSessions`).
public struct SettledPage: Equatable, Sendable {
    public var sessions: [HermesSession]
    public var total: Int

    public init(sessions: [HermesSession], total: Int) {
        self.sessions = sessions
        self.total = total
    }

    init(dashboard page: DashboardSessionPage) {
        // A back-filled pin from the other side of the filter is not settled.
        let archived = page.sessions.filter(\.archived)
        self.init(sessions: archived, total: page.total ?? archived.count)
    }

    public init(profiles page: ProfileSessionsPage, limit: Int, offset: Int) {
        // As with the dashboard's own list: a back-filled pin is not settled.
        let archived = page.sessions.filter(\.archived)
        let total = page.total ?? (page.hasMore(offset: offset, limit: limit) ? offset + archived.count + 1 : offset + archived.count)
        self.init(sessions: archived, total: total)
    }
}

/// The inbox's Settled region (`docs/inbox.md` §2a): Hermes' archived chats, most recently active
/// first, loaded only while the region is open, ten first and then 25 at a time. A load carries
/// the generation it started in; a page from before a reset is dropped, so a refresh and a page
/// that was on its way can't interleave.
public struct SettledList: Equatable, Sendable {
    /// The first page when the region opens.
    public static let firstPage = 10
    /// Each "Show 25 more".
    public static let morePage = 25

    public private(set) var rows: [HermesSession] = []
    /// How many settled chats Hermes has; nil until it has said.
    public private(set) var total: Int?
    /// Where the next page starts, in Hermes' order.
    public private(set) var nextOffset = 0
    public private(set) var generation = 0

    public init() {}

    /// More settled chats than are loaded.
    public var hasMore: Bool {
        guard let total else { return false }
        return nextOffset < total
    }

    /// Starts over (the region closed, or the list moved): the next page is the first, and pages
    /// on their way are dropped. Returns the generation new loads carry.
    @discardableResult
    public mutating func reset() -> Int {
        generation += 1
        rows = []
        nextOffset = 0
        return generation
    }

    /// Starts over for a different profile: drops cached rows, offset, and total so the previous
    /// profile's count and rows never flash while the new profile loads.
    @discardableResult
    public mutating func resetForProfileChange() -> Int {
        generation += 1
        rows = []
        nextOffset = 0
        total = nil
        return generation
    }

    /// Starts a reload while the region stays open (the list moved): pages on their way are
    /// dropped, but the rows already shown stay until the new first page replaces them, so the
    /// region never blanks out while a refresh is in flight. Returns the generation new loads
    /// carry. `reset` is for folding, where nothing is shown anyway.
    @discardableResult
    public mutating func restart() -> Int {
        generation += 1
        return generation
    }

    /// The count alone (a `limit=1` read while the region is folded).
    public mutating func noteTotal(_ total: Int) {
        self.total = total
    }

    /// The count a page says once the changes still on their way are laid over it
    /// (`PendingSettles`): a page read before the gateway has a settle can't take it out of the
    /// count, and one read before an un-settle can't put it back.
    public func counted(_ pageTotal: Int, pending: PendingSettles) -> Int {
        pending.count(pageTotal, shown: total)
    }

    /// The first page again after `restart`: it replaces the rows rather than appending, in
    /// Hermes' order. Returns false when it's from an older generation. A page read before the
    /// gateway has a change still on its way leaves it out of the rows it replaces.
    @discardableResult
    public mutating func replace(_ page: SettledPage, limit: Int, generation: Int,
                                 pending: PendingSettles = PendingSettles()) -> Bool {
        guard generation == self.generation else { return false }
        guard !pending.isEmpty else {
            rows = page.sessions
            total = page.total
            nextOffset = limit
            return true
        }
        // The chats being un-settled stay out, and the ones settled here that the page doesn't
        // have yet stay on top, counted as this device already counts them.
        var next = page.sessions.filter { pending.direction(for: $0.stableID) != .unsettling }
        let listed = Set(next.map(\.stableID))
        next.insert(contentsOf: pending.settlingRows.filter { !listed.contains($0.stableID) }, at: 0)
        rows = next
        total = pending.count(page.total, shown: total)
        nextOffset = limit
        return true
    }

    /// A page asked for at `offset` with `limit`, in `generation`. Returns false when it's from an
    /// older generation or no longer where the list ends, and changes nothing then.
    @discardableResult
    public mutating func apply(_ page: SettledPage, offset: Int, limit: Int, generation: Int,
                               pending: PendingSettles = PendingSettles()) -> Bool {
        guard generation == self.generation, offset == nextOffset else { return false }
        var seen = Set(rows.map(\.stableID))
        // A first page read while a settle is on its way (`reset` dropped the rows): the chat is
        // listed before the page's own rows, as settling here lists it.
        let settling = pending.settlingRows.filter { !seen.contains($0.stableID) }
        rows.insert(contentsOf: settling, at: 0)
        seen.formUnion(settling.map(\.stableID))
        for session in page.sessions where !seen.contains(session.stableID) {
            // A chat being un-settled isn't listed, whatever the gateway still says about it.
            guard pending.direction(for: session.stableID) != .unsettling else { continue }
            seen.insert(session.stableID)
            rows.append(session)
        }
        total = pending.count(page.total, shown: total)
        nextOffset = offset + limit
        return true
    }

    /// Settled here: at the top at once, counted, and the offsets past it shift by one. A row
    /// already listed stays counted once.
    public mutating func settledHere(_ session: HermesSession) {
        var row = session
        row.archived = true
        let listed = rows.contains { $0.stableID == session.stableID }
        rows.removeAll { $0.stableID == session.stableID }
        rows.insert(row, at: 0)
        guard !listed else { return }
        total = (total ?? 0) + 1
        nextOffset += 1
    }

    /// Un-settled here (or its settle undone): gone from the region and the count.
    public mutating func unsettledHere(_ key: String) {
        let before = rows.count
        rows.removeAll { $0.stableID == key }
        if rows.count < before { nextOffset = max(0, nextOffset - 1) }
        if let total { self.total = max(0, total - 1) }
    }

    public func session(forKey key: String) -> HermesSession? {
        rows.first { $0.stableID == key || $0.id == key }
    }

    /// Replaces a loaded settled row in place (e.g. after a rename), preserving metadata that a
    /// partial edit receipt does not carry.
    public mutating func update(_ updated: HermesSession) {
        guard let index = rows.firstIndex(where: { $0.stableID == updated.stableID }) else { return }
        rows[index] = Self.merged(existing: rows[index], updated: updated)
    }

    /// Merges an updated session over an existing row while preserving list-only fields.
    public static func merged(existing: HermesSession, updated: HermesSession) -> HermesSession {
        var merged = updated
        merged.lastActive = existing.lastActive
        merged.preview = existing.preview
        merged.lineageRootID = existing.lineageRootID
        merged.profile = updated.profile ?? existing.profile
        merged.keyProfile = updated.keyProfile ?? existing.keyProfile
        merged.gitRepoRoot = updated.gitRepoRoot ?? existing.gitRepoRoot
        merged.isDefaultProfile = updated.isDefaultProfile ?? existing.isDefaultProfile
        return merged
    }
}
