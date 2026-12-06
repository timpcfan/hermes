import Foundation
import Testing
@testable import HermesKit

/// A Settle or Un-settle shows at once and settles in place (`docs/inbox.md` §5): a list read from
/// before the gateway has the change can't put the row back on either side.
@Suite("Settles on their way to the gateway")
struct PendingSettlesTests {
    private static func session(_ id: String, archived: Bool = false) -> HermesSession {
        var session = HermesSession(id: id)
        session.archived = archived
        return session
    }

    private static let gateway = [session("a"), session("b"), session("c")]

    // MARK: Main

    @Test func aListReadFromBeforeTheSettleDoesntBringTheRowBack() {
        var pending = PendingSettles()
        pending.begin(.settling, row: Self.session("b"))
        // The gateway answered this page before it had the archive: the row stays out.
        #expect(pending.main(Self.gateway).map(\.id) == ["a", "c"])
        #expect(pending.kept(Self.gateway).map(\.id) == ["a", "c"])
        // A page read after the gateway has it doesn't list it either.
        #expect(pending.main([Self.session("a"), Self.session("c")]).map(\.id) == ["a", "c"])
    }

    @Test func aListReadFromBeforeTheUnsettleDoesntTakeTheRowAway() {
        var pending = PendingSettles()
        pending.begin(.unsettling, row: Self.session("b", archived: true))
        // The gateway still has it archived, so the page leaves it out: Undo's row stays listed.
        #expect(pending.main([Self.session("a"), Self.session("c")]).map(\.id) == ["a", "c", "b"])
        // A page that already has it lists it once, as the gateway's own row.
        #expect(pending.main(Self.gateway).map(\.id) == ["a", "b", "c"])
    }

    @Test func aSettleOnItsWayIsUndoneByTheUnsettleThatFollowsIt() {
        var pending = PendingSettles()
        let settle = pending.begin(.settling, row: Self.session("b"))
        let undo = pending.begin(.unsettling, row: Self.session("b"))
        #expect(pending.direction(for: "b") == .unsettling)
        // The settle's answer lands after the Undo: the row stays where Undo put it.
        let stale = pending.settle(settle, for: "b")
        #expect(!stale)
        #expect(pending.isNewest(undo, for: "b"))
        #expect(pending.main(Self.gateway).map(\.id) == ["a", "b", "c"])
        let newest = pending.settle(undo, for: "b")
        #expect(newest)
        #expect(pending.isEmpty)
    }

    @Test func onlyTheNewestChangeSettlesAChat() {
        var pending = PendingSettles()
        let first = pending.begin(.settling, row: Self.session("b"))
        let second = pending.begin(.settling, row: Self.session("b"))
        let stale = pending.settle(first, for: "b")
        #expect(!stale)
        #expect(pending.direction(for: "b") == .settling)
        let newest = pending.settle(second, for: "b")
        #expect(newest)
        // Answered: the gateway's own page lists it again.
        #expect(pending.main(Self.gateway).map(\.id) == ["a", "b", "c"])
    }

    @Test func aRefusalPutsTheRowBackAsTheGatewayHasIt() {
        var pending = PendingSettles()
        let token = pending.begin(.settling, row: Self.session("b"))
        #expect(pending.main(Self.gateway).map(\.id) == ["a", "c"])
        let settled = pending.settle(token, for: "b")
        #expect(settled)
        #expect(pending.main(Self.gateway) == Self.gateway)
    }

    @Test func nothingOnItsWayReadsThePageAsItIs() {
        let pending = PendingSettles()
        #expect(pending.isEmpty)
        #expect(pending.main(Self.gateway) == Self.gateway)
        #expect(pending.kept(Self.gateway) == Self.gateway)
        #expect(pending.settlingRows.isEmpty)
        #expect(pending.direction(for: "b") == nil)
    }

    // MARK: Settled

    @Test func settlingRowsAreListedAsSettledInTheOrderTheyWereSettled() {
        var pending = PendingSettles()
        pending.begin(.settling, row: Self.session("b"))
        pending.begin(.settling, row: Self.session("c"))
        let rows = pending.settlingRows
        #expect(rows.map(\.id) == ["b", "c"])
        let archived = rows.map(\.archived)
        #expect(archived == [true, true])
    }

    @Test func aPageFromBeforeTheSettleCantTakeItOutOfTheCount() {
        var pending = PendingSettles()
        let token = pending.begin(.settling, row: Self.session("b"))
        // The device shows 6; the gateway's page, read before it had the archive, says 5.
        #expect(pending.count(5, shown: 6) == 6)
        // Read after it: 6 either way.
        #expect(pending.count(6, shown: 6) == 6)
        // Answered: the gateway's count stands.
        let settled = pending.settle(token, for: "b")
        #expect(settled)
        #expect(pending.count(5, shown: 6) == 5)
    }

    @Test func aPageFromBeforeTheUnsettleCantPutItBackInTheCount() {
        var pending = PendingSettles()
        let token = pending.begin(.unsettling, row: Self.session("b", archived: true))
        #expect(pending.count(5, shown: 4) == 4)
        #expect(pending.count(4, shown: 4) == 4)
        let settled = pending.settle(token, for: "b")
        #expect(settled)
        #expect(pending.count(5, shown: 4) == 5)
    }

    @Test func aCountThisDeviceNeverShowedIsThePagesOwn() {
        var pending = PendingSettles()
        pending.begin(.settling, row: Self.session("b"))
        #expect(pending.count(5, shown: nil) == 5)
    }
}
