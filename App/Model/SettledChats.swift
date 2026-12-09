import Foundation
import HermesKit
import os

/// The inbox's Settled region for one gateway (`docs/inbox.md` §2a): chats the person marked
/// finished, which Hermes keeps as archived. Only the Dashboard backend lists them
/// (`GET /api/sessions?archived=only`), so without Bot Mode linked the region isn't there and
/// Settle still works (archive; search finds them). Folded, it asks for the count alone; open, ten
/// rows, then 25 at a time.
@MainActor
@Observable
final class SettledChats {
    @ObservationIgnored private weak var workspace: BotWorkspace?
    private(set) var list = SettledList()
    /// Open on this device, per gateway; folded by default.
    var isExpanded: Bool {
        didSet {
            guard isExpanded != oldValue else { return }
            UserDefaults.standard.set(isExpanded, forKey: Self.expandedKey(gateway))
            if isExpanded {
                hasActivity = false
                let profile = currentProfile
                noteSeen(list.rows.first?.lastActive ?? newestActivityByProfile[profile], profile: profile)
                if list.rows.isEmpty { Task { await loadFirst() } }
            } else {
                // Folded: no rows kept, nothing loading; the next open starts at the top.
                list.reset()
                isLoading = false
            }
        }
    }
    private(set) var isLoading = false
    /// Hermes answered (or a gateway without the Dashboard backend, or a refusal, didn't).
    private(set) var isAvailable = false
    /// A settled chat had activity elsewhere since the person last looked (its `last_active` moved
    /// past the newest they saw): a dot on the header, never a count (`docs/inbox.md` §2a S4).
    private(set) var hasActivity = false
    /// A settled chat opened from search, a notification or a link (`docs/inbox.md` §2a S5): it
    /// stays where it is and shows in the region even while it's folded.
    var revealed: HermesSession?

    @ObservationIgnored private let gateway: UUID
    /// The profile currently loaded in `list`, so profile switches reset immediately without
    /// waiting for the 300 ms debounce or letting an older profile's in-flight page land (`F-P1-4`).
    @ObservationIgnored private var loadedProfile: String
    /// The newest activity among settled chats when the person last looked, per `(gateway, profile)`.
    @ObservationIgnored private var seenActivityByProfile: [String: Date] = [:]
    @ObservationIgnored private var newestActivityByProfile: [String: Date] = [:]
    @ObservationIgnored private var countTask: Task<Void, Never>?
    @ObservationIgnored private static let log = Logger(subsystem: "co.caffeinatedcode.hermes", category: "settled")

    // TODO(FIX-A): IOSChatList.swift (:390, :396, :409, :422) belongs to Worker C's file boundary.
    // During merge, switch its 4 direct `settled.list.*` reads to `settled.count > 0`,
    // `settled.rows`, `settled.list.total != nil ? settled.count : nil`, and `settled.rows.isEmpty`
    // (keeping `:426` `settled.list.hasMore` unchanged), and pass `showsActivity: !workspace.workingExpanded`
    // to Working's `SidebarRegionHeader` at `:259`.

    init(workspace: BotWorkspace) {
        self.workspace = workspace
        gateway = workspace.id
        let initialProfile = Self.resolveProfile(in: workspace)
        loadedProfile = initialProfile
        isExpanded = UserDefaults.standard.bool(forKey: Self.expandedKey(workspace.id))
        if let seen = Self.loadSeenActivity(gateway: workspace.id, profile: initialProfile) {
            seenActivityByProfile[initialProfile] = seen
        }
    }

    private static func expandedKey(_ id: UUID) -> String { "inbox.settledExpanded.\(id.uuidString)" }
    private static func legacySeenKey(_ id: UUID) -> String { "inbox.settledSeen.\(id.uuidString)" }
    private static func seenKey(_ id: UUID, profile: String) -> String { "inbox.settledSeen.\(id.uuidString).\(profile)" }

    private static func resolveProfile(in workspace: BotWorkspace) -> String {
        if let scoped = workspace.inboxScope.profile?.trimmingCharacters(in: .whitespacesAndNewlines), !scoped.isEmpty {
            return scoped
        }
        return workspace.selectedProfile
    }

    private var currentProfile: String {
        guard let workspace else { return loadedProfile }
        return Self.resolveProfile(in: workspace)
    }

    private static func loadSeenActivity(gateway: UUID, profile: String) -> Date? {
        let perProfile = UserDefaults.standard.double(forKey: seenKey(gateway, profile: profile))
        if perProfile > 0 { return Date(timeIntervalSince1970: perProfile) }
        let legacy = UserDefaults.standard.double(forKey: legacySeenKey(gateway))
        return legacy > 0 ? Date(timeIntervalSince1970: legacy) : nil
    }

    private func seenActivity(for profile: String) -> Date? {
        if let cached = seenActivityByProfile[profile] { return cached }
        let loaded = Self.loadSeenActivity(gateway: gateway, profile: profile)
        if let loaded { seenActivityByProfile[profile] = loaded }
        return loaded
    }

    private var client: BackendClient? { workspace?.roster?.boardClient }

    /// Settle and Un-settle calls still on their way to the gateway (`PendingSettles`): a page
    /// read before the gateway has one can't take its row out of the region or put one back.
    private var pending: PendingSettles { workspace?.settlePending ?? PendingSettles() }

    // MARK: Reading

    /// The selected profile changed (`F-P1-4`): cancel any pending read, clear the previous
    /// profile's rows and total immediately, and fetch the new profile directly.
    func profileChanged() {
        let targetProfile = currentProfile
        loadedProfile = targetProfile
        countTask?.cancel()
        countTask = nil
        let generation = list.resetForProfileChange()
        hasActivity = false
        isLoading = false
        guard client != nil else {
            if isAvailable { isAvailable = false }
            return
        }
        countTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            if self.isExpanded {
                await self.load(offset: 0, limit: SettledList.firstPage, generation: generation, expectedProfile: targetProfile)
            } else {
                await self.readCount(generation: generation, expectedProfile: targetProfile)
            }
            if self.loadedProfile == targetProfile, self.list.generation == generation {
                self.countTask = nil
            }
        }
    }

    /// The list moved (a refresh, `sessions.changed`): the count, and the open rows from the top.
    /// Calls close together share one read.
    func refresh() {
        if loadedProfile != currentProfile {
            profileChanged()
            return
        }
        guard client != nil else {
            if isAvailable { isAvailable = false }
            return
        }
        guard countTask == nil else { return }
        let targetProfile = currentProfile
        countTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, !Task.isCancelled, self.currentProfile == targetProfile else { return }
            if self.isExpanded {
                await self.reload(expectedProfile: targetProfile)
            } else {
                await self.readCount(generation: self.list.generation, expectedProfile: targetProfile)
            }
            if self.loadedProfile == targetProfile {
                self.countTask = nil
            }
        }
    }

    /// The count, and the newest settled chat's activity for the header's dot.
    private func readCount(generation: Int, expectedProfile: String) async {
        guard let workspace else { return }
        do {
            let page = try await settledPage(limit: 1, offset: 0, profile: expectedProfile, home: workspace.bot.profileName)
            guard !Task.isCancelled, list.generation == generation, currentProfile == expectedProfile else { return }
            // Only what changed is set: an observed property set to the same value still redraws
            // the sidebar, and this runs after every list refresh, a turn's included.
            if !isAvailable { isAvailable = true }
            let counted = list.counted(page.total, pending: pending)
            if list.total != counted { list.noteTotal(counted) }
            noteNewest(page.sessions.first?.lastActive, profile: expectedProfile)
        } catch {
            guard !Task.isCancelled, list.generation == generation, currentProfile == expectedProfile else { return }
            noteFailure(error)
        }
    }

    /// The region opened: its first ten.
    func loadFirst() async {
        let targetProfile = currentProfile
        loadedProfile = targetProfile
        let generation = list.reset()
        await load(offset: 0, limit: SettledList.firstPage, generation: generation, expectedProfile: targetProfile)
    }

    /// "Show 25 more".
    func loadMore() async {
        guard !isLoading, list.hasMore else { return }
        await load(offset: list.nextOffset, limit: SettledList.morePage, generation: list.generation, expectedProfile: currentProfile)
    }

    /// Open and the list moved: as many rows as are shown, again from the top. The rows stay on
    /// screen while the page is on its way: a reload after each chat-list refresh used to empty
    /// the region first, so it flashed on every refresh.
    private func reload(expectedProfile: String) async {
        let shown = max(SettledList.firstPage, list.nextOffset)
        let generation = list.restart()
        await load(offset: 0, limit: min(100, shown), generation: generation, expectedProfile: expectedProfile, replacing: true)
    }

    private func load(offset: Int, limit: Int, generation: Int, expectedProfile: String, replacing: Bool = false) async {
        guard let workspace else { return }
        isLoading = true
        defer { if list.generation == generation { isLoading = false } }
        var offset = offset
        var limit = limit
        var pages = 0
        var replaces = replacing
        do {
            while pages < 3 {
                let page = try await settledPage(limit: limit, offset: offset, profile: expectedProfile, home: workspace.bot.profileName)
                guard !Task.isCancelled, list.generation == generation, currentProfile == expectedProfile else { return }
                if !isAvailable { isAvailable = true }
                if replaces, pages == 0 {
                    list.replace(page, limit: limit, generation: generation, pending: pending)
                } else {
                    list.apply(page, offset: offset, limit: limit, generation: generation, pending: pending)
                }
                if offset == 0 {
                    let newest = page.sessions.first { !workspace.snoozed.contains($0.stableID) }
                    noteNewest(newest?.lastActive, profile: expectedProfile)
                    noteSeen(newestActivityByProfile[expectedProfile], profile: expectedProfile)
                }
                pages += 1
                // A page that was mostly snoozed leaves the open region short: read on, a page
                // at a time, but never more than three (`docs/inbox.md` §2a Snoozed).
                let visible = page.sessions.filter { !workspace.snoozed.contains($0.stableID) }
                guard visible.count < 5, list.hasMore else { break }
                offset = list.nextOffset
                limit = SettledList.morePage
                replaces = false
            }
            workspace.activity.sessionsListUpdated()
        } catch {
            guard !Task.isCancelled, list.generation == generation, currentProfile == expectedProfile else { return }
            noteFailure(error)
        }
    }

    /// The rows the region shows: a snoozed chat is archived too, and stays in Snoozed only.
    var rows: [HermesSession] {
        list.rows.filter { !(workspace?.snoozed.contains($0.stableID) ?? false) }
    }

    /// How many settled chats there are: Hermes' archived count, less the snoozed ones it also
    /// counts (`docs/inbox.md` §2a Snoozed).
    var count: Int {
        max(0, (list.total ?? 0) - snoozedDeduction)
    }

    private var snoozedDeduction: Int {
        guard let workspace else { return 0 }
        let profile = workspace.listsEveryProfile
            ? workspace.inboxScope.profile
            : workspace.snoozed.activeProfiles.first
        return workspace.snoozed.settledDeduction(profile: profile)
    }

    /// A page of settled chats: every profile's while the list holds them all
    /// (`docs/inbox.md` §9), else the gateway's own profile's.
    private func settledPage(limit: Int, offset: Int, profile: String?, home: String?) async throws -> SettledPage {
        guard let client else { throw BackendClient.Failure.signInRequired }
        if workspace?.listsEveryProfile == true {
            do {
                // The profile filter holds every region, Settled included (`docs/inbox.md` §9).
                let page = try await client.profileSessions(profile: profile, archived: .only, limit: limit, offset: offset)
                let tagged = ProfileSessionsPage(sessions: ProfileRows.tagged(page.sessions, home: home), total: page.total)
                return SettledPage(profiles: tagged, limit: limit, offset: offset)
            } catch {
                // A gateway without the aggregate route keeps its own settled list.
                guard BackendClient.isMissingRoute(error) else { throw error }
            }
        }
        return try await client.archivedSessions(limit: limit, offset: offset, profile: home)
    }

    private func noteFailure(_ error: any Error) {
        // Refused, or a backend without the route: the region isn't there until it answers.
        switch error as? BackendClient.Failure {
        case .signInRequired?, .http(404, _)?: if isAvailable { isAvailable = false }
        default: break
        }
        let nsError = error as NSError
        Self.log.error("settled chats: \(nsError.domain, privacy: .public) \(nsError.code)")
    }

    // MARK: Activity (S4)

    /// The newest activity among settled chats: newer than what the person saw while the region
    /// was folded, and not their own settle, lights the header's dot.
    private func noteNewest(_ date: Date?, profile: String) {
        guard let date else { return }
        newestActivityByProfile[profile] = max(newestActivityByProfile[profile] ?? date, date)
        guard !isExpanded else { return }
        guard let seen = seenActivity(for: profile) else {
            noteSeen(date, profile: profile)
            return
        }
        if date > seen, !hasActivity { hasActivity = true }
    }

    private func noteSeen(_ date: Date?, profile: String) {
        let currentSeen = seenActivity(for: profile) ?? .distantPast
        guard let date, date > currentSeen else { return }
        seenActivityByProfile[profile] = date
        UserDefaults.standard.set(date.timeIntervalSince1970, forKey: Self.seenKey(gateway, profile: profile))
    }

    // MARK: Settling here

    func settledHere(_ session: HermesSession) {
        let profile = currentProfile
        // Folded, the region keeps no rows: only the count moves.
        if isExpanded {
            list.settledHere(session)
        } else {
            list.noteTotal((list.total ?? 0) + 1)
        }
        // The person's own settle is no news.
        let now = Date.now
        noteSeen(now, profile: profile)
        newestActivityByProfile[profile] = now
    }

    func unsettledHere(_ key: String) {
        list.unsettledHere(key)
        if revealed?.stableID == key { revealed = nil }
    }

    func session(forKey key: String) -> HermesSession? {
        if let revealed, revealed.stableID == key || revealed.id == key { return revealed }
        return list.session(forKey: key)
    }

    func update(_ updated: HermesSession) {
        list.update(updated)
        if let revealed, revealed.stableID == updated.stableID {
            self.revealed = SettledList.merged(existing: revealed, updated: updated)
        }
    }

    /// Whether this chat is settled as far as the app knows.
    func contains(_ key: String) -> Bool {
        session(forKey: key) != nil
    }

    func tearDown() {
        countTask?.cancel()
        countTask = nil
    }
}
