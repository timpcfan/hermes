import Testing
@testable import HermesKit

@Suite("Composer collapse")
struct ComposerCollapseTests {
    @Test func effectiveDistanceStaysInvariantWhenCollapsed() {
        // P0 measured: expanded inset 132 pt, collapsed inset 98 pt (Δ = 34 pt).
        // Raw distance drops from 90 pt to 56 pt on collapse; effective distance must remain 90 pt.
        let expanded = ComposerCollapse.effectiveDistance(
            rawDistance: 90, isCollapsed: false, expandedBottomInset: 132, currentBottomInset: 132
        )
        let collapsed = ComposerCollapse.effectiveDistance(
            rawDistance: 56, isCollapsed: true, expandedBottomInset: 132, currentBottomInset: 98
        )
        #expect(expanded == 90)
        #expect(collapsed == 90)
        #expect(ComposerCollapse.isAtEnd(effectiveDistance: collapsed, hasLaterRows: false) == false)
    }

    @Test func effectiveDistanceStaysInvariantOnFrame1BeforeInsetAnimates() {
        // On iOS 27, frame 1 of `.safeAreaBar` collapse grows `containerSize.height` immediately
        // (626 -> 674, +48 pt) while `contentInsets.bottom` still reads 132 pt. Raw distance drops
        // immediately from 105 pt to 57 pt; normalizing via containerDelta keeps it at 105 pt.
        let frame1 = ComposerCollapse.effectiveDistance(
            rawDistance: 57,
            isCollapsed: true,
            expandedBottomInset: 132,
            currentBottomInset: 132,
            expandedContainerHeight: 626,
            currentContainerHeight: 674
        )
        #expect(frame1 == 105)
        #expect(ComposerCollapse.isAtEnd(effectiveDistance: frame1, hasLaterRows: false) == false)

        // Settled collapsed state: both insetDelta and containerDelta equal 48 pt.
        let settled = ComposerCollapse.effectiveDistance(
            rawDistance: 57,
            isCollapsed: true,
            expandedBottomInset: 132,
            currentBottomInset: 84,
            expandedContainerHeight: 626,
            currentContainerHeight: 674
        )
        #expect(settled == 105)
    }

    @Test func effectiveDistanceNeverSubtractsWhenInsetGrows() {
        let value = ComposerCollapse.effectiveDistance(
            rawDistance: 120, isCollapsed: true, expandedBottomInset: 132, currentBottomInset: 150
        )
        #expect(value == 120)
    }

    @Test func effectiveDistanceFallsBackWhenExpandedInsetUnknown() {
        let value = ComposerCollapse.effectiveDistance(
            rawDistance: 85, isCollapsed: true, expandedBottomInset: 0, currentBottomInset: 84
        )
        #expect(value == 85)
    }

    @Test func collapseThresholdAppliesHysteresisForTallBar() {
        // Normal bar Δ = 48 pt -> max(72, 64) = 72 pt.
        #expect(ComposerCollapse.collapseThreshold(estimatedCollapseDelta: 48) == 72)
        // Tall bar (Inspector pill + multi-line draft) Δ = 110 pt -> max(72, 126) = 126 pt.
        #expect(ComposerCollapse.collapseThreshold(estimatedCollapseDelta: 110) == 126)
        // Negative delta clamps to 0 -> 72 pt.
        #expect(ComposerCollapse.collapseThreshold(estimatedCollapseDelta: -20) == 72)
    }

    @Test func nearBottomRangeDoesNotOscillate() {
        // With a tall bar (Δ = 100 -> collapseThreshold = 116), distance 90 stays expanded when
        // expanded, and stays collapsed when already collapsed until the uncompensated distance
        // comes inside `uncollapseDistance`.
        var expanded = ComposerCollapse.State(isCollapsed: false, effectiveDistance: 90, collapseDelta: 100)
        #expect(ComposerCollapse.decide(expanded) == false)

        expanded.effectiveDistance = 117
        #expect(ComposerCollapse.decide(expanded) == true)

        // Collapsed: still away from the end on both measures, so the bar stays folded.
        var collapsed = ComposerCollapse.State(
            isCollapsed: true, effectiveDistance: 100, rawDistance: 90, collapseDelta: 100
        )
        #expect(ComposerCollapse.decide(collapsed) == true)

        // Coming back: the bar returns at `uncollapseDistance` on the raw distance, 8 pt before
        // `atEnd` flips, so the reader no longer pulls past the space the bar gave up.
        collapsed.rawDistance = ComposerCollapse.uncollapseDistance
        #expect(ComposerCollapse.decide(collapsed) == false)

        // ...and returning there cannot re-fold it: the same raw distance stays inside
        // `collapseThreshold`, so the expanded state is stable across the whole band.
        var back = collapsed
        back.isCollapsed = false
        #expect(ComposerCollapse.decide(back) == false)
    }

    /// The bar returns on the uncompensated distance, so the reader stops short of the space the
    /// bar itself gave up. P0 measured Δ = 34 pt: reading `effectiveDistance` here meant pulling
    /// to within 38 pt of the bottom, which looked like being at the end already.
    @Test func barReturnsWithoutPullingPastTheFreedSpace() {
        // Just outside `uncollapseDistance`: still folded.
        let stillAway = ComposerCollapse.State(
            isCollapsed: true, effectiveDistance: 100, rawDistance: 66, collapseDelta: 34
        )
        #expect(ComposerCollapse.decide(stillAway) == true)

        // At `uncollapseDistance`: back, 8 pt before the old trigger and 26 pt sooner than reading
        // the compensated distance.
        let closeEnough = ComposerCollapse.State(
            isCollapsed: true, effectiveDistance: 98, rawDistance: 64, collapseDelta: 34
        )
        #expect(ComposerCollapse.decide(closeEnough) == false)

        // `uncollapseDistance` never reaches `collapseThreshold`, so returning cannot re-fold.
        #expect(ComposerCollapse.uncollapseDistance < ComposerCollapse.collapseThreshold(estimatedCollapseDelta: 34))
        #expect(ComposerCollapse.uncollapseDistance < ComposerCollapse.collapseThreshold(estimatedCollapseDelta: 0))
    }

    @Test func p0FailureCaseAt90ptNeverFlipsToAtEnd() {
        // Reproduces P0 test 2B: scrolled to 90 pt from bottom, collapsed inset drops by 34 pt.
        let eff = ComposerCollapse.effectiveDistance(
            rawDistance: 56, isCollapsed: true, expandedBottomInset: 132, currentBottomInset: 98
        )
        #expect(eff == 90)
        #expect(ComposerCollapse.isAtEnd(effectiveDistance: eff, hasLaterRows: false) == false)
        let state = ComposerCollapse.State(isCollapsed: true, effectiveDistance: eff, collapseDelta: 34)
        #expect(ComposerCollapse.decide(state) == true)
    }

    @Test func allHardGatesBlockCollapse() {
        let base = ComposerCollapse.State(isCollapsed: false, effectiveDistance: 300)
        #expect(ComposerCollapse.decide(base) == true)

        var nonPhone = base
        nonPhone.isPhoneCompact = false
        #expect(ComposerCollapse.decide(nonPhone) == false)

        var shortChat = base
        shortChat.fillsScreen = false
        #expect(ComposerCollapse.decide(shortChat) == false)

        var emptyChat = base
        emptyChat.isEmpty = true
        #expect(ComposerCollapse.decide(emptyChat) == false)

        var unsettled = base
        unsettled.settled = false
        #expect(ComposerCollapse.decide(unsettled) == false)

        var keyboard = base
        keyboard.keyboardUp = true
        #expect(ComposerCollapse.decide(keyboard) == false)

        var blocking = base
        blocking.hasBlockingCard = true
        #expect(ComposerCollapse.decide(blocking) == false)

        var listening = base
        listening.isListening = true
        #expect(ComposerCollapse.decide(listening) == false)

        var dictating = base
        dictating.isDictatingOrRecording = true
        #expect(ComposerCollapse.decide(dictating) == false)

        var gliding = base
        gliding.isLandingOrGliding = true
        #expect(ComposerCollapse.decide(gliding) == false)

        var expanded = base
        expanded.userExpanded = true
        #expect(ComposerCollapse.decide(expanded) == false)
    }

    @Test func debounceHoldsCollapseForFirst120msOfDrag() {
        var state = ComposerCollapse.State(isCollapsed: false, effectiveDistance: 200, scrollElapsedMs: 0)
        #expect(ComposerCollapse.decide(state) == false)

        state.scrollElapsedMs = 119
        #expect(ComposerCollapse.decide(state) == false)

        state.scrollElapsedMs = 120
        #expect(ComposerCollapse.decide(state) == true)

        // Already collapsed ignores debounce (e.g. a new scroll away from bottom keeps it collapsed).
        var alreadyCollapsed = ComposerCollapse.State(isCollapsed: true, effectiveDistance: 200, scrollElapsedMs: 10)
        #expect(ComposerCollapse.decide(alreadyCollapsed) == true)

        // Idle outside a brief tap collapses immediately (e.g. keyboard dismissed while away from bottom).
        alreadyCollapsed.isCollapsed = false
        alreadyCollapsed.scrollElapsedMs = nil
        #expect(ComposerCollapse.decide(alreadyCollapsed) == true)
    }

    @Test func briefTapDetection() {
        #expect(ComposerCollapse.isBriefTap(elapsedMs: 80, displacement: 1.5) == true)
        #expect(ComposerCollapse.isBriefTap(elapsedMs: 80, displacement: -3.9) == true)
        #expect(ComposerCollapse.isBriefTap(elapsedMs: 80, displacement: 4.0) == false)
        #expect(ComposerCollapse.isBriefTap(elapsedMs: 120, displacement: 0.5) == false)
    }

    @Test func laterRowsCountsAsAwayFromBottom() {
        // Window trimmed below: even if distance to window tail is 0, reader is far back in history.
        let state = ComposerCollapse.State(isCollapsed: false, effectiveDistance: 0, hasLaterRows: true)
        #expect(ComposerCollapse.isAtEnd(effectiveDistance: 0, hasLaterRows: true) == false)
        #expect(ComposerCollapse.decide(state) == true)
    }

    @Test func draftBadgeCoversAllComposerContentAndQueue() {
        #expect(ComposerCollapse.hasDraftBadge(
            hasDraftText: false, hasAttachments: false, hasFiles: false, hasSkills: false,
            isWorking: false, hasQuotes: false, hasDraftCommand: false, isEditing: false, hasQueued: false
        ) == false)
        #expect(ComposerCollapse.hasDraftBadge(
            hasDraftText: true, hasAttachments: false, hasFiles: false, hasSkills: false,
            isWorking: false, hasQuotes: false, hasDraftCommand: false, isEditing: false, hasQueued: false
        ) == true)
        #expect(ComposerCollapse.hasDraftBadge(
            hasDraftText: false, hasAttachments: true, hasFiles: false, hasSkills: false,
            isWorking: false, hasQuotes: false, hasDraftCommand: false, isEditing: false, hasQueued: false
        ) == true)
        #expect(ComposerCollapse.hasDraftBadge(
            hasDraftText: false, hasAttachments: false, hasFiles: true, hasSkills: false,
            isWorking: false, hasQuotes: false, hasDraftCommand: false, isEditing: false, hasQueued: false
        ) == true)
        // Skills count only when idle (matching ConversationModel.sendAction).
        #expect(ComposerCollapse.hasDraftBadge(
            hasDraftText: false, hasAttachments: false, hasFiles: false, hasSkills: true,
            isWorking: false, hasQuotes: false, hasDraftCommand: false, isEditing: false, hasQueued: false
        ) == true)
        #expect(ComposerCollapse.hasDraftBadge(
            hasDraftText: false, hasAttachments: false, hasFiles: false, hasSkills: true,
            isWorking: true, hasQuotes: false, hasDraftCommand: false, isEditing: false, hasQueued: false
        ) == false)
        #expect(ComposerCollapse.hasDraftBadge(
            hasDraftText: false, hasAttachments: false, hasFiles: false, hasSkills: false,
            isWorking: false, hasQuotes: true, hasDraftCommand: false, isEditing: false, hasQueued: false
        ) == true)
        #expect(ComposerCollapse.hasDraftBadge(
            hasDraftText: false, hasAttachments: false, hasFiles: false, hasSkills: false,
            isWorking: false, hasQuotes: false, hasDraftCommand: true, isEditing: false, hasQueued: false
        ) == true)
        #expect(ComposerCollapse.hasDraftBadge(
            hasDraftText: false, hasAttachments: false, hasFiles: false, hasSkills: false,
            isWorking: false, hasQuotes: false, hasDraftCommand: false, isEditing: true, hasQueued: false
        ) == true)
        #expect(ComposerCollapse.hasDraftBadge(
            hasDraftText: false, hasAttachments: false, hasFiles: false, hasSkills: false,
            isWorking: false, hasQuotes: false, hasDraftCommand: false, isEditing: false, hasQueued: true
        ) == true)
    }
}
