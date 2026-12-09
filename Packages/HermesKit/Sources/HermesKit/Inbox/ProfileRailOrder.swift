import Foundation

/// Custom profile ordering, drag-and-drop moves, and `⌘1…⌘9` shortcut lookup for the profile rail
/// and iPhone profile strip.
public struct ProfileRailOrder: Equatable, Sendable {
    public init() {}

    /// Merge user's saved custom order with the current available profiles.
    /// Rules:
    /// - Keep saved names that still exist in `available`, in their saved order.
    /// - Append any new profiles from `available` that aren't in `saved`:
    ///   gateway's own profile (`home`) comes before others if newly added, then alphabetical.
    /// - Deduplicate and drop empty names.
    /// - If `saved` is empty, default order matches `ProfileRows.filterChoices` (`home` first, then sorted).
    public static func ordered(available: [String], saved: [String], home: String?) -> [String] {
        let validAvailable = Set(available.compactMap(normalized))
        guard !validAvailable.isEmpty else { return [] }

        let own = normalized(home) ?? "default"
        var result: [String] = []
        var seen = Set<String>()

        for raw in saved {
            guard let name = normalized(raw), validAvailable.contains(name), seen.insert(name).inserted else {
                continue
            }
            result.append(name)
        }

        let remaining = validAvailable.subtracting(seen)
        if remaining.contains(own) {
            result.append(own)
            result.append(contentsOf: remaining.subtracting([own]).sorted())
        } else {
            result.append(contentsOf: remaining.sorted())
        }

        return result
    }

    /// Move item from `sourceIndex` to `destinationIndex` (SwiftUI / drag-drop semantics) and return new list.
    public static func moving(_ profiles: [String], from sourceIndex: Int, to destinationIndex: Int) -> [String] {
        guard profiles.indices.contains(sourceIndex),
              (0...profiles.count).contains(destinationIndex) else {
            return profiles
        }
        var copy = profiles
        let item = copy.remove(at: sourceIndex)
        let target = min(destinationIndex, copy.count)
        copy.insert(item, at: target)
        return copy
    }

    /// Move `profile` to sit before/at `target` in `profiles`. Returns unchanged if either is missing or equal.
    public static func moving(_ profiles: [String], profile: String, to target: String) -> [String] {
        guard profile != target,
              let sourceIndex = profiles.firstIndex(of: profile),
              let targetIndex = profiles.firstIndex(of: target) else {
            return profiles
        }
        return moving(profiles, from: sourceIndex, to: targetIndex)
    }

    /// Shortcut index (1...9) -> profile name, or nil if out of range.
    public static func profile(atShortcut index: Int, in orderedProfiles: [String]) -> String? {
        guard (1...9).contains(index), index <= orderedProfiles.count else { return nil }
        return orderedProfiles[index - 1]
    }

    private static func normalized(_ name: String?) -> String? {
        guard let name else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
