import Foundation
import Testing
@testable import HermesKit

@Suite("Transcript separators")
struct TranscriptSeparatorsTests {
    /// A fixed calendar and time zone, so the machine's own never changes what a test sees.
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func day(_ offset: Int, _ hour: Int, _ minute: Int = 0, from now: Date) -> Date {
        let start = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
        return start.addingTimeInterval(TimeInterval(hour * 3600 + minute * 60))
    }

    private func user(_ id: String, at date: Date?) -> TranscriptItem {
        .user(UserEntry(id: id, text: "hi", timestamp: date))
    }

    private func notice(_ id: String) -> TranscriptItem {
        .notice(Notice(id: id, kind: "info", text: "note"))
    }

    @Test func aDayLineAtEachDayBoundary() {
        let now = Date()
        let rows = [
            user("a", at: day(-2, 9, from: now)),
            user("b", at: day(-1, 10, from: now)),
            user("c", at: day(0, 11, from: now)),
        ]
        let marks = TranscriptSeparators.marks(in: rows, from: 1, datesOpening: false, calendar: calendar)
        #expect(marks.count == 2)
        #expect(marks["a"] == nil)
        #expect(marks["b"] == .day(day(-1, 10, from: now)))
        #expect(marks["c"] == .day(day(0, 11, from: now)))
    }

    @Test func anHourApartOnTheSameDaySaysTheTime() {
        let now = Date()
        let early = day(0, 9, from: now)
        let later = day(0, 11, from: now)
        let soon = day(0, 11, 30, from: now)
        let rows = [user("a", at: early), user("b", at: later), user("c", at: soon)]
        let marks = TranscriptSeparators.marks(in: rows, datesOpening: false, calendar: calendar)
        #expect(marks["a"] == nil)
        #expect(marks["b"] == .gap(later))
        #expect(marks["c"] == nil)
    }

    @Test func aChatOpenedWithItsHistoryDatesTodaysFirstMessage() {
        let now = Date()
        let first = day(0, 9, from: now)
        let rows = [user("a", at: first)]
        #expect(TranscriptSeparators.marks(in: rows, datesOpening: true, calendar: calendar)["a"] == .day(first))
        #expect(TranscriptSeparators.marks(in: rows, datesOpening: false, calendar: calendar).isEmpty)
    }

    @Test func noticesCarryNoLine() {
        let now = Date()
        let rows = [
            user("a", at: day(0, 9, from: now)),
            notice("n"),
            user("b", at: day(0, 9, 30, from: now)),
        ]
        #expect(TranscriptSeparators.marks(in: rows, datesOpening: false, calendar: calendar).isEmpty)
    }

    @Test func aNoticeDoesNotBreakADayBoundary() {
        let now = Date()
        let rows = [
            user("a", at: day(-1, 23, from: now)),
            notice("n"),
            user("b", at: day(0, 9, from: now)),
        ]
        let marks = TranscriptSeparators.marks(in: rows, from: 1, datesOpening: false, calendar: calendar)
        #expect(marks == ["b": .day(day(0, 9, from: now))])
    }

    @Test func aReplyDatesFromItsStart() {
        let now = Date()
        let start = day(0, 9, from: now)
        let rows: [TranscriptItem] = [
            user("a", at: start),
            .assistant(AssistantTurn(id: "t", startedAt: start)),
            user("b", at: start.addingTimeInterval(2 * 3600)),
        ]
        let marks = TranscriptSeparators.marks(in: rows, datesOpening: false, calendar: calendar)
        #expect(marks == ["b": .gap(start.addingTimeInterval(2 * 3600))])
    }
}
