import Foundation

/// Settle and Un-settle calls on their way to the gateway, laid over the two lists a chat moves
/// between (`docs/inbox.md` §5): a list read from before the gateway has the change can't put the
/// row back on either side, and a refusal puts it back as the gateway has it. Only the newest
/// change to a chat settles it: Settle, Undo and Settle again can land in either order.
public struct PendingSettles: Sendable {
    /// Which way the chat is going.
    public enum Direction: Sendable {
        /// Settle: out of Main, into Settled.
        case settling
        /// Un-settle, or a settle undone: out of Settled, into Main.
        case unsettling
    }

    /// One change, so `settle` can tell it from a newer one to the same chat.
    public struct Token: Hashable, Sendable {
        fileprivate let id = UUID()
    }

    private struct Entry: Sendable {
        var direction: Direction
        var row: HermesSession
        var token: Token
        /// When the change began, so rows kept on screen keep the order they were made in.
        var sequence: Int
    }

    private var entries: [String: Entry] = [:]
    private var sequence = 0

    public init() {}

    /// Starts a change to `row`'s chat, replacing any change still on its way to it.
    @discardableResult
    public mutating func begin(_ direction: Direction, row: HermesSession) -> Token {
        let token = Token()
        sequence += 1
        entries[row.stableID] = Entry(direction: direction, row: row, token: token, sequence: sequence)
        return token
    }

    /// Ends a change, answered or refused. Returns whether it was the newest change to its chat;
    /// an older one leaves the newer change showing.
    @discardableResult
    public mutating func settle(_ token: Token, for key: String) -> Bool {
        guard entries[key]?.token == token else { return false }
        entries[key] = nil
        return true
    }

    /// Whether `token` is still the newest change to the chat.
    public func isNewest(_ token: Token, for key: String) -> Bool {
        entries[key]?.token == token
    }

    /// Which way the chat is going while a change to it is on its way, if one is.
    public func direction(for key: String) -> Direction? {
        entries[key]?.direction
    }

    public var isEmpty: Bool { entries.isEmpty }

    /// The rows a list read brings, without the chats being settled: a read from before the
    /// gateway has the change can't put the row back in Main.
    public func kept(_ rows: [HermesSession]) -> [HermesSession] {
        guard !entries.isEmpty else { return rows }
        return rows.filter { entries[$0.stableID]?.direction != .settling }
    }

    /// Main's rows as the changes still on their way leave them: the chats being settled aren't
    /// listed, and the ones being un-settled stay listed while the gateway still has them
    /// archived. A row put back goes after the rest, as Undo puts it there.
    public func main(_ rows: [HermesSession]) -> [HermesSession] {
        guard !entries.isEmpty else { return rows }
        var shown = kept(rows)
        let listed = Set(shown.map(\.stableID))
        let putBack = entries.values
            .filter { $0.direction == .unsettling && !listed.contains($0.row.stableID) }
            .sorted { $0.sequence < $1.sequence }
            .map(\.row)
        shown += putBack
        return shown
    }

    /// The chats being settled as Settled lists them, in the order they were settled: a page that
    /// doesn't have one yet can't take it out of the region.
    public var settlingRows: [HermesSession] {
        entries.values
            .filter { $0.direction == .settling }
            .sorted { $0.sequence < $1.sequence }
            .map { entry in
                var row = entry.row
                row.archived = true
                return row
            }
    }

    /// The count a page says, laid over the changes still on their way: a page from before a
    /// settle can't take it out of the count, and one from before an un-settle can't put it back.
    /// `shown` is the count this device is already showing.
    public func count(_ pageCount: Int, shown: Int?) -> Int {
        guard let shown, !entries.isEmpty else { return pageCount }
        var count = pageCount
        if entries.values.contains(where: { $0.direction == .settling }) { count = max(count, shown) }
        if entries.values.contains(where: { $0.direction == .unsettling }) { count = min(count, shown) }
        return count
    }
}
