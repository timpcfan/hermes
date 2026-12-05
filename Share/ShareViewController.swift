import HermesKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The share extension (`docs/share.md` §2): where a share from another app goes, and a note for it.
///
/// It has no network and no credentials. It shows the gateways, profiles and recent chats the app
/// left in the App Group (`ShareSnapshot`), copies each shared file into the App Group's
/// `ShareInbox/<inbox id>/`, writes a manifest, and asks the system to open the app. Nothing is
/// sent: the share waits in the composer until the person taps Send.
final class ShareViewController: UIViewController {
    private var model: ShareModel?

    override func viewDidLoad() {
        super.viewDidLoad()
        let model = ShareModel(
            providers: (extensionContext?.inputItems as? [NSExtensionItem])?.flatMap { $0.attachments ?? [] } ?? [],
            scheme: Bundle.main.object(forInfoDictionaryKey: "HermesURLScheme") as? String ?? "hermesapp",
            // The only thing the extension asks of the system: open the app at the share it just
            // saved. It refuses on the simulator, and the extension says so.
            openApp: { [weak self] url in await self?.extensionContext?.open(url) ?? false }
        )
        self.model = model
        let host = UIHostingController(rootView: ShareView(
            model: model,
            onContinue: { [weak self] in self?.finish() },
            onDone: { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) },
            onCancel: { [weak self] in self?.cancel() }
        ))
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
    }

    /// Saves the share, tries to open the app, and closes. When the system won't open the app the
    /// extension stays up saying where the share is, until the person taps Done.
    private func finish() {
        guard let model else {
            extensionContext?.completeRequest(returningItems: nil)
            return
        }
        Task {
            if await model.save() { extensionContext?.completeRequest(returningItems: nil) }
        }
    }

    /// Cancel: nothing is kept, so a share that was started and dropped leaves nothing behind.
    private func cancel() {
        model?.discard()
        extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
    }
}
