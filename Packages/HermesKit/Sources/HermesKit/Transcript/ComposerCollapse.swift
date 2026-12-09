import Foundation

/// When the iPhone chat composer folds away into two round buttons (`docs/chat.md` §4,
/// `docs/composer.md` §5) and how the transcript normalizes its distance from the bottom so
/// collapsing or expanding never flips `isFollowing` or yanks the scroll view.
public enum ComposerCollapse {
    /// Distance from the bottom (in expanded-composer coordinates) at or below which the reader is
    /// at the end. Matches `TranscriptView`'s `atEnd` threshold so following and collapsing share
    /// one rule.
    public static let expandThreshold: Double = 72

    /// How close to the bottom the reader must come for the folded bar to return, measured on the
    /// uncompensated distance.
    ///
    /// Below `expandThreshold` so the bar is already back before `atEnd` flips, and `rawDistance`
    /// does not jump when the bar returns (the inset compensation only applies while collapsed),
    /// so `uncollapseDistance <= collapseThreshold` always holds and the two states cannot meet.
    public static let uncollapseDistance: Double = 64

    /// Extra margin above the expected inset drop before collapsing, so collapsing never shrinks
    /// `UIScrollView`'s maximum offset past the current position and pushes content down.
    public static let hysteresisMargin: Double = 16

    /// Minimum time after an interactive drag starts before folding the bar, so a quick tap on a
    /// link or button never flickers the composer away.
    public static let debounceMilliseconds: Int = 120

    /// Minimum vertical movement (points) to treat a drag shorter than `debounceMilliseconds` as
    /// a real scroll rather than a touch jitter.
    public static let minimumScrollDisplacement: Double = 4

    /// Everything the collapse decision reads.
    public struct State: Equatable, Sendable {
        public var isCollapsed: Bool
        public var isPhoneCompact: Bool
        public var fillsScreen: Bool
        public var isEmpty: Bool
        public var settled: Bool
        public var effectiveDistance: Double
        /// Distance from the bottom before the collapsed-state inset compensation, or `nil` when
        /// the caller has none. Bringing the bar back reads this instead of `effectiveDistance`:
        /// the compensation exists to stop false `atEnd` flips, and reusing it here made the reader
        /// pull 34 pt past the last line before the bar returned.
        public var rawDistance: Double?
        public var collapseDelta: Double
        public var hasLaterRows: Bool
        public var keyboardUp: Bool
        public var hasBlockingCard: Bool
        public var isListening: Bool
        public var isDictatingOrRecording: Bool
        public var isLandingOrGliding: Bool
        /// Milliseconds since interactive scrolling began, or `nil` when idle outside a suppressed
        /// brief touch.
        public var scrollElapsedMs: Int?
        /// The person explicitly expanded the composer (for example by tapping Reply).
        public var userExpanded: Bool

        public init(
            isCollapsed: Bool = false,
            isPhoneCompact: Bool = true,
            fillsScreen: Bool = true,
            isEmpty: Bool = false,
            settled: Bool = true,
            effectiveDistance: Double = 0,
            rawDistance: Double? = nil,
            collapseDelta: Double = 48,
            hasLaterRows: Bool = false,
            keyboardUp: Bool = false,
            hasBlockingCard: Bool = false,
            isListening: Bool = false,
            isDictatingOrRecording: Bool = false,
            isLandingOrGliding: Bool = false,
            scrollElapsedMs: Int? = nil,
            userExpanded: Bool = false
        ) {
            self.isCollapsed = isCollapsed
            self.isPhoneCompact = isPhoneCompact
            self.fillsScreen = fillsScreen
            self.isEmpty = isEmpty
            self.settled = settled
            self.effectiveDistance = effectiveDistance
            self.rawDistance = rawDistance
            self.collapseDelta = collapseDelta
            self.hasLaterRows = hasLaterRows
            self.keyboardUp = keyboardUp
            self.hasBlockingCard = hasBlockingCard
            self.isListening = isListening
            self.isDictatingOrRecording = isDictatingOrRecording
            self.isLandingOrGliding = isLandingOrGliding
            self.scrollElapsedMs = scrollElapsedMs
            self.userExpanded = userExpanded
        }
    }

    /// Distance from the end normalized to the expanded composer's geometry.
    ///
    /// While collapsed, `containerSize.height` grows immediately on frame 1 (often before SwiftUI
    /// finishes animating `contentInsets.bottom`), which immediately shrinks the raw distance by
    /// `Δ`. Taking `max(insetDelta, containerDelta)` keeps `effectiveDistance` invariant from the
    /// very first collapse frame through spring settle and eliminates `[72, 72 + Δ]` false `atEnd`
    /// flips and oscillation.
    public static func effectiveDistance(
        rawDistance: Double,
        isCollapsed: Bool,
        expandedBottomInset: Double,
        currentBottomInset: Double,
        expandedContainerHeight: Double = 0,
        currentContainerHeight: Double = 0
    ) -> Double {
        guard isCollapsed else { return rawDistance }
        let insetDelta = expandedBottomInset > 0 ? max(0, expandedBottomInset - currentBottomInset) : 0
        let containerDelta = expandedContainerHeight > 0 ? max(0, currentContainerHeight - expandedContainerHeight) : 0
        return rawDistance + max(insetDelta, containerDelta)
    }

    /// The single `atEnd` predicate shared by `TranscriptView` (`isFollowing`) and collapse logic.
    public static func isAtEnd(effectiveDistance: Double, hasLaterRows: Bool) -> Bool {
        effectiveDistance <= expandThreshold && !hasLaterRows
    }

    /// Distance required before collapsing from the expanded state. Always at least
    /// `expandThreshold`, and at least `collapseDelta + hysteresisMargin` when the bar is tall
    /// (Inspector pill, multi-line draft, etc.).
    public static func collapseThreshold(estimatedCollapseDelta: Double) -> Double {
        max(expandThreshold, max(0, estimatedCollapseDelta) + hysteresisMargin)
    }

    /// Whether a brief (< 120 ms) drag that already returned to `.idle` should be treated as a
    /// tap/jitter rather than an intentional scroll.
    public static func isBriefTap(elapsedMs: Int, displacement: Double) -> Bool {
        elapsedMs < debounceMilliseconds && abs(displacement) < minimumScrollDisplacement
    }

    /// Whether the collapsed Reply button shows its orange indicator dot.
    ///
    /// Matches `ConversationModel`'s composer content check (`hasDraftText`, attachments, files,
    /// skills when idle), plus quoted replies, active edits, command mode, and queued follow-ups.
    public static func hasDraftBadge(
        hasDraftText: Bool,
        hasAttachments: Bool,
        hasFiles: Bool,
        hasSkills: Bool,
        isWorking: Bool,
        hasQuotes: Bool,
        hasDraftCommand: Bool,
        isEditing: Bool,
        hasQueued: Bool
    ) -> Bool {
        hasDraftText
            || hasAttachments
            || hasFiles
            || (hasSkills && !isWorking)
            || hasQuotes
            || hasDraftCommand
            || isEditing
            || hasQueued
    }

    /// Pure collapse decision: `true` folds the bottom bar into the two round buttons.
    public static func decide(_ state: State) -> Bool {
        // Hard gates: non-iPhone, unsettled, empty, short chat, keyboard, blocking cards,
        // active Listen/dictation/voice recording, sending glide, or explicit user expansion.
        guard state.isPhoneCompact,
              state.settled,
              !state.isEmpty,
              state.fillsScreen,
              !state.keyboardUp,
              !state.hasBlockingCard,
              !state.isListening,
              !state.isDictatingOrRecording,
              !state.isLandingOrGliding,
              !state.userExpanded
        else { return false }

        // Back at the end: always expand. Measured on the uncompensated distance, so the reader
        // does not have to pull past the space the bar itself gave up.
        if !state.hasLaterRows && (state.rawDistance ?? state.effectiveDistance) <= uncollapseDistance {
            return false
        }

        // Already collapsed and still away from the end: stay collapsed.
        if state.isCollapsed {
            return true
        }

        // Expanding → collapsing requires clearing the hysteresis threshold so shrinking the bottom
        // inset cannot hit `UIScrollView`'s maximum-offset clamp.
        let threshold = collapseThreshold(estimatedCollapseDelta: state.collapseDelta)
        guard state.hasLaterRows || state.effectiveDistance > threshold else {
            return false
        }

        // Active drag or suppressed brief touch: wait for the 120 ms debounce before folding.
        if let elapsed = state.scrollElapsedMs, elapsed < debounceMilliseconds {
            return false
        }

        return true
    }
}
