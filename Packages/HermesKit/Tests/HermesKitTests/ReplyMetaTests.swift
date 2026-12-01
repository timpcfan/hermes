import Foundation
import Testing
@testable import HermesKit

@Suite("Reply meta")
struct ReplyMetaTests {
    @Test func speedRoundsToWholeTokensPerSecond() {
        #expect(ReplyMeta(tps: 38.4, finishedAt: nil).tpsText == "38 t/s")
        #expect(ReplyMeta(tps: 38.5, finishedAt: nil).tpsText == "39 t/s")
    }

    @Test func speedUnderOneIsNoSpeed() {
        #expect(ReplyMeta(tps: 0.4, finishedAt: nil).tpsText == nil)
        #expect(ReplyMeta(tps: 0, finishedAt: nil).tpsText == nil)
    }

    @Test func speedThatIsNotFiniteIsNoSpeed() {
        #expect(ReplyMeta(tps: .nan, finishedAt: nil).tpsText == nil)
        #expect(ReplyMeta(tps: .infinity, finishedAt: nil).tpsText == nil)
    }

    @Test func timeNeedsAnEnd() {
        #expect(ReplyMeta(tps: nil, finishedAt: nil).timeText == nil)
        let end = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 14, minute: 32))!
        let meta = ReplyMeta(tps: nil, finishedAt: end, locale: Locale(identifier: "en_GB"))
        #expect(meta.timeText == "14:32")
    }

    @Test func emptyWhenNeitherShows() {
        #expect(ReplyMeta(tps: nil, finishedAt: nil).isEmpty)
        #expect(!ReplyMeta(tps: 38, finishedAt: nil).isEmpty)
        #expect(!ReplyMeta(tps: nil, finishedAt: .now).isEmpty)
    }
}
