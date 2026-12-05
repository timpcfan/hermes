import HermesKit
import SwiftUI

/// The share extension's screen (`docs/share.md` §2, mockups A/B): what was shared, where it goes,
/// and a note. Native controls throughout; nothing is sent from here.
struct ShareView: View {
    @Bindable var model: ShareModel
    /// Saves the share and asks the system to open the app.
    let onContinue: () -> Void
    /// Closes the extension.
    let onDone: () -> Void
    let onCancel: () -> Void
    @FocusState private var noteFocused: Bool

    var body: some View {
        NavigationStack {
            switch model.phase {
            case .choosing, .saving:
                form
                    .navigationTitle(String(localized: "Send to Hermes"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(String(localized: "Cancel"), action: onCancel)
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button(String(localized: "Continue"), action: onContinue)
                                .disabled(!model.canContinue)
                        }
                    }
            case .saved(let appOpened):
                outcome(
                    symbol: "tray.and.arrow.down",
                    title: String(localized: "Saved to Hermes"),
                    text: appOpened
                        ? String(localized: "Opening Hermes. You can still change it before you send.")
                        : String(localized: "Open Hermes to send it. It's waiting in the composer, and nothing is sent until you tap Send."),
                    button: String(localized: "Done"),
                    action: onDone
                )
            case .failed(let message):
                outcome(
                    symbol: "exclamationmark.triangle",
                    title: String(localized: "Couldn't Save"),
                    text: message,
                    button: String(localized: "OK"),
                    action: onCancel
                )
            }
        }
        .task { await model.load() }
    }

    // MARK: The form

    private var form: some View {
        List {
            Section(String(localized: "Attachments · \(model.rows.filter(\.isAdded).count)")) {
                ForEach(model.rows) { row in
                    HStack(spacing: 12) {
                        Image(systemName: row.symbol)
                            .font(.title3)
                            .foregroundStyle(row.isAdded ? .secondary : .tertiary)
                            .frame(width: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(row.detail)
                                .font(.caption)
                                .foregroundStyle(row.isAdded ? .secondary : Color.red)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }

            Section(String(localized: "Destination")) {
                if model.gateways.count > 1 {
                    Picker(String(localized: "Gateway"), selection: $model.gatewayID) {
                        ForEach(model.gateways, id: \.id) { gateway in
                            Text(gateway.name).tag(Optional(gateway.id))
                        }
                    }
                    .onChange(of: model.gatewayID) { _, _ in gatewayChanged() }
                }
                if let locked = model.lockedProfile {
                    // A Bot Chat runs in that Bot's own profile: the row shows it and can't be changed.
                    // Its profile may not be in the snapshot's list any more (the Bot is new, or the
                    // snapshot is old), and a picker with no matching choice would show nothing.
                    LabeledContent(String(localized: "Profile")) {
                        Text(locked)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Picker(String(localized: "Profile"), selection: $model.profile) {
                        ForEach(model.profiles, id: \.name) { profile in
                            // The gateway's own profile is marked, as it is in the app's New Chat menu.
                            Text(profile.isHome ? String(localized: "\(profile.name)  Default") : profile.name)
                                .tag(Optional(profile.name))
                        }
                    }
                }
                LabeledContent(String(localized: "Send to")) {
                    Text(model.destinationTitle)
                        .foregroundStyle(.secondary)
                }
            }

            if let chats = model.gateway?.recentChats, !chats.isEmpty {
                Section {
                    ForEach(chats, id: \.id) { chat in
                        Button {
                            pick(chat)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(chat.title)
                                        .foregroundStyle(.primary)
                                    Text(subtitle(of: chat))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if isPicked(chat) {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isPicked(chat) ? .isSelected : [])
                    }
                } header: {
                    Text(String(localized: "Recent chats"))
                } footer: {
                    Text(String(localized: "Tap one to send there instead."))
                }
            }

            Section {
                TextField(String(localized: "What should Hermes do with it? (optional)"), text: $model.note, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($noteFocused)
            } header: {
                Text(String(localized: "Note"))
            } footer: {
                Text(String(localized: "“Continue” opens Hermes. You can still change everything before you send."))
            }
        }
        .overlay {
            if model.phase == .saving {
                ProgressView()
                    .controlSize(.large)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.regularMaterial)
            }
        }
    }

    // MARK: Saved, or not

    private func outcome(symbol: String, title: String, text: String, button: String, action: @escaping () -> Void) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(text)
        } actions: {
            Button(button, action: action)
                .buttonStyle(.borderedProminent)
        }
        .navigationTitle(String(localized: "Send to Hermes"))
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: Picking

    /// A chat from the recent list: the share goes into it. Tap the picked one again to go back to
    /// a new chat.
    private func pick(_ chat: ShareSnapshot.Chat) {
        if isPicked(chat) {
            model.destination = .newChat
            return
        }
        model.destination = chat.isBotChat ? .botChat(chat.id) : .session(chat.id)
        // A Bot Chat runs in that Bot's own profile, so the Profile row follows it.
        if chat.isBotChat { model.profile = chat.profile }
    }

    private func isPicked(_ chat: ShareSnapshot.Chat) -> Bool {
        model.pickedChat?.id == chat.id
    }

    /// Another gateway: its own profiles and chats, and the share starts afresh there.
    private func gatewayChanged() {
        model.destination = .newChat
        model.profile = model.gateway?.defaultProfile
    }

    private func subtitle(of chat: ShareSnapshot.Chat) -> String {
        let profile = model.profileName(chat.profile)
        guard let lastActive = chat.lastActive else { return profile }
        let when = RelativeDateTimeFormatter().localizedString(for: lastActive, relativeTo: Date())
        return "\(profile) · \(when)"
    }
}
