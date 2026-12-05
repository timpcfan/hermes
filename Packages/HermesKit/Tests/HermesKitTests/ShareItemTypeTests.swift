import Foundation
import Testing
@testable import HermesKit

/// How the share extension reads what the share sheet handed over (`docs/share.md` §2). The two
/// that matter: a file shared from Files registers `public.file-url` for a bookmark, so the bytes
/// come from a type that stands for the data itself; and a provider that hands over a file gives
/// it for every type the file conforms to, so a text file is read as the file it is.
@Suite("Share item types")
struct ShareItemTypeTests {
    /// What Files hands over for a 20 MB `.bin`: its own type, then the bookmark.
    private let filesProvider = ["com.apple.macbinary-archive", "public.file-url"]
    private let pdfProvider = ["com.adobe.pdf", "public.file-url"]
    private let imageProvider = ["public.jpeg", "public.file-url"]

    /// A stand-in for `UTType`'s conformance, by identifier.
    private func conforms(_ identifier: String) -> ShareItemType.Conformances {
        switch identifier {
        case "com.apple.macbinary-archive", "com.adobe.pdf", "public.jpeg", "public.png", "public.heic", "public.data":
            .init(data: true, url: false, text: false)
        case "public.url", "public.file-url":
            .init(data: true, url: true, text: false)
        case "public.plain-text", "public.utf8-plain-text", "public.html":
            .init(data: true, url: false, text: true)
        case "public.folder", "com.apple.keynote.key", "public.item":
            .init(data: false, url: false, text: false)
        default:
            .init(data: true, url: false, text: false)
        }
    }

    private func offered(_ identifiers: [String]) -> ShareItemType.Offered {
        ShareItemType.offered(identifiers, conforms: conforms)
    }

    // MARK: Files

    @Test func aFilesFileIsReadFromItsOwnTypeNotTheBookmark() {
        #expect(offered(filesProvider) == .file(identifier: "com.apple.macbinary-archive"))
        #expect(offered(pdfProvider) == .file(identifier: "com.adobe.pdf"))
        #expect(offered(imageProvider) == .file(identifier: "public.jpeg"))
    }

    @Test func aTextFileIsStillTheFile() {
        // Files gives the file for every type it conforms to; asking for its text would hand over
        // the words, and the file would never reach the composer.
        let provider = ["public.plain-text", "public.file-url"]
        #expect(offered(provider) == .file(identifier: "public.plain-text"))
        #expect(offered(["public.html", "public.file-url"]) == .file(identifier: "public.html"))
    }

    @Test func aFolderIsHandedOverAsItsAddress() {
        // A folder or package has no type for its bytes: the extension copies the address and the
        // app zips it as it does a picked folder.
        #expect(offered(["public.folder", "public.file-url"]) == .address)
        #expect(offered(["com.apple.keynote.key", "public.file-url"]) == .address)
    }

    @Test func aProviderOfferingOnlyTheBookmarkHasNoFileToRead() {
        #expect(offered(["public.file-url"]) == .address)
        #expect(offered([]) == .unreadable)
    }

    @Test func theBookmarkTypeIsNeverReadAsTheFileWhateverItConformsTo() {
        // Whatever a provider's own conformance claims for `public.file-url`, that type hands over
        // an address, not bytes.
        let claimsData = ShareItemType.offered(["public.file-url", "com.example.thing"]) { _ in .init(data: true, url: false, text: false) }
        #expect(claimsData == .file(identifier: "com.example.thing"))
        #expect(ShareItemType.offered(["public.file-url"]) { _ in .init(data: true, url: false, text: false) } == .address)
    }

    @Test func anObjectThatIsNotTextIsStillAFile() {
        // A provider that makes the data itself rather than a file on disk (a photo's bytes).
        #expect(offered(["public.jpeg"]) == .file(identifier: "public.jpeg"))
        #expect(offered(["com.adobe.pdf"]) == .file(identifier: "com.adobe.pdf"))
    }

    // MARK: Links and text

    @Test func aLinkIsReadFromTheURLTypeWithTheTextThatGoesWithIt() {
        // A browser's share: the page's address and its title.
        #expect(offered(["public.url", "public.plain-text"]) == .link(identifier: "public.url", text: "public.plain-text"))
        #expect(offered(["public.url"]) == .link(identifier: "public.url", text: nil))
    }

    @Test func aTypeThatConformsToURLIsALinkToo() {
        // The identifier isn't a known URL type but its own conformance says it is one.
        let offered = ShareItemType.offered(["com.example.weblink"]) { _ in .init(data: true, url: true, text: false) }
        #expect(offered == .link(identifier: "com.example.weblink", text: nil))
    }

    @Test func textIsReadFromTheTextType() {
        #expect(offered(["public.plain-text"]) == .text(identifier: "public.plain-text"))
        #expect(offered(["public.utf8-plain-text"]) == .text(identifier: "public.utf8-plain-text"))
    }

    @Test func aPageSharedAsDataAndTextIsTakenAsText() {
        // A page shared from a browser with no address: the extension takes its words, it doesn't
        // fetch the page.
        #expect(offered(["public.html"]) == .text(identifier: "public.html"))
    }

    @Test func aProviderThatOffersNothingTheExtensionReadsIsUnreadable() {
        #expect(offered(["public.folder"]) == .unreadable)
        #expect(offered(["public.item"]) == .unreadable)
    }

    // MARK: Kinds

    @Test func aFileIsAnImageAPDFOrAnyOtherFile() {
        // `conforms` here answers whether the identifier conforms to the named type.
        let isType = { (identifier: String, type: String) in
            (identifier == "public.jpeg" && type == "public.image") || (identifier == "com.adobe.pdf" && type == "com.adobe.pdf")
        }
        #expect(ShareItemType.kind(of: "public.jpeg", conforms: isType) == .image)
        #expect(ShareItemType.kind(of: "com.adobe.pdf", conforms: isType) == .pdf)
        #expect(ShareItemType.kind(of: "com.apple.macbinary-archive", conforms: { _, _ in false }) == .file)
    }

    // MARK: The lines a row shows

    @Test func aRowShowsItsSizeAndWhatItIs() {
        #expect(ShareItemType.detail(size: 3_200_000, kind: .pdf, isOverLimit: false) == "3.1 MB · PDF")
        #expect(ShareItemType.detail(size: 1_800_000, kind: .image, isOverLimit: false) == "1.7 MB · Image")
        #expect(ShareItemType.detail(size: 1_800_000, kind: .file, isOverLimit: false) == "1.7 MB · File")
        #expect(ShareItemType.detail(size: nil, kind: .file, isOverLimit: false) == "Unknown size · File")
        #expect(ShareItemType.detail(size: nil, kind: .file, isOverLimit: false, isFolder: true) == "Folder")
    }

    @Test func aRowOverTheLimitSaysWhyItWasNotAdded() {
        let detail = ShareItemType.detail(size: 48 * 1024 * 1024, kind: .file, isOverLimit: true)
        #expect(detail == "48 MB · Over 20 MB, not added")
    }

    @Test func aSizeIsShownTheWayThePersonReadsIt() {
        // The limit's own copy says 20 MB, so a size shown next to it counts the same way.
        #expect(ShareItemType.sizeText(20 * 1024 * 1024) == "20 MB")
        #expect(ShareItemType.sizeText(48 * 1024 * 1024) == "48 MB")
        #expect(ShareItemType.sizeText(1_536) == "2 KB")
        #expect(ShareItemType.sizeText(512) == "512 bytes")
    }
}
