import HermesKit
import SwiftUI
#if os(macOS)
import AppKit

/// Identifies the separate Inspector window bound 1:1 to a main chats window (`docs/inspector.md` §1).
struct InspectorPanelWindowRef: Codable, Hashable {
    var mainWindowID: UUID
}

extension FocusedValues {
    /// The main window whose separate Inspector window currently has focus, so menu shortcuts
    /// (⌥⌘I, ⌘L, ⌥⌘P, ⌥⌘1–9) still target the right conversation while typing in the Inspector.
    @Entry var inspectorMainWindowID: UUID?
}

/// The whole Inspector in its own Mac window (`style: .window, onlyTab: nil`), bound 1:1 to a main
/// window and following whichever chat that main window shows (`docs/inspector.md` §1).
///
/// Reuses `InspectorPanel` directly so tabs, controls, and bodies stay identical to the docked
/// panel. Keeps `InspectorModel.placement` in sync with open/minimize/close/chat-switch state so
/// Hermes bridge calls (`preview.read`, `preview.act`, `terminal.read`) answer while on screen and
/// return 4404 when minimized or closed.
struct InspectorPanelWindow: View {
    let ref: InspectorPanelWindowRef

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PreferenceKey.appearance) private var appearance = AppearancePreference.system

    @State private var isMinimized = false
    @State private var isOpen = true
    @State private var isPinnedOnTop = false
    @State private var shownInspector: InspectorModel?

    private var workspace: BotWorkspace? { app.workspace(in: ref.mainWindowID) }
    private var conversation: ConversationModel? { workspace?.currentConversation }
    private var inspector: InspectorModel? { conversation?.inspector }

    private var windowTitle: String {
        guard let workspace, let conversation else { return String(localized: "Inspector") }
        let chatTitle: String
        if let roster = workspace.roster, let name = conversation.botName {
            chatTitle = roster.bot(named: name)?.title ?? name
        } else {
            let session = conversation.stableKey.flatMap { workspace.session(forKey: $0) }
            chatTitle = ChatHeader.title(of: session, fallback: String(localized: "New chat"))
        }
        return String(localized: "Inspector — \(chatTitle)")
    }

    var body: some View {
        Group {
            if let workspace, let conversation {
                InspectorPanel(
                    inspector: conversation.inspector,
                    conversation: conversation,
                    workspace: workspace,
                    style: .window,
                    onlyTab: nil
                )
                .id(ObjectIdentifier(conversation))
            } else {
                StateMessage(
                    symbol: "sidebar.right",
                    title: String(localized: "No chat selected"),
                    message: String(localized: "Open a chat in the main window to use the Inspector here.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(
            minWidth: CGFloat(InspectorWindowRouting.minWindowWidth),
            minHeight: CGFloat(InspectorWindowRouting.minWindowHeight)
        )
        .background(Theme.canvas)
        .preferredColorScheme(appearance.colorScheme)
        .navigationTitle(windowTitle)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    isPinnedOnTop.toggle()
                } label: {
                    Image(systemName: isPinnedOnTop ? "pin.fill" : "pin")
                }
                .modifier(PinOnTopProminence(isPinned: isPinnedOnTop))
                .help(isPinnedOnTop ? "Unpin Window from Top" : "Keep Window on Top")
                .accessibilityLabel(isPinnedOnTop ? "Unpin Window from Top" : "Keep Window on Top")
                .accessibilityValue(isPinnedOnTop ? Text("On") : Text("Off"))
                .accessibilityAddTraits(.isToggle)
            }
        }
        .focusedSceneValue(\.inspectorMainWindowID, ref.mainWindowID)
        .background(WindowMiniaturizeProbe { minimized in
            isMinimized = minimized
            app.setInspectorWindowMinimized(minimized, for: ref.mainWindowID)
            syncPlacement()
        })
        .background(InspectorPanelWindowProbe(
            mainWindowID: ref.mainWindowID,
            app: app,
            isPinnedOnTop: isPinnedOnTop,
            onWillClose: {
                isOpen = false
                clearPlacement()
            }
        ))
        .onAppear {
            isOpen = true
            syncPlacement()
        }
        .onChange(of: conversation.map(ObjectIdentifier.init), initial: true) { _, _ in
            syncPlacement()
        }
        .onChange(of: app.gatewayID(in: ref.mainWindowID)) { _, gateway in
            if gateway == nil, !app.hasMainWindow(ref.mainWindowID) {
                isOpen = false
                clearPlacement()
                dismiss()
            }
        }
        .onDisappear {
            isOpen = false
            clearPlacement()
            app.unregisterInspectorWindow(for: ref.mainWindowID)
        }
    }

    private func syncPlacement() {
        let current = inspector
        if let previous = shownInspector, previous !== current {
            previous.placement = .hidden
        }
        shownInspector = current
        let visible = InspectorWindowRouting.popupWindowIsVisible(isOpen: isOpen, isMinimized: isMinimized)
        current?.placement = visible ? .visible : .hidden
    }

    private func clearPlacement() {
        shownInspector?.placement = .hidden
        inspector?.placement = .hidden
        shownInspector = nil
    }
}

/// Ink glass while the separate Inspector window is pinned above other windows.
private struct PinOnTopProminence: ViewModifier {
    let isPinned: Bool

    func body(content: Content) -> some View {
        if isPinned {
            content
                .buttonStyle(.glassProminent)
                .tint(Theme.ink)
                .foregroundStyle(Theme.inkForeground)
        } else {
            content
        }
    }
}

/// Bridges the hosting `NSWindow` to `AppModel` for registration, close detection, window level,
/// and non-focus-stealing presentation when Hermes opens content automatically.
struct InspectorPanelWindowProbe: NSViewRepresentable {
    let mainWindowID: UUID
    let app: AppModel
    let isPinnedOnTop: Bool
    let onWillClose: () -> Void

    func makeNSView(context: Context) -> ProbeView {
        ProbeView(mainWindowID: mainWindowID, app: app, isPinnedOnTop: isPinnedOnTop, onWillClose: onWillClose)
    }

    func updateNSView(_ view: ProbeView, context: Context) {
        view.mainWindowID = mainWindowID
        view.app = app
        view.onWillClose = onWillClose
        if view.isPinnedOnTop != isPinnedOnTop {
            view.isPinnedOnTop = isPinnedOnTop
            view.applyWindowLevel()
        }
    }

    final class ProbeView: NSView {
        var mainWindowID: UUID
        weak var app: AppModel?
        var isPinnedOnTop: Bool
        var onWillClose: () -> Void
        private weak var trackedWindow: NSWindow?
        private var closeObserver: (any NSObjectProtocol)?

        init(mainWindowID: UUID, app: AppModel, isPinnedOnTop: Bool, onWillClose: @escaping () -> Void) {
            self.mainWindowID = mainWindowID
            self.app = app
            self.isPinnedOnTop = isPinnedOnTop
            self.onWillClose = onWillClose
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard let window else { return }
            trackedWindow = window
            applyWindowLevel()
            app?.registerInspectorWindow(window, for: mainWindowID)
            closeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.onWillClose()
                    self.app?.unregisterInspectorWindow(for: self.mainWindowID, matching: self.trackedWindow)
                }
            }
        }

        func applyWindowLevel() {
            guard let window = trackedWindow ?? self.window else { return }
            let target: NSWindow.Level = isPinnedOnTop ? .floating : .normal
            if window.level != target {
                window.level = target
            }
        }

        private func detach() {
            if let closeObserver {
                NotificationCenter.default.removeObserver(closeObserver)
                self.closeObserver = nil
            }
            if let previous = trackedWindow {
                app?.unregisterInspectorWindow(for: mainWindowID, matching: previous)
                trackedWindow = nil
            }
        }
    }
}
#endif
