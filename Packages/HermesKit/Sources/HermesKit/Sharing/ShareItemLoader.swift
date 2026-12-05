import Foundation
import UniformTypeIdentifiers

/// Reads what the share sheet handed over into the App Group's inbox (`docs/share.md` §2): each
/// provider's file is copied in, its link or text is read as words. `ShareItemType` decides what to
/// ask for; this does the asking.
///
/// Everything here is `nonisolated`: `NSItemProvider` answers on its own queue
/// (`com.apple.Foundation.NSItemProvider-callback-queue`), where main-actor code traps. A file
/// representation only exists while its callback runs, so it is copied inside the callback, file to
/// file — a 20 MB share never sits in memory.
public nonisolated enum ShareItemLoader {
    /// The providers the share sheet handed over, carried across `await`: `NSItemProvider` isn't
    /// `Sendable`, and each one is only ever loaded from here.
    public struct Providers: @unchecked Sendable {
        public let values: [NSItemProvider]

        public init(_ values: [NSItemProvider]) {
            self.values = values
        }
    }

    /// One thing the share sheet handed over, as the extension lists it and as the manifest holds it.
    public struct Loaded: Equatable, Sendable {
        /// The name it is shown under.
        public var name: String
        /// The line under the name: its size and what it is, or why it wasn't added.
        public var detail: String
        /// Whether the extension could take it.
        public var isAdded: Bool
        /// What the manifest lists; empty when it wasn't added.
        public var items: [ShareManifest.Item]
        /// The name it was stored under in the folder, when it is a file that was copied.
        public var storedName: String?

        public init(name: String, detail: String, isAdded: Bool, items: [ShareManifest.Item] = [], storedName: String? = nil) {
            self.name = name
            self.detail = detail
            self.isAdded = isAdded
            self.items = items
            self.storedName = storedName
        }

        /// The row's glyph: the SF Symbol for what it is.
        public var symbol: String {
            for item in items {
                if case .file(let file) = item {
                    return switch file.kind {
                    case .image: "photo"
                    case .pdf: "doc.richtext.fill"
                    case .file: "doc"
                    }
                }
            }
            return items.contains { if case .link = $0 { true } else { false } } ? "link" : "text.alignleft"
        }
    }

    /// Reads every provider into `folder`, in order, calling `loaded` on the main actor as each one
    /// lands so the list shows its rows as they come. Two files shared under one name both stay.
    public static func load(
        _ providers: Providers,
        into folder: URL,
        loaded: @MainActor @Sendable (Int, Loaded) -> Void
    ) async -> [Loaded] {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var taken = Set<String>()
        var results: [Loaded] = []
        for (index, provider) in providers.values.enumerated() {
            let item = await load(Provider(value: provider), into: folder, taken: taken)
            if let storedName = item.storedName { taken.insert(storedName) }
            results.append(item)
            await loaded(index, item)
        }
        return results
    }

    /// What a provider offers, without reading it: the row's glyph and name while its file is copied.
    public static func offered(_ provider: NSItemProvider) -> ShareItemType.Offered {
        ShareItemType.offered(provider.registeredTypeIdentifiers, conforms: conformances)
    }

    /// The row's glyph for something a provider offers.
    public static func symbol(for offered: ShareItemType.Offered) -> String {
        switch offered {
        case .file(let identifier):
            switch ShareItemType.kind(of: identifier, conforms: conforms) {
            case .image: "photo"
            case .pdf: "doc.richtext.fill"
            case .file: "doc"
            }
        case .address: "folder"
        case .link: "link"
        case .text: "text.alignleft"
        case .unreadable: "doc.questionmark"
        }
    }

    // MARK: One provider

    /// A provider carried across `await`, with the name it suggests for its file.
    private struct Provider: @unchecked Sendable {
        let value: NSItemProvider
        var suggestedName: String? { value.suggestedName }
    }

    private static func load(_ provider: Provider, into folder: URL, taken: Set<String>) async -> Loaded {
        switch ShareItemType.offered(provider.value.registeredTypeIdentifiers, conforms: conformances) {
        case .file(let identifier):
            return await copyFile(provider, identifier: identifier, into: folder, taken: taken)
        case .address:
            return await copyAddress(provider, into: folder, taken: taken)
        case .link(let identifier, let text):
            guard let link = await read(provider, identifier), !link.isEmpty else { return unreadable }
            var items: [ShareManifest.Item] = [.link(link)]
            // The text that goes with a link (a page's title) is kept only when it says something
            // the address doesn't.
            var title: String?
            if let text, let extra = await read(provider, text), !extra.isEmpty, extra != link {
                items.append(.text(extra))
                title = extra
            }
            return Loaded(name: link, detail: title ?? String(localized: "Link"), isAdded: true, items: items)
        case .text(let identifier):
            guard let text = await read(provider, identifier)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return unreadable }
            return Loaded(name: ShareItemType.headline(text), detail: String(localized: "Text"), isAdded: true, items: [.text(text)])
        case .unreadable:
            return unreadable
        }
    }

    // MARK: Files

    /// Copies the file the provider hands over for `identifier`. The copy is made in the provider's
    /// own callback, the only place the representation exists.
    private static func copyFile(_ provider: Provider, identifier: String, into folder: URL, taken: Set<String>) async -> Loaded {
        await withCheckedContinuation { continuation in
            provider.value.loadFileRepresentation(forTypeIdentifier: identifier) { url, _ in
                guard let url else {
                    continuation.resume(returning: unreadable)
                    return
                }
                continuation.resume(returning: store(url, suggested: provider.suggestedName, type: identifier, into: folder, taken: taken))
            }
        }
    }

    /// Copies what a provider offers only as an address: a folder or a package, which has no type
    /// for its bytes. The app zips it as it does a picked folder.
    ///
    /// The address comes as an object first. Asked for as a file, `public.file-url` hands over a
    /// bookmark (a few hundred bytes naming the file) rather than the file, so that is the fallback
    /// and only a real file is taken from it.
    private static func copyAddress(_ provider: Provider, into folder: URL, taken: Set<String>) async -> Loaded {
        let addressed: Loaded? = await withCheckedContinuation { continuation in
            _ = provider.value.loadObject(ofClass: URL.self) { url, _ in
                guard let url else {
                    continuation.resume(returning: nil)
                    return
                }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                continuation.resume(returning: addressable(url).map { store($0, suggested: provider.suggestedName, type: nil, into: folder, taken: taken) })
            }
        }
        if let addressed { return addressed }
        return await withCheckedContinuation { continuation in
            provider.value.loadFileRepresentation(forTypeIdentifier: ShareItemType.fileURL) { url, _ in
                guard let url, let address = addressable(url) else {
                    continuation.resume(returning: unreadable)
                    return
                }
                continuation.resume(returning: store(address, suggested: provider.suggestedName, type: nil, into: folder, taken: taken))
            }
        }
    }

    /// The address itself when it names a folder, or a file that isn't a bookmark standing in for
    /// one; nil when there is nothing to copy.
    private static func addressable(_ url: URL) -> URL? {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey]) else { return nil }
        if values.isDirectory == true { return url }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let header = (try? handle.read(upToCount: 8)) ?? Data()
        return ShareItemType.isAddress(header: header) ? nil : url
    }

    /// Copies one file or folder into the inbox under a name nothing else in `taken` uses. A file
    /// over the app's limit is listed and left out.
    private static func store(_ url: URL, suggested: String?, type: String?, into folder: URL, taken: Set<String>) -> Loaded {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        let isFolder = values?.isDirectory == true
        // A folder's size isn't known until the app has zipped it, so it goes as it is.
        let size = isFolder ? nil : values?.fileSize
        let kind = type.map { ShareItemType.kind(of: $0, conforms: conforms) } ?? .file
        let name = ShareItemType.displayName(suggested: suggested, fileName: url.lastPathComponent, type: type, isFolder: isFolder)
        let overLimit = ShareInbox.isOverLimit(size)
        let detail = ShareItemType.detail(size: size, kind: kind, isOverLimit: overLimit, isFolder: isFolder)
        guard !overLimit else { return Loaded(name: name, detail: detail, isAdded: false) }
        let storedName = ShareInbox.storedName(for: name, taken: taken)
        do {
            try FileManager.default.copyItem(at: url, to: folder.appending(path: storedName))
        } catch {
            return Loaded(name: name, detail: String(localized: "Couldn't be copied"), isAdded: false)
        }
        let file = ShareManifest.Item.StoredFile(name: name, storedName: storedName, size: size, kind: kind)
        return Loaded(name: name, detail: detail, isAdded: true, items: [.file(file)], storedName: storedName)
    }

    // MARK: Links and text

    /// A link or text as a string, read inside the provider's own callback: `loadItem` answers with
    /// a value that can't cross to another isolation domain.
    private static func read(_ provider: Provider, _ identifier: String) async -> String? {
        await withCheckedContinuation { continuation in
            provider.value.loadItem(forTypeIdentifier: identifier, options: nil) { value, _ in
                switch value {
                case let url as URL: continuation.resume(returning: url.absoluteString)
                case let text as String: continuation.resume(returning: text)
                case let data as Data: continuation.resume(returning: String(data: data, encoding: .utf8))
                default: continuation.resume(returning: nil)
                }
            }
        }
    }

    // MARK: Types

    private static var unreadable: Loaded {
        Loaded(name: String(localized: "Couldn't be read"), detail: String(localized: "Not added"), isAdded: false)
    }

    /// What one type identifier conforms to, as `UTType` answers it.
    static func conformances(_ identifier: String) -> ShareItemType.Conformances {
        guard let type = UTType(identifier) else { return .init(data: false, url: false, text: false) }
        return .init(data: type.conforms(to: .data), url: type.conforms(to: .url), text: type.conforms(to: .text))
    }

    /// Whether one type identifier conforms to another.
    static func conforms(_ identifier: String, to type: String) -> Bool {
        guard let type = UTType(type), let identifier = UTType(identifier) else { return false }
        return identifier.conforms(to: type)
    }
}
