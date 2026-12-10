// 片 A：切 profile 时聊天窗口跟到该 profile 上次打开的地方（`docs/inbox.md` §9）。
import Foundation

/// What one profile's chat window last showed, kept per gateway on this device: switching profile
/// in the rail brings that profile's chat back, where it was left (`docs/inbox.md` §9).
///
/// Only screens that run in a profile are kept — a chat, a Bot Chat, or the new-chat draft. Tasks,
/// Skills, group chats and Projects belong to no profile: switching profiles leaves them on screen
/// and never writes them here (`ProfileSessionOwner`).
public struct ProfileSessionMemory: Equatable, Sendable {
    /// What the profile's chat window showed.
    public enum Entry: Equatable, Sendable {
        /// The new-chat draft.
        case draft
        case item(SidebarItem)
    }

    /// Profile name → the screen's `SidebarItem.storedValue`; an empty value is the new-chat draft.
    public private(set) var entries: [String: String]

    public init(entries: [String: String] = [:]) {
        var cleaned: [String: String] = [:]
        for (profile, stored) in entries {
            guard let name = Self.normalized(profile) else { continue }
            cleaned[name] = stored
        }
        self.entries = cleaned
    }

    public var isEmpty: Bool { entries.isEmpty }

    /// What `profile` last showed, or nil when it has never been opened here.
    public func entry(for profile: String) -> Entry? {
        guard let name = Self.normalized(profile), let stored = entries[name] else { return nil }
        guard !stored.isEmpty else { return .draft }
        guard let item = SidebarItem(storedValue: stored) else { return nil }
        return .item(item)
    }

    /// Keeps `item` as `profile`'s screen; nil is the new-chat draft.
    public mutating func remember(_ item: SidebarItem?, for profile: String) {
        guard let name = Self.normalized(profile) else { return }
        entries[name] = item?.storedValue ?? ""
    }

    /// Drops what `profile` showed (its gateway's chats are gone, or it was reset).
    public mutating func forget(_ profile: String) {
        guard let name = Self.normalized(profile) else { return }
        entries.removeValue(forKey: name)
    }

    public mutating func removeAll() { entries.removeAll() }

    // MARK: - Per gateway, in `UserDefaults`

    /// The key one gateway's memory is stored under, beside the rail's order and its selected
    /// profile.
    public static func key(for gatewayID: UUID) -> String {
        "profileSessionMemory.\(gatewayID.uuidString)"
    }

    public static func load(gatewayID: UUID, from defaults: UserDefaults = .standard) -> ProfileSessionMemory {
        let stored = defaults.dictionary(forKey: key(for: gatewayID)) as? [String: String] ?? [:]
        return ProfileSessionMemory(entries: stored)
    }

    /// Writes the memory, or removes it when nothing is remembered.
    public func save(gatewayID: UUID, to defaults: UserDefaults = .standard) {
        let key = Self.key(for: gatewayID)
        if entries.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(entries, forKey: key)
        }
    }

    private static func normalized(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Which profile a sidebar screen runs in (`docs/inbox.md` §9), for the rail's memory above.
public enum ProfileSessionOwner {
    /// The profile `item` runs in, as the rail names it; nil when it isn't any profile's screen —
    /// Tasks, Skills, a group chat, Projects — and switching profiles must leave it alone.
    public static func profile(of item: SidebarItem, home: String?) -> String? {
        switch item {
        case .session(let key):
            return ProfileRows.profileName(ProfileRowKey.parse(key).profile, home: home)
        case .bot(let name):
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case .tasks, .skills, .group, .project, .board, .allProjects:
            return nil
        }
    }
}
