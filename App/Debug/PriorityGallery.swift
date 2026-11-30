#if DEBUG
import HermesKit
import SwiftUI

/// The priority notices on an update's or restart's result for the gateway the app is connected to
/// (`docs/setup.md` §4.17). `-HERMES_GALLERY priority` with the mock's `priority-here` or
/// `throttled`; `priority:update` also updates Hermes once Bot Mode is up, and `priority:update:fix`
/// then runs Run at Full Priority (on this Mac) once the notice shows; `priority:restart` restarts
/// the gateway as Plugins' Restart Gateway does. `-appearance light` or `dark` picks the look;
/// `-HERMES_GALLERY_LOOK light+contrast` or `dark+contrast` adds Increase Contrast, and
/// `+reducemotion` Reduce Motion.
struct PriorityPage: View {
    let page: String
    @Environment(AppModel.self) private var app
    /// `-appearance light` or `dark`, as Settings sets it, so both can be captured on one Mac.
    @AppStorage(PreferenceKey.appearance) private var appearance: AppearancePreference = .system
    /// `-HERMES_GALLERY_LOOK …+reducemotion`, as `IndicatorsGallery` reads it.
    private static let reduceMotion = UserDefaults.standard.string(forKey: "HERMES_GALLERY_LOOK")?.contains("reducemotion") == true

    var body: some View {
        if let workspace = app.currentWorkspace {
            live(workspace)
                .preferredColorScheme(appearance.colorScheme)
                // The public key is read-only; the underscored one is what previews set.
                .environment(\._accessibilityReduceMotion, Self.reduceMotion)
                .onAppear { WidgetGalleryLook.apply() }
                .task {
                    workspace.keepConnected()
                    if !workspace.connection.isOnline { await workspace.connect() }
                }
        } else {
            Text("No gateway")
        }
    }

    private func live(_ workspace: BotWorkspace) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            if let job = workspace.setup.currentJob(.update) {
                GatewayJobCard(job: job, setup: workspace.setup)
            }
        }
        .padding(16)
        .task {
            guard page.contains(":update") || page.contains(":restart") else { return }
            for _ in 0..<80 where workspace.roster?.isConnected != true {
                try? await Task.sleep(for: .milliseconds(250))
            }
            if page.contains(":restart") {
                // Apps and Tools → Plugins' Restart Gateway, which has no result of its own.
                await workspace.plugins.restartGateway()
                return
            }
            workspace.setup.updateHermes()
            #if os(macOS)
            guard page.hasSuffix(":fix") else { return }
            for _ in 0..<240 where workspace.setup.priorityNotice == nil {
                try? await Task.sleep(for: .milliseconds(250))
            }
            workspace.setup.runAtFullPriority()
            #endif
        }
    }
}
#endif
