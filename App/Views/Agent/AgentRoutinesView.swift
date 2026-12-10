import HermesKit
import SwiftUI

/// View Agent → Routines (`AGENT-DESIGN.md` §2.3 & §3 #11): pushable scheduled tasks list scoped
/// strictly to `model.targetProfile` (including `default`). Reuses existing `RoutinesModel`,
/// `NewRoutineView`, and `RoutineRunsView`, falling back to `TasksView` on legacy gateways without
/// a backend.
struct AgentRoutinesView: View {
    let model: AgentOverviewModel
    var focus: String?
    let onOpenChatRun: () -> Void

    @State private var isAdding = false
    @State private var draft: RoutineDraft?
    @State private var removing: BotRoutine?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let roster = model.roster, let routinesModel = model.routines {
                routinesContent(roster: roster, routinesModel: routinesModel)
            } else {
                TasksView(workspace: model.workspace, model: model.tasks)
            }
        }
    }

    @ViewBuilder
    private func routinesContent(roster: BotRoster, routinesModel: RoutinesModel) -> some View {
        let routines = routinesModel.routines
        Group {
            switch routinesModel.phase {
            case .loading where routines.isEmpty:
                SkeletonRows()
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            case .failed(let message) where routines.isEmpty:
                StateMessage(
                    symbol: "exclamationmark.triangle",
                    title: String(localized: "Couldn't load routines"),
                    message: message,
                    actionTitle: String(localized: "Try Again")
                ) {
                    Task { await routinesModel.load() }
                }
            default:
                routinesList(roster: roster, routinesModel: routinesModel, routines: routines)
            }
        }
        .navigationTitle("Routines")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    isAdding = true
                } label: {
                    Label("New Routine", systemImage: "plus")
                }
                .disabled(!roster.isConnected)
            }
        }
        .navigationDestination(isPresented: $isAdding) {
            NewRoutineView(roster: roster, botName: model.targetProfile, draft: draft ?? RoutineDraft()) { saved in
                isAdding = false
                draft = nil
                Task { await routinesModel.add(saved) }
            }
        }
        .task {
            if case .loading = routinesModel.phase {
                await routinesModel.load()
            }
        }
        .alert(
            routinesModel.refusal?.title ?? "",
            isPresented: Binding(
                get: { routinesModel.refusal != nil },
                set: { if !$0 { routinesModel.refusal = nil } }
            ),
            presenting: routinesModel.refusal
        ) { _ in
            if let refused = routinesModel.refusedDraft {
                Button("Edit Routine") {
                    routinesModel.refusedDraft = nil
                    draft = refused
                    isAdding = true
                }
                Button("Discard", role: .cancel) { routinesModel.refusedDraft = nil }
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { refusal in
            Text(refusal.message)
        }
        .confirmationDialog(
            "Delete this routine?",
            isPresented: Binding(
                get: { removing != nil },
                set: { if !$0 { removing = nil } }
            ),
            titleVisibility: .visible,
            presenting: removing
        ) { routine in
            Button("Delete", role: .destructive) {
                Task { await routinesModel.remove(routine) }
            }
        } message: { routine in
            Text("“\(routine.title)” stops running. Its past results stay in the chat.")
        }
    }

    private func routinesList(roster: BotRoster, routinesModel: RoutinesModel, routines: [BotRoutine]) -> some View {
        ScrollViewReader { proxy in
            Form {
                if routines.isEmpty {
                    Section {
                        VStack(spacing: 10) {
                            Image(systemName: "calendar.badge.clock")
                                .font(.title.weight(.light))
                                .foregroundStyle(Theme.tertiaryText)
                                .accessibilityHidden(true)
                            Text("No routines yet")
                                .font(.headline)
                            Text("A morning briefing, a weekly report, a reminder in an hour: \(model.title) runs it on schedule.")
                                .font(.footnote)
                                .foregroundStyle(Theme.secondaryText)
                                .multilineTextAlignment(.center)
                            Button("New Routine", systemImage: "plus") { isAdding = true }
                                .prominentGlassButton()
                                .padding(.top, 4)
                                .disabled(!roster.isConnected)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
                    }
                } else {
                    Section {
                        ForEach(routines) { routine in
                            let adding = routinesModel.isAdding(routine)
                            let starting = routinesModel.starting.contains(routine.id)
                            agentRoutineRow(routine: routine, isAdding: adding, isStarting: starting) { paused in
                                Task { await routinesModel.setPaused(routine, paused) }
                            }
                            .id(routine.id)
                            .listRowBackground(isFocused(routine) ? Theme.infoTint : nil)
                            .contextMenu {
                                if !adding {
                                    Button("Run Now", systemImage: "play") {
                                        Task { await routinesModel.runNow(routine) }
                                    }
                                    Button(
                                        routine.isPaused ? "Resume" : "Pause",
                                        systemImage: routine.isPaused ? "play.circle" : "pause.circle"
                                    ) {
                                        Task { await routinesModel.setPaused(routine, !routine.isPaused) }
                                    }
                                    Divider()
                                    Button("Delete…", systemImage: "trash", role: .destructive) {
                                        removing = routine
                                    }
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                if !adding {
                                    Button(role: .destructive) {
                                        removing = routine
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                    Button {
                                        Task { await routinesModel.runNow(routine) }
                                    } label: {
                                        Label("Run Now", systemImage: "play")
                                    }
                                    .tint(Theme.success)
                                }
                            }
                        }
                    }

                    Section {
                        NavigationLink {
                            RoutineRunsView(
                                roster: roster,
                                botName: model.targetProfile,
                                routines: routines.filter { !routinesModel.isAdding($0) },
                                gatewayProfile: model.workspace.bot.profileName
                            ) { run, routineTitle in
                                onOpenChatRun()
                                TaskRuns.open(run, titled: routineTitle, in: model.workspace)
                            }
                        } label: {
                            Label("Past runs", systemImage: "clock.arrow.circlepath")
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .refreshable { await routinesModel.load() }
            .onChange(of: routines.first(where: isFocused)?.id, initial: true) { _, id in
                guard let id else { return }
                withAnimation(reduceMotion ? nil : .smooth) {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
        }
    }

    private func isFocused(_ routine: BotRoutine) -> Bool {
        focus.map { routine.title.caseInsensitiveCompare($0) == .orderedSame } ?? false
    }

    private func agentRoutineRow(
        routine: BotRoutine,
        isAdding: Bool,
        isStarting: Bool,
        setPaused: @escaping (Bool) -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(routine.title)
                        .font(.body)
                        .foregroundStyle(routine.isPaused ? Theme.secondaryText : Theme.primaryText)
                        .lineLimit(1)
                    if routine.hasFailed {
                        TagLabel(title: String(localized: "Failed"), style: .danger, isSmall: true)
                    } else if routine.isPaused {
                        TagLabel(title: String(localized: "Paused"), isSmall: true)
                    }
                }
                if !routine.schedule.isEmpty {
                    Text(routine.schedule)
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
                if let issue = routine.issue, !issue.isEmpty {
                    Text(issue)
                        .font(.caption)
                        .foregroundStyle(Theme.danger)
                        .lineLimit(2)
                } else if !routine.promptPreview.isEmpty {
                    Text(routine.promptPreview)
                        .font(.caption)
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 8)

            if isAdding || isStarting {
                Spinner(size: .small)
            } else {
                Toggle("", isOn: Binding(
                    get: { !routine.isPaused },
                    set: { setPaused(!$0) }
                ))
                .labelsHidden()
            }
        }
        .padding(.vertical, 2)
    }
}
