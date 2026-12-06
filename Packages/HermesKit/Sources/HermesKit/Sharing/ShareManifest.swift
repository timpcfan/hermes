import Foundation

/// One thing shared into the app from another app's share sheet (`docs/share.md` §2): the manifest
/// the share extension writes next to the files it copied into the App Group's inbox, and the app
/// reads back when it lands the share in the composer.
///
/// It carries what the person chose in the extension and nothing else: no gateway address, no key,
/// no message text from any chat. A note is what the person typed for this share, so it is here.
/// The extension writes a share that goes into a new chat or into the picked profile's Bot Chat;
/// see `Destination` for the case it no longer writes but still reads.
public struct ShareManifest: Codable, Equatable, Sendable {
    /// The format's version: a manifest written by a newer extension may name fields this build
    /// doesn't know, so the app refuses it rather than landing half of it.
    public static let currentVersion = 1

    public var version: Int
    public var inbox: String
    public var writtenAt: Date
    /// The build of the app that owns the extension (`CFBundleVersion`), for a bug report.
    public var extensionBuild: String?
    /// The gateway the person picked, by the app's id for it (`BotConfiguration.id`).
    public var gateway: UUID
    /// The profile the person picked, or nil for the gateway's own.
    public var profile: String?
    public var destination: Destination
    /// What the person typed in the extension's note field, empty when they left it blank.
    public var note: String
    public var items: [Item]
    /// Whether the extension got the app to open at the share (`extensionContext.open`, else the
    /// host app's `UIApplication`). The extension writes the manifest before it tries, and again
    /// once it knows, so this is nil until then. It is a record for a bug report: nothing in the app
    /// reads it to decide what to do.
    public var openedApp: Bool?

    public init(
        version: Int = ShareManifest.currentVersion,
        inbox: String,
        writtenAt: Date,
        extensionBuild: String? = nil,
        gateway: UUID,
        profile: String?,
        destination: Destination = .newChat,
        note: String = "",
        items: [Item] = [],
        openedApp: Bool? = nil
    ) {
        self.version = version
        self.inbox = inbox
        self.writtenAt = writtenAt
        self.extensionBuild = extensionBuild
        self.gateway = gateway
        self.profile = profile
        self.destination = destination
        self.note = note
        self.items = items
        self.openedApp = openedApp
    }

    /// Where the share goes: a new chat, or the Bot Chat of the profile the person picked.
    ///
    /// The extension writes `.newChat` and `.botChat`. `.session` is read, never written: there is
    /// no list to pick a chat from any more, but a share saved by an earlier build may still name
    /// one, and dropping the case would make that manifest fail to decode and leave its share
    /// stuck in the inbox for good. It is kept for that and nothing else; there is no way to make
    /// one any more.
    public enum Destination: Codable, Hashable, Sendable {
        case newChat
        /// A chat from the gateway's list, by its key in the app (`HermesSession.stableID`).
        case session(String)
        /// A Bot's own chat, by profile name. Its profile is that Bot's, whatever the Profile row said.
        case botChat(String)
    }

    /// One shared thing.
    public enum Item: Codable, Hashable, Sendable {
        /// A file copied into the inbox, by the name it was stored under. `kind` says what it is to
        /// the app: an image becomes an image attachment, a PDF and anything else a file.
        case file(StoredFile)
        /// A link shared from a browser or another app; it goes into the field as text.
        case link(String)
        /// Plain text shared from another app; it goes into the field as text.
        case text(String)

        public struct StoredFile: Codable, Hashable, Sendable {
            /// The name shown in the composer and sent to Hermes.
            public var name: String
            /// The name the file has inside the inbox folder; unique within it, so two files
            /// shared under one name both stay.
            public var storedName: String
            /// Its size in bytes, nil when the system didn't give one (a folder).
            public var size: Int?
            public var kind: Kind

            public init(name: String, storedName: String, size: Int?, kind: Kind) {
                self.name = name
                self.storedName = storedName
                self.size = size
                self.kind = kind
            }

            public enum Kind: String, Codable, Equatable, Sendable {
                case image, pdf, file
            }
        }
    }

    /// The links and texts as the field's text, in the order they were shared, one per line.
    /// Empty when the share is only files.
    public var text: String {
        items.compactMap { item in
            switch item {
            case .file: nil
            case .link(let url): url
            case .text(let text): text
            }
        }
        .filter { !$0.isEmpty }
        .joined(separator: "\n")
    }

    /// What goes into the composer's field: the note the person typed, then the links and texts.
    /// Empty when the share is only files and has no note.
    public var fieldText: String {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return [note, text].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// How many files the share carries, for the line above the composer.
    public var fileCount: Int {
        items.filter { if case .file = $0 { true } else { false } }.count
    }

    /// Whether the share has anything to put in the composer.
    public var isEmpty: Bool {
        items.isEmpty && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// What the manifest's file names may not be: a path, or a name the file system treats as
    /// special. A shared file's name comes from another app, so it is checked before it is used to
    /// build a path in the inbox.
    public static func isSafeFileName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 255, !name.hasPrefix(".") else { return false }
        guard !name.contains("/"), !name.contains("\u{0}"), !name.contains(":") else { return false }
        return name != "manifest.json"
    }

    /// Decodes a manifest, refusing one that isn't this version's, names another inbox, or holds a
    /// stored file name that isn't a plain file name.
    public static func decode(_ data: Data, inbox: String) throws -> ShareManifest {
        let manifest: ShareManifest
        do {
            manifest = try JSONDecoder().decode(ShareManifest.self, from: data)
        } catch {
            throw ShareInbox.Failure.badManifest
        }
        guard manifest.version == currentVersion, manifest.inbox == inbox else { throw ShareInbox.Failure.badManifest }
        for item in manifest.items {
            if case .file(let file) = item, !isSafeFileName(file.storedName) || !isSafeFileName(file.name) {
                throw ShareInbox.Failure.badManifest
            }
        }
        return manifest
    }

    public func encoded() throws -> Data {
        try JSONEncoder().encode(self)
    }
}
