import Foundation
import Observation

/// Single-select hover owner for the sidebar list (`F-P0-1`): at most one row, region header, or
/// Bot main chat card is hovered at a time, eliminating stale multi-row hover states during list
/// reorder animations or rapid pointer travel.
///
/// Observation is isolated per `Target` via `Slot` so moving the pointer between rows redraws only
/// the two affected rows and their adjacent dividers (`O(1)`), with zero `SidebarView.body` or
/// `chatDividers` recomputations.
@MainActor
@Observable
public final class SidebarHoverModel {
    public enum Target: Hashable, Sendable {
        case row(String)
        case region(String)
        case botCard(String)
    }

    @Observable
    final class Slot {
        fileprivate(set) var isHovered = false
    }

    @ObservationIgnored private var slots: [Target: Slot] = [:]
    /// Stored non-observable so container views never accidentally subscribe to every hover change;
    /// rows and dividers observe only their own target via `isHovered(_:)`.
    @ObservationIgnored public private(set) var active: Target?

    public init() {}

    private func slot(for target: Target) -> Slot {
        if let existing = slots[target] { return existing }
        let slot = Slot()
        slot.isHovered = (active == target)
        slots[target] = slot
        return slot
    }

    /// Whether `target` is currently hovered, tracked solely on that target's `Slot`.
    public func isHovered(_ target: Target) -> Bool {
        slot(for: target).isHovered
    }

    /// Updates hover state for `target`. Entering a new target immediately clears the previous
    /// target; leaving a non-active target is a no-op so stale exit callbacks never clobber the
    /// current hover.
    public func set(_ target: Target, hovering: Bool) {
        if hovering {
            guard active != target else { return }
            if let previous = active {
                slots[previous]?.isHovered = false
            }
            active = target
            slot(for: target).isHovered = true
        } else if active == target {
            active = nil
            slots[target]?.isHovered = false
        }
    }

    /// Clears any active hover state (window deactivation, pointer leaving list, scroll start,
    /// list reorder, profile switch, or section expand/collapse).
    public func clear() {
        guard let previous = active else { return }
        active = nil
        slots[previous]?.isHovered = false
    }

    /// Keeps cached slot entries bounded when large Settled lists are expanded and scrolled.
    public func pruneIfNeeded(limit: Int = 512) {
        guard slots.count > limit else { return }
        if let active, let activeSlot = slots[active] {
            slots = [active: activeSlot]
        } else {
            slots.removeAll(keepingCapacity: true)
        }
    }
}
