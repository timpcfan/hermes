import Foundation

/// How the share extension reads what the share sheet handed over (`docs/share.md` §2). The picking
/// is worked out here, away from UIKit, so it can be tested; the extension does the loading.
///
/// Two things it has to get right:
///
/// - A file shared from Files registers `public.file-url` for a **bookmark** (a few hundred bytes
///   naming the file's address), not the file. Its bytes come from a type that stands for the data
///   itself.
/// - A provider that hands over a file (it registers `public.file-url`) gives that file for every
///   type the file conforms to, a `.txt` included, so a text file is read as the file it is. A
///   provider that makes an object instead — a browser's page, a note — has no file to copy: its
///   link and its text go into the composer's field as words.
public enum ShareItemType {
    /// What one shared thing is, and the type to read it from.
    public enum Offered: Equatable, Sendable {
        /// A file. Its bytes are handed over as a file URL for `identifier`, which the extension
        /// copies into the inbox.
        case file(identifier: String)
        /// A link to read from `identifier`, with the text that goes with it (a page's title, a
        /// selection) when the provider offers one. Both go into the field as text.
        case link(identifier: String, text: String?)
        /// Plain text to read from `identifier`.
        case text(identifier: String)
        /// A file whose provider has no type for its bytes: a folder or a package, which is handed
        /// over as its address (`public.file-url` as an object) rather than as data.
        case address
        /// Nothing the extension can read.
        case unreadable
    }

    /// What one type identifier conforms to, as `UTType` answers it.
    public struct Conformances: Equatable, Sendable {
        public var data: Bool
        public var url: Bool
        public var text: Bool

        public init(data: Bool, url: Bool, text: Bool) {
            self.data = data
            self.url = url
            self.text = text
        }
    }

    /// The type identifiers `NSItemProvider` always answers with, which the share sheet's own
    /// representation types are checked against.
    public static let fileURL = "public.file-url"
    public static let url = "public.url"

    /// The identifiers that stand for a URL, whatever their own conformance says: a provider that
    /// registers `public.url` hands over a URL, and `public.file-url` hands over a file's address.
    static let urlIdentifiers: Set<String> = [fileURL, url]

    /// What a provider's registered type identifiers mean, in the order the extension reads them.
    ///
    /// A file is always the thing when there is one: a provider that hands over a file gives it for
    /// any type the file conforms to; one that makes an object does so only for a type that isn't
    /// text (a photo, a document), since every text type is also data and a provider offering both
    /// text and data is offering words. Otherwise it is a link, with whatever text goes with it, or
    /// text alone.
    public static func offered(
        _ identifiers: [String],
        conforms: (String) -> Conformances
    ) -> Offered {
        let kinds = Dictionary(identifiers.map { ($0, conforms($0)) }, uniquingKeysWith: { first, _ in first })
        let isFile = identifiers.contains(fileURL)
        let data = identifiers.filter { identifier in
            guard !urlIdentifiers.contains(identifier), let kind = kinds[identifier] else { return false }
            return kind.data && !kind.url
        }
        let text = identifiers.first { identifier in
            guard let kind = kinds[identifier] else { return false }
            return kind.text && !kind.url
        }

        if isFile {
            if let identifier = data.first { return .file(identifier: identifier) }
            return .address
        }
        if let identifier = data.first(where: { kinds[$0]?.text == false }) { return .file(identifier: identifier) }
        let link = identifiers.first { $0 == url } ?? identifiers.first { kinds[$0]?.url == true }
        if let link { return .link(identifier: link, text: text) }
        if let text { return .text(identifier: text) }
        return .unreadable
    }

    /// The size, as the person reads it: "3.1 MB". It counts in the same units as the app's limit,
    /// which its own copy calls 20 MB (`FileUpload.appLimit`), so a size and the limit can be
    /// compared by eye; the system formatter's `file` style would call the limit "21 MB".
    public static func sizeText(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .binary)
    }

    /// The line under a shared file's name: its size and what it is. A file the app doesn't take
    /// says why, in the same line; a folder has no size to show until the app has zipped it
    /// (`docs/share.md` §2).
    public static func detail(
        size: Int?,
        kind: ShareManifest.Item.StoredFile.Kind,
        isOverLimit: Bool,
        isFolder: Bool = false
    ) -> String {
        if isFolder { return String(localized: "Folder") }
        let sizeText = size.map { Self.sizeText($0) } ?? String(localized: "Unknown size")
        let kindText = switch kind {
        case .image: String(localized: "Image")
        case .pdf: "PDF"
        case .file: String(localized: "File")
        }
        return isOverLimit
            ? String(localized: "\(sizeText) · Over 20 MB, not added")
            : "\(sizeText) · \(kindText)"
    }

    /// What kind of thing a shared file's type identifier is, for the manifest: an image, a PDF, or
    /// any other file. `conforms` answers whether one identifier conforms to a type.
    public static func kind(
        of identifier: String,
        conforms: (String, String) -> Bool
    ) -> ShareManifest.Item.StoredFile.Kind {
        if conforms(identifier, "public.image") { return .image }
        if conforms(identifier, "com.adobe.pdf") { return .pdf }
        return .file
    }
}
