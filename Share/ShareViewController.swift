import UIKit
import UniformTypeIdentifiers

/// P0 probe for the share extension (`docs/share.md`): the raw mechanics, before any of the sharing
/// logic exists in HermesKit. It reads the items the share sheet handed over, copies each file into
/// the App Group's `ShareInbox/<uuid>/`, writes a manifest, and asks the system to open the app.
/// It is replaced by the real extension in P2.
final class ShareViewController: UIViewController {
    private let status = UILabel()
    private let inbox = UUID().uuidString.lowercased()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        status.numberOfLines = 0
        status.textAlignment = .center
        status.text = "Sharing…"
        status.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(status)
        NSLayoutConstraint.activate([
            status.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            status.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            status.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        Task { await run() }
    }

    private func run() async {
        let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: (Bundle.main.object(forInfoDictionaryKey: "HermesAppGroup") as? String) ?? ""
        )
        ShareProbe.log("probe start; container \(container?.path ?? "none")")
        guard let container else {
            status.text = "No App Group container"
            ShareProbe.log("probe failed: no container")
            return
        }
        let directory = container.appending(path: "ShareInbox/\(inbox)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        ShareProbe.log("footprint at start \(ShareProbe.footprint())")

        var entries: [[String: Any]] = []
        let providers = (extensionContext?.inputItems as? [NSExtensionItem])?.flatMap { $0.attachments ?? [] } ?? []
        ShareProbe.log("items \(providers.count)")
        for provider in providers {
            ShareProbe.log("provider types: \(provider.registeredTypeIdentifiers.joined(separator: ", "))")
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                if let entry = await copyFile(provider, into: directory) { entries.append(entry) }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                let url = await item(provider, type: UTType.url.identifier)
                entries.append(["kind": "link", "text": url ?? ""])
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                let text = await item(provider, type: UTType.plainText.identifier)
                entries.append(["kind": "text", "text": text ?? ""])
            } else {
                entries.append(["kind": "unknown"])
            }
        }
        ShareProbe.log("footprint after copies \(ShareProbe.footprint())")

        let manifest: [String: Any] = ["inbox": inbox, "entries": entries, "writtenAt": Date().timeIntervalSince1970]
        if let data = try? JSONSerialization.data(withJSONObject: manifest) {
            try? data.write(to: directory.appending(path: "manifest.json"), options: .atomic)
        }
        status.text = "Saved \(entries.count) item(s)"

        let scheme = (Bundle.main.object(forInfoDictionaryKey: "HermesURLScheme") as? String) ?? "hermesapp"
        guard let url = URL(string: "\(scheme)://share?inbox=\(inbox)") else { return }
        ShareProbe.log("opening \(url.absoluteString)")
        let opened = await extensionContext?.open(url)
        ShareProbe.log("open returned \(opened == true)")
        // Kept up for a moment so the probe's screen can be read.
        try? await Task.sleep(for: .seconds(2))
        extensionContext?.completeRequest(returningItems: nil)
    }

    /// Copies a shared file's representation into the inbox. The bytes are never read into memory:
    /// the system hands over a file URL and it is copied file to file.
    private func copyFile(_ provider: NSItemProvider, into directory: URL) async -> [String: Any]? {
        // A file handed over as a `public.file-url` gives a bookmark, not the file: the type to ask
        // for is one that hands over a file representation of the thing itself.
        let type = provider.registeredTypeIdentifiers.first { identifier in
            guard let type = UTType(identifier), type.conforms(to: .data), !type.conforms(to: .url) else { return false }
            return provider.hasItemConformingToTypeIdentifier(identifier)
        } ?? UTType.fileURL.identifier
        ShareProbe.log("asking for \(type)")
        return await withCheckedContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                guard let url else {
                    ShareProbe.log("loadFileRepresentation failed: \(error?.localizedDescription ?? "nil")")
                    continuation.resume(returning: nil)
                    return
                }
                let name = provider.suggestedName.map { $0 + (url.pathExtension.isEmpty ? "" : "." + url.pathExtension) } ?? url.lastPathComponent
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                ShareProbe.log("copying \(name) \(size) bytes; footprint \(ShareProbe.footprint())")
                var entry: [String: Any] = ["kind": "file", "name": name, "size": size]
                if size > 20 * 1024 * 1024 {
                    entry["rejected"] = "over 20 MB"
                } else {
                    let destination = directory.appending(path: name)
                    do {
                        try FileManager.default.copyItem(at: url, to: destination)
                        entry["stored"] = destination.lastPathComponent
                    } catch {
                        entry["rejected"] = "copy failed"
                    }
                }
                ShareProbe.log("copied; footprint \(ShareProbe.footprint())")
                continuation.resume(returning: entry)
            }
        }
    }

    /// A link or plain text the share sheet handed over, read inside the provider's own callback:
    /// `loadItem` answers with an untyped value that can't cross to another isolation domain.
    private func item(_ provider: NSItemProvider, type: String) async -> String? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type, options: nil) { value, _ in
                if let url = value as? URL {
                    continuation.resume(returning: url.absoluteString)
                } else {
                    continuation.resume(returning: value as? String)
                }
            }
        }
    }
}
