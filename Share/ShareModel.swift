import HermesKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// What the share extension is doing (`docs/share.md` §2): reading the snapshot the app left in the
/// App Group, copying what the share sheet handed over into the inbox, and where the person says it
/// goes. It never reaches the network and holds no credential.
@MainActor
@Observable
final class ShareModel {
    /// One thing the share sheet handed over, as the list shows it.
    struct Row: Identifiable {
        let id = UUID()
        var name: String
        var detail: String
        var symbol: String
        var isAdded: Bool
        /// Still being copied.
        var isLoading: Bool
    }

    /// What the extension shows once the share is saved, instead of the form.
    enum Phase: Equatable {
        case choosing
        case saving
        /// Saved, and the system was asked to open the app. On the simulator it refuses, so this is
        /// what the person sees there.
        case saved(appOpened: Bool)
        case failed(String)
    }

    private(set) var rows: [Row] = []
    private(set) var phase: Phase = .choosing
    /// The gateways the app's snapshot offers; empty when it has none or it is too old to trust.
    private(set) var gateways: [ShareSnapshot.Gateway] = []
    var gatewayID: UUID?
    var profile: String?
    var destination: ShareManifest.Destination = .newChat
    var note = ""

    private let providers: ShareItemLoader.Providers
    private let scheme: String
    /// Asks the system to open the app; false when it won't.
    private let openApp: (URL) async -> Bool
    private let inbox = UUID().uuidString.lowercased()
    private let inboxStore: ShareInbox?
    private var items: [ShareManifest.Item] = []

    init(providers: [NSItemProvider], scheme: String, openApp: @escaping (URL) async -> Bool) {
        self.providers = ShareItemLoader.Providers(providers)
        self.scheme = scheme
        self.openApp = openApp
        let group = Bundle.main.object(forInfoDictionaryKey: "HermesAppGroup") as? String
        if let group, let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) {
            inboxStore = ShareInbox(container: container)
        } else {
            inboxStore = nil
        }
        rows = providers.map { provider in
            Row(
                name: provider.suggestedName ?? String(localized: "Attachment"),
                detail: String(localized: "Loading…"),
                symbol: ShareItemLoader.symbol(for: ShareItemLoader.offered(provider)),
                isAdded: true,
                isLoading: true
            )
        }
        let snapshot = group.flatMap { UserDefaults(suiteName: $0) }.flatMap(ShareSnapshotStore.read(from:))
        #if DEBUG
        let raw = group.flatMap { UserDefaults(suiteName: $0) }?.data(forKey: "share.snapshot")
        ShareProbe.log("snapshot: group=\(group ?? "nil") raw=\(raw?.count ?? -1) decoded=\(snapshot != nil) gateways=\(snapshot?.gateways.count ?? -1)")
        #endif
        gateways = snapshot?.offeredGateways(at: Date()) ?? []
        if let first = gateways.first {
            gatewayID = first.id
            profile = first.defaultProfile
        }
    }

    // MARK: What the picker offers

    var gateway: ShareSnapshot.Gateway? {
        gateways.first { $0.id == gatewayID }
    }

    /// The profiles in the order the app's New Chat menu shows them, the most used last. The
    /// snapshot keeps that order.
    var profiles: [ShareSnapshot.Profile] {
        gateway?.profiles ?? []
    }

    /// The name shown for a profile: its own, or the gateway's own when it names none.
    func profileName(_ profile: String?) -> String {
        ProfileRows.profileName(profile, home: gateway?.homeProfile)
    }

    /// A Bot Chat runs in that Bot's own profile, so the Profile row is fixed to it while one is
    /// picked, and shows that profile.
    var lockedProfile: String? {
        if case .botChat(let bot) = destination { return bot }
        return nil
    }

    /// Where the share goes, as the row names it.
    var destinationTitle: String {
        switch destination {
        case .newChat: String(localized: "New chat")
        case .session: String(localized: "An existing chat")
        case .botChat(let bot): bot
        }
    }

    /// The recent chat the share goes into, when it goes into one.
    var pickedChat: ShareSnapshot.Chat? {
        switch destination {
        case .session(let key): gateway?.recentChats.first { $0.id == key }
        case .botChat(let bot): gateway?.recentChats.first { $0.id == bot && $0.isBotChat }
        case .newChat: nil
        }
    }

    /// Whether the share can be saved: a gateway to send it to, something to share, and every item
    /// read.
    var canContinue: Bool {
        phase == .choosing && gateway != nil && rows.contains(where: \.isAdded) && !rows.contains(where: \.isLoading)
    }

    // MARK: Reading what was shared

    /// Copies each shared file into the inbox and reads each link and text. Rows fill in as they
    /// land, so a long list doesn't sit blank.
    func load() async {
        guard let inboxStore else {
            phase = .failed(String(localized: "Hermes can't save this share on this device."))
            return
        }
        let folder: URL
        do {
            folder = try inboxStore.begin(inbox)
        } catch {
            phase = .failed(String(localized: "Hermes can't save this share on this device."))
            return
        }
        #if DEBUG
        ShareProbe.log("load start; \(providers.values.count) item(s); footprint \(ShareProbe.footprint())")
        #endif
        let loaded = await ShareItemLoader.load(providers, into: folder) { [weak self] index, item in
            self?.rows[index] = Row(name: item.name, detail: item.detail, symbol: item.symbol, isAdded: item.isAdded, isLoading: false)
        }
        items = loaded.flatMap(\.items)
        #if DEBUG
        ShareProbe.log("load done; \(items.count) item(s) kept; footprint \(ShareProbe.footprint())")
        #endif
    }

    // MARK: Saving

    /// Writes the manifest, then asks the system to open the app. Returns whether it did; either
    /// way the share is saved and the person is told where it is.
    func save() async -> Bool {
        guard canContinue, let gateway, let inboxStore else { return false }
        phase = .saving
        // A Bot Chat is that Bot's own, whatever the Profile row said; the gateway's own profile
        // travels as nil, as it does everywhere else in the app.
        let profile = lockedProfile ?? (self.profile == gateway.homeProfile ? nil : self.profile)
        let manifest = ShareManifest(
            inbox: inbox,
            writtenAt: Date(),
            extensionBuild: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
            gateway: gateway.id,
            profile: profile,
            destination: destination,
            note: note,
            items: items
        )
        do {
            try inboxStore.finish(manifest)
        } catch {
            phase = .failed(String(localized: "Hermes couldn't save this share. Try again."))
            return false
        }
        let opened = await openApp(ShareLink(inbox: inbox).url(scheme: scheme))
        // Written again with the result, for a bug report: the app never reads it to decide what to
        // do. This goes into the share's own folder and does nothing if the app has taken it out.
        var updated = manifest
        updated.openedApp = opened
        try? inboxStore.finish(updated)
        phase = .saved(appOpened: opened)
        return opened
    }

    /// The share was cancelled: nothing is kept.
    func discard() {
        inboxStore?.remove(inbox)
    }
}
