import HermesKit
import HermesPush
import SwiftUI

/// View Agent → Identity & Look (`AGENT-DESIGN.md` §3 #1): pushable editor for an agent's name,
/// role summary, face style, shape, and color swatch, backed by `BotRoster.updateBot`.
struct AgentIdentityView: View {
    let model: AgentOverviewModel

    @Environment(\.dismiss) private var dismiss
    @State private var draft = BotDraft()
    @State private var originalDraft = BotDraft()
    @State private var originalRole: String?
    @State private var loaded = false
    @State private var isSaving = false
    @State private var error: String?
    @State private var isDelighted = false
    @State private var typingPauses = 0
    @FocusState private var focus: Field?
    @Namespace private var picks

    private enum Field: Hashable { case name, role }

    private var bot: BotProfile? { model.bot }
    private var roster: BotRoster? { model.roster }

    private var previewAppearance: BotAppearance {
        if let roster, let bot, roster.photos[bot.name] != nil, draft == originalDraft {
            return roster.appearance(for: bot)
        }
        return BotAppearance(
            profile: model.targetProfile,
            shape: draft.shape.rawValue,
            color: draft.colorValue,
            style: draft.style.rawValue,
            customized: true
        )
    }

    private var hasChanges: Bool {
        loaded && draft != originalDraft
    }

    private var canSave: Bool {
        roster?.isConnected == true
            && bot != nil
            && hasChanges
            && !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !isSaving
    }

    var body: some View {
        Group {
            if roster != nil, bot != nil {
                editorForm
            } else {
                StateMessage(
                    symbol: "person.crop.circle",
                    title: model.title,
                    message: String(localized: "Connect to \(model.serverName) to edit this agent's identity and look.")
                )
            }
        }
        .navigationTitle("Identity & Look")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear(perform: populate)
    }

    private var editorForm: some View {
        let preview = previewAppearance
        return Form {
            Section {
                HStack(spacing: 14) {
                    BotFace(
                        appearance: preview,
                        size: 72,
                        mood: isSaving ? .thinking : (isDelighted ? .happy : (focus != nil ? .listening : .idle)),
                        look: focus == .name ? CGVector(dx: 0.6, dy: 1) : nil,
                        blinks: typingPauses,
                        boopable: true
                    )
                    .accessibilityLabel(Text("Preview of \(draft.title.isEmpty ? model.title : draft.title)"))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(draft.title.isEmpty ? model.title : draft.title)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Theme.primaryText)
                            .lineLimit(1)
                        Text("@\(model.handle)")
                            .font(.footnote.monospaced())
                            .foregroundStyle(Theme.secondaryText)
                    }
                    Spacer()
                }
                .padding(.vertical, 6)
                .listRowBackground(Color.clear)
            }

            Section {
                TextField("Name", text: $draft.title, prompt: Text("Research Buddy"))
                    .focused($focus, equals: .name)
                    .task(id: draft.title) {
                        guard loaded, focus == .name, !draft.title.isEmpty else { return }
                        try? await Task.sleep(for: .seconds(0.8))
                        if !Task.isCancelled { typingPauses += 1 }
                    }
                    .submitLabel(draft.role.isEmpty ? .next : .done)
                    .onSubmit { focus = draft.role.isEmpty ? .role : nil }
                TextField("Role", text: $draft.role, prompt: Text("Digs through papers and the web for answers"), axis: .vertical)
                    .lineLimit(1...4)
                    .focused($focus, equals: .role)
            } header: {
                Text("Identity")
            } footer: {
                Text("The role tells the agent who it is. You can refine it later in its chat.")
            }

            Section("Look") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Self.isCompact ? 6 : 8) {
                        ForEach(FaceStyle.allCases, id: \.self) { style in
                            let selected = style == draft.style
                            Button {
                                withAnimation(Theme.snappy) { draft.style = style }
                            } label: {
                                Text(style.label)
                                    .font(Self.isCompact
                                          ? .caption.weight(selected ? .semibold : .regular)
                                          : .subheadline.weight(selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? Theme.primaryText : Theme.secondaryText)
                                    .padding(.horizontal, Self.isCompact ? 10 : 12)
                                    .padding(.vertical, Self.isCompact ? 5 : 7)
                                    .background {
                                        if selected {
                                            Capsule()
                                                .fill(Theme.controlFill)
                                                .overlay(Capsule().strokeBorder(Theme.primaryText.opacity(0.85), lineWidth: 1.5))
                                                .matchedGeometryEffect(id: "style", in: picks)
                                        } else {
                                            Capsule()
                                                .fill(Theme.controlFill.opacity(0.45))
                                        }
                                    }
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(PressableStyle())
                            .accessibilityLabel(style.label)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 2)
                    .padding(.horizontal, 1)
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.isCompact ? 4 : 6), count: 6), spacing: 6) {
                    ForEach(BotAppearance.Shape.allCases, id: \.self) { shape in
                        Button {
                            withAnimation(Theme.snappy) { draft.shape = shape }
                        } label: {
                            BotFace(
                                appearance: BotAppearance(
                                    profile: "\(model.targetProfile)·\(shape.rawValue)",
                                    shape: shape.rawValue,
                                    color: draft.colorValue,
                                    style: draft.style.rawValue,
                                    customized: true
                                ),
                                size: Self.isCompact ? 26 : 34
                            )
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                            .background {
                                if shape == draft.shape {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Theme.controlFill)
                                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.primaryText.opacity(0.85), lineWidth: 1.5))
                                        .matchedGeometryEffect(id: "shape", in: picks)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityLabel(shape.label)
                        .accessibilityAddTraits(shape == draft.shape ? .isSelected : [])
                    }
                }
                .padding(.vertical, 2)

                ForEach(Array(BotDraft.paletteRows.enumerated()), id: \.offset) { _, row in
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.isCompact ? 4 : 8), count: Self.isCompact ? 12 : 6), spacing: 10) {
                        ForEach(row) { swatch in
                            Button {
                                withAnimation(Theme.snappy) { draft.swatch = swatch }
                            } label: {
                                Circle()
                                    .fill(Color(
                                        hue: Double(swatch.hue) / 360,
                                        saturation: Double(swatch.saturation) / 100,
                                        lightness: Double(swatch.lightness) / 100
                                    ))
                                    .frame(width: Self.isCompact ? 20 : 26, height: Self.isCompact ? 20 : 26)
                                    .background {
                                        if swatch == draft.swatch {
                                            Circle()
                                                .strokeBorder(Theme.primaryText, lineWidth: 2)
                                                .padding(-4)
                                                .matchedGeometryEffect(id: "hue", in: picks)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, minHeight: Self.isCompact ? 30 : 38)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PressableStyle())
                            .accessibilityLabel(BotDraft.colorName(swatch))
                            .accessibilityAddTraits(swatch == draft.swatch ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 3)
                }

                if let bot, bot.meta.imageKind == "photo" {
                    Label("This agent wears a photo. Saving a shape or colour puts a drawn face back and removes its photo.", systemImage: "photo")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
            }

            if let error {
                Section {
                    Label(error, systemImage: "xmark.octagon.fill")
                        .foregroundStyle(Theme.danger)
                }
            }

            Section {
                Button {
                    save()
                } label: {
                    if isSaving {
                        HStack(spacing: 8) {
                            Spinner(size: .small)
                            Text("Saving…")
                        }
                    } else {
                        Text("Save")
                    }
                }
                .disabled(!canSave)
            }
        }
        .formStyle(.grouped)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if isSaving {
                    Spinner(size: .small)
                } else {
                    Button("Save", action: save)
                        .disabled(!canSave)
                }
            }
        }
        .onChange(of: draft.style) { delight() }
        .onChange(of: draft.shape) { delight() }
        .onChange(of: draft.swatch) { delight() }
        // `populate()` runs from the outer `Group`'s `.onAppear` too, but that fires while
        // `roster`/`bot` can still be nil — it early-returns and `loaded` stays false forever, so
        // `hasChanges` (and with it `canSave`) can never become true. `editorForm` only renders
        // once both are non-nil, so this is the first point where populating can actually succeed.
        .onAppear(perform: populate)
    }

    #if os(macOS)
    private static let isCompact = true
    #else
    private static let isCompact = false
    #endif

    private func populate() {
        guard !loaded, let roster, let bot else { return }
        loaded = true
        let initial = BotDraft(bot: bot, appearance: roster.appearance(for: bot))
        draft = initial
        originalDraft = initial
        originalRole = bot.role
    }

    private func delight() {
        guard loaded else { return }
        isDelighted = true
        Task {
            try? await Task.sleep(for: .seconds(0.9))
            isDelighted = false
        }
    }

    private func save() {
        guard canSave, let roster else { return }
        isSaving = true
        error = nil
        let target = model.targetProfile
        Task {
            do {
                try await roster.updateBot(target, draft: draft, originalRole: originalRole)
                originalDraft = draft
                originalRole = draft.role
                AccessibilityNotification.Announcement(String(localized: "Saved")).post()
                dismiss()
            } catch {
                self.error = BotRoster.describe(error)
                AccessibilityNotification.Announcement(self.error ?? "").post()
            }
            isSaving = false
        }
    }
}
