import Foundation

/// Top-right corner badge (at most one shown, strict priority):
/// needsYou > failed > unread(count) > mutedUnread(count) > none.
public enum ProfileCornerBadge: Equatable, Sendable {
    case none
    case mutedUnread(Int)   // gray numeric pill (e.g. "2", capped "99+")
    case unread(Int)        // green numeric pill (NO checkmark, pure digits e.g. "1", "3", "99+")
    case failed             // red "×" circle
    case needsYou           // orange "!" circle + soft pulse halo
}

/// Bottom-right corner running indicator (OpenBot-style bouncing 3 colored dots).
/// Completely orthogonal to top-right `ProfileCornerBadge` — both can show simultaneously!
public enum ProfileWorkIndicator: Equatable, Sendable {
    case idle
    case backgroundOnly     // only subagent/process liveWork running (slower, quieter 3 dots)
    case working            // at least one main turn actively running (lively bouncing 3 dots)
}

/// Lightweight per-session signal fed into `ProfileAvatarState.compute(...)`.
public struct ProfileSessionSignal: Equatable, Sendable {
    public var isUnread: Bool
    public var isMuted: Bool
    public var isNeedsYou: Bool
    public var isFailedUnread: Bool
    public var isWorking: Bool
    public var hasLiveWork: Bool

    public init(isUnread: Bool = false, isMuted: Bool = false, isNeedsYou: Bool = false,
                isFailedUnread: Bool = false, isWorking: Bool = false, hasLiveWork: Bool = false) {
        self.isUnread = isUnread
        self.isMuted = isMuted
        self.isNeedsYou = isNeedsYou
        self.isFailedUnread = isFailedUnread
        self.isWorking = isWorking
        self.hasLiveWork = hasLiveWork
    }
}

/// Dual-corner status summary for one profile avatar in the rail or iPhone profile strip.
public struct ProfileAvatarState: Equatable, Sendable {
    public var profile: String
    public var corner: ProfileCornerBadge
    public var work: ProfileWorkIndicator
    public var isOffline: Bool

    public init(profile: String, corner: ProfileCornerBadge = .none,
                work: ProfileWorkIndicator = .idle, isOffline: Bool = false) {
        self.profile = profile
        self.corner = corner
        self.work = work
        self.isOffline = isOffline
    }

    /// Display text for numeric corner badges ("1"..."99", "99+"), nil for non-numeric/none.
    public var unreadText: String? {
        switch corner {
        case .unread(let count), .mutedUnread(let count):
            count > 0 ? UnreadCounter.label(count) : nil
        case .none, .failed, .needsYou:
            nil
        }
    }

    /// Aggregate a profile's sessions + optional bot chat unread state into `ProfileAvatarState`.
    /// Input row summaries are lightweight value structs so tests & App both call one pure function.
    public static func compute(
        profile: String,
        rows: [ProfileSessionSignal],
        botChatUnreadCount: Int = 0,
        botChatNeedsYou: Bool = false,
        botChatWorking: Bool = false,
        isOffline: Bool = false
    ) -> ProfileAvatarState {
        var hasNeedsYou = botChatNeedsYou
        var hasFailed = false
        var unmutedUnread = max(0, botChatUnreadCount)
        var mutedUnread = 0
        var hasWorking = botChatWorking
        var hasBackgroundWork = false

        for row in rows {
            if row.isNeedsYou { hasNeedsYou = true }
            if row.isFailedUnread { hasFailed = true }
            if row.isUnread {
                if row.isMuted {
                    mutedUnread += 1
                } else {
                    unmutedUnread += 1
                }
            }
            if row.isWorking { hasWorking = true }
            if row.hasLiveWork { hasBackgroundWork = true }
        }

        let corner: ProfileCornerBadge
        if hasNeedsYou {
            corner = .needsYou
        } else if hasFailed {
            corner = .failed
        } else if unmutedUnread > 0 {
            corner = .unread(unmutedUnread)
        } else if mutedUnread > 0 {
            corner = .mutedUnread(mutedUnread)
        } else {
            corner = .none
        }

        let work: ProfileWorkIndicator
        if hasWorking {
            work = .working
        } else if hasBackgroundWork {
            work = .backgroundOnly
        } else {
            work = .idle
        }

        return ProfileAvatarState(profile: profile, corner: corner, work: work, isOffline: isOffline)
    }
}
