import Foundation

/// Whether the session saying it's idle (`session.info` with `running: false`) ends the turn on
/// screen. Hermes says it whenever it sends the session's info, and it says it before the turn
/// runs in two places: while it builds a chat's agent (`tui_gateway` `_announce_built_agent`; the
/// turn is only marked running once taken), and right after it admits a prompt — the session
/// authority answers `prompt.submit` with a `queued` receipt and starts the turn after it
/// (`gateway/session_authority.py` `_submit`, `_schedule_admitted`, `_publish_pending`), so the
/// chat reads idle with the message pending for however long the agent takes to start. Ending the
/// turn on either notice emptied it: the thinking went, nothing came in its place, the turn's
/// first events were dropped while it ended, and the chat left Working until they came.
///
/// So a prompt sent from here counts as taken only once Hermes shows its turn: `take()`, from an
/// event of the turn or from an answer that says the turn started (`SubmitAnswer.startedItsTurn`,
/// never an admission receipt alone). An idle notice before that is a pre-start report, not an end
/// — for `preTurnGrace` after the send, so a turn that never comes still ends. Hermes Desktop
/// bounds the same wait with `PRE_TURN_LIVE_SETTLE_GRACE_MS` (15 s).
public struct TurnSettleGate: Sendable, Equatable {
    /// A prompt went out, or a turn is under way here.
    public private(set) var sent = false
    /// Hermes has the turn: an event of it came, or its answer said the turn started.
    public private(set) var taken = false
    /// When the prompt went out: an idle notice before the turn was taken settles only past
    /// `preTurnGrace`.
    public private(set) var sentAt: Date?

    /// How long a sent prompt may stay untaken before an idle notice settles it anyway: a turn
    /// that never comes must not hold the chat, as Hermes Desktop bounds the wait.
    public static let preTurnGrace: TimeInterval = 15

    public init() {}

    /// A prompt is going out: not taken until Hermes says so.
    public mutating func send(now: Date = .now) {
        sent = true
        taken = false
        sentAt = now
    }

    /// Hermes answered that the turn started, or an event of the turn came (a turn started
    /// elsewhere too).
    public mutating func take() {
        sent = true
        taken = true
    }

    /// The idle notice ends the turn.
    public func settles(at now: Date = .now) -> Bool {
        guard sent else { return false }
        if taken { return true }
        guard let sentAt else { return true }
        return now.timeIntervalSince(sentAt) >= Self.preTurnGrace
    }
}
