import Foundation

/// What a finished reply shows at the end of its actions' row (`docs/chat.md` §1, 12): how fast it
/// was written and when it arrived. Both are optional: stored turns carry no speed, and a turn
/// whose end the app never saw has no time.
public struct ReplyMeta: Equatable, Sendable {
    /// "38 t/s"; `nil` when the speed is missing or under one token a second.
    public var tpsText: String?
    /// "14:32"; `nil` when the turn has no end time.
    public var timeText: String?

    public init(tps: Double?, finishedAt: Date?, locale: Locale = .current,
                calendar: Calendar = .current, now: Date = .now) {
        if let tps, tps.isFinite, tps >= 1 {
            tpsText = "\(Int(tps.rounded())) t/s"
        }
        timeText = finishedAt?.formatted(
            Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar))
    }

    /// Nothing to show: the row draws no receipt at all, never a placeholder.
    public var isEmpty: Bool { tpsText == nil && timeText == nil }
}
