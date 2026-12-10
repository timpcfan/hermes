import Foundation
import WebKit

/// Per-gateway `WKWebsiteDataStore` isolation for the in-app official Hermes Web App
/// (`AGENT-DESIGN.md` §7.3, `SPIKE-AUTH.md` §5.1).
///
/// Uses its own `UserDefaults` namespace (`serverWeb.store.<gatewayID>`) so it never shares a
/// store identifier with the Inspector's `BrowserController` (`browserController.store.<gatewayID>`)
/// or `PreviewController` (`<gatewayID>` directly). Clearing browsing data in Browser settings
/// therefore never wipes Web App session state, and untrusted web pages never share storage with
/// the server's own Web App.
enum ServerWebStore {
    static func storeKey(_ gateway: UUID) -> String {
        "serverWeb.store.\(gateway.uuidString)"
    }

    /// The persistent data store identifier for `gateway`, created once and reused across sessions.
    static func dataStoreID(gateway: UUID, defaults: UserDefaults = .standard) -> UUID {
        let key = storeKey(gateway)
        if let text = defaults.string(forKey: key), let id = UUID(uuidString: text), id != gateway {
            return id
        }
        var id = UUID()
        while id == gateway { id = UUID() }
        defaults.set(id.uuidString, forKey: key)
        return id
    }

    /// The isolated `WKWebsiteDataStore` for `gateway`'s official Web App.
    static func dataStore(for gateway: UUID) -> WKWebsiteDataStore {
        WKWebsiteDataStore(forIdentifier: dataStoreID(gateway: gateway))
    }

    /// The gateway's Server Web store identifier, if one was ever created.
    static func madeStoreID(gateway: UUID, defaults: UserDefaults = .standard) -> UUID? {
        defaults.string(forKey: storeKey(gateway)).flatMap(UUID.init(uuidString:))
    }

    /// Clears all cookies and storage inside `gateway`'s Server Web store (e.g. after sign-out).
    static func clearData(gateway: UUID, defaults: UserDefaults = .standard) async {
        guard let id = madeStoreID(gateway: gateway, defaults: defaults) else { return }
        let store = WKWebsiteDataStore(forIdentifier: id)
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    /// Removes the gateway's key and returns its store identifier for `RetiredWebStores` cleanup.
    static func retireStore(gateway: UUID, defaults: UserDefaults = .standard) -> UUID? {
        let id = madeStoreID(gateway: gateway, defaults: defaults)
        defaults.removeObject(forKey: storeKey(gateway))
        return id
    }
}
