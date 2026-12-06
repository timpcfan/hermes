#if os(iOS)
import Foundation
import HermesKit
import Observation
import os

/// What the app does with a share the extension left in the App Group's inbox (`docs/share.md` §4):
/// it reads the share, checks where the extension was told to send it against the gateway as it is
/// now, and puts the files and words in the composer of that chat. Nothing is sent from here; the
/// person taps Send.
///
/// A share stays in the inbox until it has landed in a composer. While the gateway is still
/// connecting, or when it can't be reached, the share waits there and the chat says so.
@MainActor
@Observable
final class ShareArrival {
    /// The share in the composer now: the line above the field, and why it isn't going where the
    /// extension was told. Both go once the message is sent.
    private(set) var landed: Landed?

    /// What the composer says about the share it holds.
    struct Landed: Equatable {
        /// The inbox the share came from, so a second look knows it is this one.
        var inbox: String
        /// The line above the field (`ShareDestination.summary`).
        var summary: String
        /// What changed about where it goes (`ShareDestination.notice`), empty when nothing did.
        var notice: String
        /// The chat the share went into: the draft's, a chat's stable key, or a Bot's name.
        var target: Target
    }

    /// The chat a share landed in.
    enum Target: Equatable {
        case draft
        case session(String)
        case bot(String)
    }

    /// What the banner under the top bar says while a share waits for its gateway.
    enum Waiting: Equatable {
        /// Still connecting: the share is saved and will go in the composer.
        case connecting(gateway: String)
        /// It didn't answer in time: the share is saved, and goes in when it does.
        case unreachable(gateway: String)

        var text: String {
            switch self {
            case .connecting(let gateway):
                String(localized: "Connecting to \(gateway)… Your share is saved, and goes in the composer once it's connected. It won't be lost.")
            case .unreachable(let gateway):
                String(localized: "\(gateway) isn't connected. Your share is saved, and goes in the composer once it is.")
            }
        }
    }

    private(set) var waiting: Waiting?

    private let app: AppModel
    private let inbox: ShareInbox?
    private let defaults: UserDefaults?
    private static let logger = Logger(subsystem: "co.caffeinatedcode.hermes", category: "share")

    /// How long a share waits for its gateway to connect before the banner says it isn't connected.
    static let connectTimeout: Duration = .seconds(8)
    private static let pollInterval: Duration = .milliseconds(250)

    @ObservationIgnored private var scan: Task<Void, Never>?

    init(app: AppModel) {
        self.app = app
        let group = (Bundle.main.object(forInfoDictionaryKey: "HermesAppGroup") as? String).flatMap { $0.isEmpty ? nil : $0 }
        defaults = group.flatMap(UserDefaults.init(suiteName:))
        if let group, let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) {
            inbox = ShareInbox(container: container)
        } else {
            inbox = nil
        }
    }

    /// A share the composer holds: the line above the field goes once the message has been sent or
    /// the composer has been emptied, and the next share in the inbox can come in.
    var holdsShare: Bool { landed != nil }

    /// Looks in the inbox for a share to land. Called when the app opens, each time it comes to the
    /// front, and when a `hermesapp://share` link names one. `inbox` is that link's share; without
    /// one, the oldest share waiting is taken.
    ///
    /// One share at a time: the oldest lands, the rest wait their turn, and the composer says how
    /// many. A share for another gateway or another chat never joins the one already in the
    /// composer.
    func scanInbox(_ named: String? = nil) {
        guard let inbox else { return }
        inbox.removeAbandoned()
        let pending = inbox.pending()
        guard !pending.isEmpty else { return }
        // A share already in the composer stays there until it is sent or cleared.
        guard landed == nil else { return }
        let id = named.flatMap { pending.contains($0) ? $0 : nil } ?? pending[0]
        scan?.cancel()
        scan = Task { [weak self] in
            guard let self else { return }
            await self.arrive(id, waiting: pending.count - 1, in: inbox)
            self.scan = nil
        }
    }

    /// The composer is empty again (the message went, or the person cleared it): the line goes and
    /// the next share in the inbox can land.
    func composerCleared() {
        guard landed != nil else { return }
        landed = nil
        scanInbox()
    }

    // MARK: Landing one share

    private func arrive(_ id: String, waiting others: Int, in inbox: ShareInbox) async {
        guard let manifest = try? inbox.read(id) else { return }
        guard let workspace = app.workspaces[manifest.gateway] else {
            // The gateway was removed from the app. The share has nowhere to go, so it stays in the
            // inbox rather than landing in some other gateway's chat.
            Self.logger.notice("share: the gateway is gone, so the share stays in the inbox")
            return
        }
        // Connect first, then check the choice against the gateway as it is now.
        let connected = await waitForConnection(workspace)
        guard !Task.isCancelled else { return }
        guard connected else {
            // The gateway didn't answer: the share waits in the inbox, and the banner says so.
            Self.logger.notice("share: the gateway didn't connect, so the share stays in the inbox")
            return
        }
        let outcome = ShareDestination.resolve(
            manifest,
            live: live(for: workspace),
            profilesKnown: workspace.listsEveryProfile && workspace.roster?.isConnected == true,
            chatTitle: { workspace.session(forKey: $0)?.title }
        )
        guard !outcome.changes.contains(where: { if case .profileUnknown = $0 { true } else { false } }) else {
            // The gateway is connected but hasn't listed its profiles yet: the share waits rather
            // than going to a profile that may be gone.
            Self.logger.notice("share: the gateway hasn't listed its profiles yet, so the share waits")
            return
        }
        let target = conversation(for: outcome.placement, in: workspace)
        do {
            try await inbox.consume(id) { manifest, stored in
                try await self.place(manifest, stored, in: workspace, outcome: outcome, target: target, others: others)
            }
        } catch {
            Self.logger.error("share: landing failed (\(String(describing: error), privacy: .public))")
            return
        }
        waiting = nil
    }

    /// Waits for the gateway to connect, up to `connectTimeout`, while the banner says what's
    /// happening. Returns whether it is connected.
    private func waitForConnection(_ workspace: BotWorkspace) async -> Bool {
        if workspace.connection.isOnline, workspace.roster?.isConnected != false { return true }
        waiting = .connecting(gateway: workspace.bot.name)
        let deadline = ContinuousClock.now + Self.connectTimeout
        while ContinuousClock.now < deadline {
            if !workspace.connection.isOnline { await workspace.connect() }
            if workspace.connection.isOnline, workspace.roster?.isConnected != false { return true }
            try? await Task.sleep(for: Self.pollInterval)
            if Task.isCancelled { return false }
        }
        waiting = .unreachable(gateway: workspace.bot.name)
        return false
    }

    /// The gateway as the app sees it now, for checking the extension's choice.
    private func live(for workspace: BotWorkspace) -> ShareDestination.Live {
        var chats: [String: String?] = [:]
        for session in workspace.sessions where !session.archived {
            chats[session.stableID] = ProfileRows.isHome(session.profile, isDefault: session.isDefaultProfile, home: workspace.bot.profileName) ? nil : session.profile
        }
        var bots = Set<String>()
        if let roster = workspace.roster {
            for bot in roster.visibleBots where bot.canonicalSession != nil { bots.insert(bot.name) }
        }
        return ShareDestination.Live(
            gatewayName: workspace.bot.name,
            homeProfile: workspace.bot.profileName,
            profiles: workspace.roster?.profiles.map(\.name) ?? [],
            chats: chats,
            botChats: bots
        )
    }

    /// The chat a share goes into, opened and on screen.
    ///
    /// The chat and the new-chat draft are Chats-mode screens: in Bots mode the draft's route is
    /// the Bot list, so the screen a share landed in wouldn't show at all. So the mode is put on
    /// screen first (`show(mode:)` leaves the person's own choice of tab saved). A Bot Chat is the
    /// Bots mode's own screen.
    private func conversation(for placement: ShareDestination.Placement, in workspace: BotWorkspace) -> Target {
        switch placement {
        case .newChat(let profile):
            workspace.show(mode: .chats)
            workspace.startNewChat(in: profile)
            // The draft's `newChatProfile` remembers itself as the profile New Chat starts in
            // (`ConversationModel.newChatProfile`). A share must not change that, so the profile
            // the extension was told is taken back afterwards and the model set for it.
            let remembered = workspace.preferredNewChatProfile
            if workspace.draft.newChatProfile != profile {
                workspace.draft.newChatProfile = profile
                workspace.rememberNewChatProfile(remembered)
            }
            workspace.draft.model = workspace.preferredModel(for: profile ?? workspace.bot.profileName)
            return .draft
        case .chat(let key, _):
            workspace.show(mode: .chats)
            workspace.open(workspace.session(forKey: key) ?? .placeholder(forKey: key))
            return .session(key)
        case .botChat(let bot):
            workspace.show(mode: .bots)
            workspace.pick(.bot(bot))
            return .bot(bot)
        }
    }

    /// Puts the share's files and words in the composer of `target`, and tells it what the share is.
    /// Throws when it can't, so the share stays in the inbox instead of being taken out.
    private func place(
        _ manifest: ShareManifest,
        _ stored: [ShareInbox.Stored],
        in workspace: BotWorkspace,
        outcome: ShareDestination.Outcome,
        target: Target,
        others: Int
    ) async throws {
        let conversation = switch target {
        case .draft: workspace.draft
        case .session(let key): workspace.conversation(forKey: key)
        case .bot(let bot): workspace.roster?.conversation(for: bot)
        }
        guard let conversation else { throw Refusal.noComposer }
        // A share joins the composer only when it is empty: a draft being written is the person's,
        // and two shares for different places never share one field.
        guard conversation.draft.isEmpty, conversation.attachments.isEmpty, conversation.files.isEmpty else { throw Refusal.composerBusy }
        for file in stored {
            if file.file.kind == .image, conversation.supportsImages, let attachment = await ImageAttachment.make(from: (try? Data(contentsOf: file.url)) ?? Data()) {
                conversation.attachments.append(attachment)
                continue
            }
            guard let attachment = try? FileAttachment.load(file.url) else { throw Refusal.unreadable(file.file.name) }
            if !conversation.usesGateway, attachment.inlineText == nil {
                // An API-server-only connection can't take a file that isn't text: said, not dropped.
                conversation.banner = .invalidResponse(String(localized: "“\(attachment.name)” isn't text, and this chat can only send text files and PDFs. Turn on Bot Mode to send any file."))
                continue
            }
            conversation.files.append(attachment)
        }
        let text = manifest.fieldText
        if !text.isEmpty { conversation.draft = text }
        let profileName: String = switch outcome.placement {
        case .newChat(let profile): ProfileRows.profileName(profile, home: workspace.bot.profileName)
        case .chat: ""
        case .botChat(let bot): bot
        }
        let isExistingChat = switch outcome.placement {
        case .newChat: false
        case .chat, .botChat: true
        }
        landed = Landed(
            inbox: manifest.inbox,
            summary: ShareDestination.summary(files: manifest.fileCount, profileName: profileName, isExistingChat: isExistingChat, waiting: others),
            notice: ShareDestination.notice(for: outcome.changes),
            target: target
        )
        // The profile the last share went to on this gateway, kept apart from the one New Chat
        // starts in (`ShareSnapshotStore`).
        if let defaults {
            ShareSnapshotStore.rememberLastShareProfile(manifest.profile, for: manifest.gateway, in: defaults)
        }
    }

    /// Why a share didn't go in a composer. Each one leaves the share in the inbox.
    enum Refusal: Error {
        /// The chat the share names has no composer to put it in.
        case noComposer
        /// The composer holds something already: the person's own words, or a share not yet sent.
        case composerBusy
        /// A file the manifest names couldn't be read.
        case unreadable(String)
    }

    // MARK: The snapshot the extension reads

    /// Writes what the extension can offer (`docs/share.md` §3): each gateway's id and name, its
    /// profiles in the New Chat menu's order, and its five most recent chats. No address, key or
    /// message text goes in. Called when a gateway's roster connects and when its profiles or
    /// chats change.
    func writeSnapshot() {
        guard let defaults else { return }
        var gateways: [ShareSnapshot.Gateway] = []
        for bot in app.bots {
            guard let workspace = app.workspaces[bot.id] else { continue }
            var profiles: [ShareSnapshot.Profile] = []
            var chats: [ShareSnapshot.Chat] = []
            if let roster = workspace.roster {
                let home = bot.profileName
                let own = roster.visibleBots.filter { ProfileRows.isHome($0.name, isDefault: $0.isDefault, home: home) }
                let others = roster.visibleBots.filter { !ProfileRows.isHome($0.name, isDefault: $0.isDefault, home: home) }
                let order = ProfileRows.newChatMenuOrder((own + others).map(\.name), rows: workspace.sessions, home: home)
                profiles = order.map { name in
                    ShareSnapshot.Profile(name: name, isHome: ProfileRows.isHome(name, home: home))
                }
                for botProfile in roster.visibleBots {
                    guard let chat = botProfile.canonicalSession?.resolvedID ?? botProfile.canonicalSession?.id else { continue }
                    chats.append(ShareSnapshot.Chat(
                        id: botProfile.name,
                        title: botProfile.title,
                        profile: ProfileRows.isHome(botProfile.name, isDefault: botProfile.isDefault, home: home) ? nil : botProfile.name,
                        isBotChat: true,
                        lastActive: workspace.session(forKey: chat)?.lastActive
                    ))
                }
            } else {
                profiles = [ShareSnapshot.Profile(name: bot.profileName ?? "default", isHome: true)]
            }
            let recent = workspace.inboxSessions
                .filter { !$0.archived }
                .prefix(ShareSnapshot.recentSessionCount(botChats: chats.count))
                .map { session in
                    ShareSnapshot.Chat(
                        id: session.stableID,
                        title: session.title ?? session.preview ?? String(localized: "Untitled chat"),
                        profile: ProfileRows.isHome(session.profile, isDefault: session.isDefaultProfile, home: bot.profileName) ? nil : session.profile,
                        isBotChat: false,
                        lastActive: session.lastActive
                    )
                }
            chats.append(contentsOf: recent)
            gateways.append(ShareSnapshot.Gateway(
                id: bot.id,
                name: bot.name,
                homeProfile: bot.profileName,
                lastShareProfile: ShareSnapshotStore.lastShareProfile(for: bot.id, in: defaults),
                profiles: profiles,
                recentChats: chats
            ))
        }
        let snapshot = ShareSnapshot(
            writtenAt: Date(),
            appBuild: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
            gateways: gateways
        )
        do {
            try ShareSnapshotStore.write(snapshot, to: defaults)
        } catch {
            Self.logger.error("share: the snapshot couldn't be written (\(String(describing: error), privacy: .public))")
        }
    }
}
#endif
