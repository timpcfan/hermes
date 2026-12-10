// 片 B：设备本地的「哪些 profile 不在 rail / profile strip 里显示」偏好。
import Foundation

/// The profiles this device keeps out of the profile rail, the iPhone's profile strip, the
/// `⌘1…⌘9` shortcuts and the New Chat menu (`docs/inbox.md` §9). A local preference only: the
/// gateway's own hidden flag (`BotMeta.isHidden`) is a different thing, and this never touches it.
///
/// `orderedProfiles` stays the data source. Callers filter it with `visible(in:)`, so the order
/// and the shortcut numbers of the profiles still shown don't move.
public struct HiddenProfiles: Equatable, Sendable {
    /// The hidden profile names, trimmed. An empty name is never kept.
    public private(set) var names: Set<String>

    public init(_ names: Set<String> = []) {
        self.names = Set(names.compactMap(Self.normalized))
    }

    public var isEmpty: Bool { names.isEmpty }

    public func contains(_ profile: String) -> Bool {
        guard let name = Self.normalized(profile) else { return false }
        return names.contains(name)
    }

    /// Hides `profile`. Returns whether the list changed.
    @discardableResult
    public mutating func hide(_ profile: String) -> Bool {
        guard let name = Self.normalized(profile) else { return false }
        return names.insert(name).inserted
    }

    /// Shows `profile` again. Returns whether the list changed.
    @discardableResult
    public mutating func show(_ profile: String) -> Bool {
        guard let name = Self.normalized(profile) else { return false }
        return names.remove(name) != nil
    }

    /// The profiles still shown, in `ordered`'s order.
    public func visible(in ordered: [String]) -> [String] {
        ordered.filter { !contains($0) }
    }

    /// Whether hiding `profile` would still leave a profile showing: the rail always keeps one, so
    /// the last one showing can't be hidden. True for a profile already hidden, since showing it
    /// again leaves the others alone.
    public func canHide(_ profile: String, in ordered: [String]) -> Bool {
        visible(in: ordered).contains { $0 != Self.normalized(profile) }
    }

    /// The profile to select once `selected` is hidden: the gateway's own when it is still
    /// shown, else the first one still shown in the rail's order. A list that hid everything
    /// (which the views never write, so it can only be read back) falls back to the gateway's
    /// own, as a selected profile that is no longer available does.
    public func resolvedSelection(selected: String, in ordered: [String], home: String) -> String {
        guard contains(selected) else { return selected }
        if !contains(home) { return home }
        return visible(in: ordered).first ?? home
    }

    // MARK: - Per gateway, in `UserDefaults`

    /// The key one gateway's list is stored under, like the rail's order and its selected profile.
    public static func key(for gatewayID: UUID) -> String {
        "railHiddenProfiles.\(gatewayID.uuidString)"
    }

    public static func load(gatewayID: UUID, from defaults: UserDefaults = .standard) -> HiddenProfiles {
        HiddenProfiles(Set(defaults.stringArray(forKey: key(for: gatewayID)) ?? []))
    }

    /// Writes the list, or removes it when nothing is hidden.
    public func save(gatewayID: UUID, to defaults: UserDefaults = .standard) {
        let key = Self.key(for: gatewayID)
        if names.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(names.sorted(), forKey: key)
        }
    }

    private static func normalized(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
