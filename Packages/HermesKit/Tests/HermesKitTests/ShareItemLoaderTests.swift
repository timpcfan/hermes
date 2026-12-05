import Foundation
import Testing
import UniformTypeIdentifiers
@testable import HermesKit

/// Reading what the share sheet handed over (`docs/share.md` §2), against real `NSItemProvider`s
/// built from files on disk, which register the types the Files app does.
@Suite("Share item loading")
struct ShareItemLoaderTests {
    /// A throwaway folder with files in it, standing in for the App Group's inbox.
    private struct Folder {
        let root: URL

        init() throws {
            root = FileManager.default.temporaryDirectory.appending(path: "ShareItemLoaderTests-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        func url(_ name: String) -> URL { root.appending(path: name) }

        func write(_ text: String, to name: String) throws {
            try Data(text.utf8).write(to: url(name))
        }

        func write(bytes: Int, to name: String) throws {
            try Data(count: bytes).write(to: url(name))
        }

        func cleanUp() { try? FileManager.default.removeItem(at: root) }
    }

    /// A provider for a file on disk. On the Mac it suggests no name and hands the file over under
    /// a generic one ("text.txt", "MacBinary archive.bin"), so `named` is what Files and Photos
    /// give: the file's own name.
    private func provider(_ url: URL, named name: String? = nil) throws -> NSItemProvider {
        let provider = try #require(NSItemProvider(contentsOf: url))
        provider.suggestedName = name ?? url.lastPathComponent
        return provider
    }

    private func load(_ provider: NSItemProvider, into folder: URL, taken: Set<String> = []) async -> ShareItemLoader.Loaded {
        await ShareItemLoader.load(ShareItemLoader.Providers([provider]), into: folder) { _, _ in }[0]
    }

    // MARK: Files

    @Test func aFileIsCopiedUnderItsOwnNameNotTheBookmarks() async throws {
        let folder = try Folder()
        defer { folder.cleanUp() }
        try folder.write("hello", to: "note.txt")
        let loaded = await load(try provider(folder.url("note.txt")), into: folder.url("inbox"))
        #expect(loaded.isAdded)
        #expect(loaded.name == "note.txt")
        #expect(loaded.storedName == "note.txt")
        #expect(loaded.items == [.file(.init(name: "note.txt", storedName: "note.txt", size: 5, kind: .file))])
        // The file's bytes, not the address `public.file-url` hands over in its place.
        #expect(try Data(contentsOf: folder.url("inbox/note.txt")) == Data("hello".utf8))
    }

    @Test func aProviderWithNoNameToSuggestHandsOverWhatItCan() async throws {
        // The Mac's own provider: no suggested name, and a generic file name for what it gives.
        let folder = try Folder()
        defer { folder.cleanUp() }
        try folder.write("hello", to: "note.txt")
        let loaded = await load(try #require(NSItemProvider(contentsOf: folder.url("note.txt"))), into: folder.url("inbox"))
        #expect(loaded.isAdded)
        #expect(loaded.name == "text.txt")
        #expect(try Data(contentsOf: folder.url("inbox/text.txt")) == Data("hello".utf8))
    }

    @Test func aTextFileIsStillTheFile() async throws {
        // A provider that hands over a file gives it for every type it conforms to, `public.plain-text`
        // included; asked for the text type, a file still comes back as a file.
        let folder = try Folder()
        defer { folder.cleanUp() }
        try folder.write("words", to: "note.txt")
        let loaded = await load(try provider(folder.url("note.txt")), into: folder.url("inbox"))
        #expect(loaded.items.first == .file(.init(name: "note.txt", storedName: "note.txt", size: 5, kind: .file)))
    }

    @Test func theNameTheProviderSuggestsWinsOverTheFilesOwn() async throws {
        // Photos suggests "IMG_2041" for a temporary file of its own, and the system hands the file
        // over under that name with the type's extension.
        let folder = try Folder()
        defer { folder.cleanUp() }
        try folder.write("x", to: "Image-12345.jpg")
        let loaded = await load(try provider(folder.url("Image-12345.jpg"), named: "IMG_2041"), into: folder.url("inbox"))
        #expect(loaded.name == "IMG_2041.jpeg")
        #expect(loaded.storedName == "IMG_2041.jpeg")
        #expect(try Data(contentsOf: folder.url("inbox/IMG_2041.jpeg")) == Data("x".utf8))
    }

    @Test func aPDFFileIsAPDFAndAnImageFileIsAnImage() async throws {
        let folder = try Folder()
        defer { folder.cleanUp() }
        try folder.write("%PDF-1.4", to: "report.pdf")
        try folder.write(bytes: 16, to: "photo.jpeg")
        let pdf = await load(try provider(folder.url("report.pdf")), into: folder.url("inbox"))
        #expect(pdf.items.first == .file(.init(name: "report.pdf", storedName: "report.pdf", size: 8, kind: .pdf)))
        #expect(pdf.symbol == "doc.richtext.fill")
        let image = await load(try provider(folder.url("photo.jpeg")), into: folder.url("inbox"))
        #expect(image.items.first == .file(.init(name: "photo.jpeg", storedName: "photo.jpeg", size: 16, kind: .image)))
        #expect(image.symbol == "photo")
    }

    @Test func aFileOverTwentyMegabytesIsListedAndLeftOut() async throws {
        let folder = try Folder()
        defer { folder.cleanUp() }
        try folder.write(bytes: ShareInbox.sizeLimit + 1, to: "big.bin")
        let loaded = await load(try provider(folder.url("big.bin")), into: folder.url("inbox"))
        #expect(!loaded.isAdded)
        #expect(loaded.items.isEmpty)
        #expect(loaded.name == "big.bin")
        #expect(loaded.detail == "20 MB · Over 20 MB, not added")
        #expect(!FileManager.default.fileExists(atPath: folder.url("inbox/big.bin").path(percentEncoded: false)))
    }

    @Test func aFileOfExactlyTwentyMegabytesIsCopied() async throws {
        let folder = try Folder()
        defer { folder.cleanUp() }
        try folder.write(bytes: ShareInbox.sizeLimit, to: "big.bin")
        let loaded = await load(try provider(folder.url("big.bin")), into: folder.url("inbox"))
        #expect(loaded.isAdded)
        #expect(loaded.detail == "20 MB · File")
    }

    @Test func twoFilesSharedUnderOneNameBothStay() async throws {
        let folder = try Folder()
        defer { folder.cleanUp() }
        try FileManager.default.createDirectory(at: folder.url("a"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder.url("b"), withIntermediateDirectories: true)
        try folder.write("one", to: "a/note.txt")
        try folder.write("two", to: "b/note.txt")
        // Both under the one name they share, as two shares from the same file would be.
        let loaded = await ShareItemLoader.load(
            ShareItemLoader.Providers([try provider(folder.url("a/note.txt"), named: "note.txt"), try provider(folder.url("b/note.txt"), named: "note.txt")]),
            into: folder.url("inbox")
        ) { _, _ in }
        #expect(loaded.map(\.storedName) == ["note.txt", "note 2.txt"])
        #expect(try Data(contentsOf: folder.url("inbox/note.txt")) == Data("one".utf8))
        #expect(try Data(contentsOf: folder.url("inbox/note 2.txt")) == Data("two".utf8))
    }

    @Test func eachRowLandsAsItIsRead() async throws {
        let folder = try Folder()
        defer { folder.cleanUp() }
        try folder.write("one", to: "a.txt")
        try folder.write("two", to: "b.txt")
        let seen = Recorder()
        _ = await ShareItemLoader.load(
            ShareItemLoader.Providers([try provider(folder.url("a.txt")), try provider(folder.url("b.txt"))]),
            into: folder.url("inbox")
        ) { index, item in seen.record(index: index, name: item.name) }
        #expect(await seen.entries == [0: "a.txt", 1: "b.txt"])
    }

    // MARK: Folders

    @Test func aFolderIsCopiedAsAFolderUnderTheNameItWillBeZippedTo() async throws {
        let folder = try Folder()
        defer { folder.cleanUp() }
        try FileManager.default.createDirectory(at: folder.url("trip/notes"), withIntermediateDirectories: true)
        try folder.write("x", to: "trip/notes/a.txt")
        let loaded = await load(try provider(folder.url("trip")), into: folder.url("inbox"))
        #expect(loaded.isAdded)
        #expect(loaded.name == "trip.zip")
        #expect(loaded.detail == "Folder")
        // The folder itself, with its contents: the app zips it as it does a picked folder. Not the
        // address `public.file-url` hands over in its place.
        #expect(FileManager.default.fileExists(atPath: folder.url("inbox/trip.zip/notes/a.txt").path(percentEncoded: false)))
        #expect(loaded.items.first == .file(.init(name: "trip.zip", storedName: "trip.zip", size: nil, kind: .file)))
    }

    // MARK: Links and text

    @Test func aLinkIsReadWithTheTextThatGoesWithIt() async throws {
        let folder = try Folder()
        defer { folder.cleanUp() }
        let provider = NSItemProvider()
        provider.registerItem(forTypeIdentifier: UTType.url.identifier) { completion, _, _ in
            completion?(URL(string: "https://example.com/page") as NSURL?, nil)
        }
        provider.registerItem(forTypeIdentifier: UTType.plainText.identifier) { completion, _, _ in
            completion?("A page title" as NSString, nil)
        }
        let loaded = await load(provider, into: folder.url("inbox"))
        #expect(loaded.isAdded)
        #expect(loaded.name == "https://example.com/page")
        #expect(loaded.detail == "A page title")
        #expect(loaded.items == [.link("https://example.com/page"), .text("A page title")])
        #expect(loaded.symbol == "link")
    }

    @Test func aLinkWithNoTextOfItsOwnIsJustTheLink() async throws {
        let folder = try Folder()
        defer { folder.cleanUp() }
        let provider = NSItemProvider()
        provider.registerItem(forTypeIdentifier: UTType.url.identifier) { completion, _, _ in
            completion?(URL(string: "https://example.com/") as NSURL?, nil)
        }
        let loaded = await load(provider, into: folder.url("inbox"))
        #expect(loaded.items == [.link("https://example.com/")])
        #expect(loaded.detail == "Link")
    }

    @Test func textIsReadAsWords() async throws {
        let folder = try Folder()
        defer { folder.cleanUp() }
        let provider = NSItemProvider()
        provider.registerItem(forTypeIdentifier: UTType.plainText.identifier) { completion, _, _ in
            completion?("First line\nsecond line" as NSString, nil)
        }
        let loaded = await load(provider, into: folder.url("inbox"))
        #expect(loaded.isAdded)
        #expect(loaded.name == "First line")
        #expect(loaded.detail == "Text")
        #expect(loaded.items == [.text("First line\nsecond line")])
        #expect(loaded.symbol == "text.alignleft")
    }

    @Test func blankTextIsNotAShare() async throws {
        let folder = try Folder()
        defer { folder.cleanUp() }
        let provider = NSItemProvider()
        provider.registerItem(forTypeIdentifier: UTType.plainText.identifier) { completion, _, _ in
            completion?("   \n " as NSString, nil)
        }
        #expect(!(await load(provider, into: folder.url("inbox"))).isAdded)
    }

    @Test func somethingTheExtensionCannotReadIsListedAndLeftOut() async throws {
        let folder = try Folder()
        defer { folder.cleanUp() }
        let loaded = await load(NSItemProvider(), into: folder.url("inbox"))
        #expect(!loaded.isAdded)
        #expect(loaded.items.isEmpty)
    }

    // MARK: What a provider offers

    @Test func aFilesProviderOffersItsFileAndNotTheBookmark() throws {
        let folder = try Folder()
        defer { folder.cleanUp() }
        try folder.write("x", to: "blob.bin")
        let provider = try provider(folder.url("blob.bin"))
        #expect(ShareItemLoader.offered(provider) == .file(identifier: "com.apple.macbinary-archive"))
        #expect(ShareItemLoader.symbol(for: ShareItemLoader.offered(provider)) == "doc")
        #expect(ShareItemLoader.symbol(for: .address) == "folder")
        #expect(ShareItemLoader.symbol(for: .unreadable) == "doc.questionmark")
    }

    @Test func whatTypesConformToComesFromTheSystem() {
        #expect(ShareItemLoader.conformances("public.plain-text") == .init(data: true, url: false, text: true))
        #expect(ShareItemLoader.conformances("public.file-url").url)
        #expect(ShareItemLoader.conformances("com.adobe.pdf") == .init(data: true, url: false, text: false))
        // A type the system doesn't know isn't taken for data.
        #expect(ShareItemLoader.conformances("com.example.nothing") == .init(data: false, url: false, text: false))
        #expect(ShareItemLoader.conforms("public.jpeg", to: "public.image"))
        #expect(!ShareItemLoader.conforms("public.jpeg", to: "com.adobe.pdf"))
    }

    /// What the main-actor callback saw.
    @MainActor private final class Recorder {
        var entries: [Int: String] = [:]
        func record(index: Int, name: String) { entries[index] = name }
    }
}
