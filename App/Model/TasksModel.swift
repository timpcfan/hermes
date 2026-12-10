import Foundation
import HermesKit
import Observation
import SwiftUI

/// Where Tasks reads and writes scheduled jobs: the Hermes backend (`/api/cron/jobs`),
/// the legacy API server (`/api/jobs`), or neither (unavailable / disconnected).
nonisolated enum TasksSource: Sendable {
    enum Fallback: Sendable {
        case legacy(HermesClient)
        case fail(any Error)
    }

    case backend(BackendClient, profile: String?, onFailure: (@MainActor @Sendable (any Error) -> Fallback)? = nil)
    case legacy(HermesClient)
    case unavailable(BackendCapabilities.Failure)
    case none

    /// The backend profile this source targets, if it routes through the backend.
    var profile: String? {
        if case .backend(_, let profile, _) = self { return profile }
        return nil
    }

    /// Returns a copy targeting `profile` when backed by `BackendClient`, preserving legacy and
    /// unavailable states unchanged.
    func withProfile(_ profile: String?) -> TasksSource {
        switch self {
        case .backend(let client, _, let onFailure):
            return .backend(client, profile: profile, onFailure: onFailure)
        case .legacy, .unavailable, .none:
            return self
        }
    }

    func jobs() async throws -> [CronJob] {
        try await perform(
            backend: { try await $0.cronJobs(profile: $1) },
            legacy: { try await $0.jobs() }
        )
    }

    func create(_ draft: NewCronJob) async throws -> CronJob {
        try await perform(
            backend: { try await $0.createCronJob(draft, profile: $1) },
            legacy: { try await $0.createJob(draft) }
        )
    }

    func setPaused(id: String, paused: Bool) async throws -> CronJob {
        try await perform(
            backend: { paused ? try await $0.pauseCronJob(id: id, profile: $1) : try await $0.resumeCronJob(id: id, profile: $1) },
            legacy: { paused ? try await $0.pauseJob(id: id) : try await $0.resumeJob(id: id) }
        )
    }

    func runNow(id: String) async throws -> CronJob? {
        try await perform(
            backend: { try await $0.triggerCronJob(id: id, profile: $1) },
            legacy: {
                try await $0.runJobNow(id: id)
                return nil
            }
        )
    }

    func delete(id: String) async throws {
        try await perform(
            backend: { try await $0.deleteCronJob(id: id, profile: $1) },
            legacy: { try await $0.deleteJob(id: id) }
        )
    }

    private func perform<T: Sendable>(
        backend work: (BackendClient, String?) async throws -> T,
        legacy fallbackWork: (HermesClient) async throws -> T
    ) async throws -> T {
        switch self {
        case .backend(let client, let profile, let onFailure):
            do {
                return try await work(client, profile)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                guard let onFailure else { throw error }
                switch await onFailure(error) {
                case .legacy(let legacyClient):
                    return try await fallbackWork(legacyClient)
                case .fail(let mapped):
                    throw mapped
                }
            }
        case .legacy(let client):
            return try await fallbackWork(client)
        case .unavailable(let failure):
            throw failure
        case .none:
            throw HermesError.invalidResponse(String(localized: "The gateway isn't connected."))
        }
    }
}

/// Hermes' scheduled jobs, shown as Tasks (`docs/tasks.md`). A change shows at once and settles in
/// place when the gateway answers (`docs/chat.md` §4a): New Task's row appears as the sheet closes,
/// Pause and Delete move the row now, and a refusal puts it back with a note.
@MainActor
@Observable
final class TasksModel {
    /// Optional profile pinned by the caller (e.g., View Agent's locked target profile). When
    /// set, every read and write rebinds its `TasksSource` to this profile so rail switches
    /// cannot drift an open panel.
    let targetProfile: String?
    /// The backend profile whose jobs are currently held in `gatewayJobs`, so switching profiles
    /// clears stale rows instead of mixing another profile's tasks.
    private var loadedProfile: String?
    /// What the gateway last said.
    private var gatewayJobs: [CronJob] = []
    private var pending = PendingChanges<CronJob>()
    /// Tasks whose Run Now hasn't shown its run yet: the gateway hasn't answered, or its
    /// scheduler hasn't started the run (`docs/tasks.md` §1).
    private(set) var starting: Set<String> = []
    /// Run Now the gateway took, each with the task as it was then, until a read shows the run or
    /// `runWait` has passed.
    private var askedRuns: [String: (before: CronJob, until: Date)] = [:]
    /// Hermes's scheduler ticks every 60 s, so a run asked for shows within about that.
    static let runWait: TimeInterval = 75
    /// New tasks the gateway made: the row's id while it was on its way, and the gateway's id, so
    /// a detail opened on the new row keeps working.
    private var madeIDs: [String: String] = [:]
    private(set) var isLoading = false
    /// The gateway has answered a read once, so an empty list means no tasks.
    private(set) var hasLoaded = false
    @ObservationIgnored private let jobsRead = LatestRead<[CronJob]>()
    private(set) var loadError: HermesError?
    /// What the gateway refused, said once.
    var refusal: RefusedChange?
    /// A new task the gateway refused, kept so New Task can open with it again.
    var refusedDraft: TaskPrefill?

    init(profile: String? = nil) {
        let trimmed = profile?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = (trimmed?.isEmpty == false) ? trimmed : nil
        self.targetProfile = normalized
        self.loadedProfile = normalized
    }

    private func scoped(_ source: TasksSource) -> TasksSource {
        guard let targetProfile else { return source }
        return source.withProfile(targetProfile)
    }

    /// The tasks with every change still on its way: active first by next run, paused last.
    var jobs: [CronJob] {
        pending.applied(to: gatewayJobs).sorted(by: Self.order)
    }

    /// The task with this id, following a new task to the id the gateway gave it.
    func job(id: String) -> CronJob? {
        let id = madeIDs[id] ?? id
        return jobs.first { $0.id == id }
    }

    /// A new task the gateway hasn't made yet: it can't be paused, run or deleted until it has.
    func isAdding(_ job: CronJob) -> Bool {
        job.id.hasPrefix(Self.newPrefix) && pending.isPending(job.id)
    }

    /// Reads the list. A read cancels the one still on its way, so the newest answer stands.
    func load(source: TasksSource) async {
        let source = scoped(source)
        switch source {
        case .none:
            return
        case .unavailable(let failure):
            loadError = .invalidResponse(failure.localizedDescription)
            return
        case .backend(_, let incomingProfile, _):
            if loadedProfile != incomingProfile {
                loadedProfile = incomingProfile
                gatewayJobs = []
                pending = PendingChanges<CronJob>()
                starting = []
                askedRuns = [:]
                madeIDs = [:]
                hasLoaded = false
                loadError = nil
            }
        case .legacy:
            break
        }
        isLoading = true
        guard let result = await jobsRead.read({ try await source.jobs() }) else {
            // Replaced by a newer read, or Tasks closed: what's shown stays.
            isLoading = jobsRead.isReading
            return
        }
        isLoading = false
        switch result {
        case .success(let jobs):
            gatewayJobs = jobs
            hasLoaded = true
            loadError = nil
        case .failure(let error):
            loadError = error as? HermesError ?? .invalidResponse(error.localizedDescription)
        }
        settleAskedRuns()
    }

    /// New Task: the row shows now, and the gateway's job replaces it.
    func create(_ draft: NewCronJob, source: TasksSource) async {
        let source = scoped(source)
        switch source {
        case .none:
            // New Task has closed: keep what was typed.
            refusedDraft = TaskPrefill(name: draft.name, schedule: draft.schedule, prompt: draft.prompt)
            refusal = RefusedChange(String(localized: "Couldn't add “\(draft.name)”"),
                                    message: String(localized: "The gateway isn't connected. Edit it and try again."))
            return
        case .unavailable(let failure):
            refusedDraft = TaskPrefill(name: draft.name, schedule: draft.schedule, prompt: draft.prompt)
            refusal = RefusedChange(String(localized: "Couldn't add “\(draft.name)”"), message: Self.reason(failure)
                + " " + String(localized: "Edit it and try again."))
            return
        case .backend, .legacy:
            break
        }
        let id = Self.newPrefix + UUID().uuidString
        let token = pending.begin(.insert(CronJob(making: draft, id: id)), for: id)
        do {
            let created = try await source.create(draft)
            gatewayJobs.removeAll { $0.id == created.id }
            gatewayJobs.append(created)
            madeIDs[id] = created.id
        } catch {
            refusedDraft = TaskPrefill(name: draft.name, schedule: draft.schedule, prompt: draft.prompt)
            refusal = RefusedChange(String(localized: "Couldn't add “\(draft.name)”"), message: Self.reason(error)
                + " " + String(localized: "Edit it and try again."))
        }
        pending.settle(token, for: id)
    }

    func setPaused(_ job: CronJob, _ paused: Bool, source: TasksSource) async {
        guard !isAdding(job) else { return }
        let source = scoped(source)
        switch source {
        case .none:
            return
        case .unavailable(let failure):
            refusal = RefusedChange(paused ? String(localized: "Couldn't pause “\(job.name)”") : String(localized: "Couldn't resume “\(job.name)”"), error: failure)
            return
        case .backend, .legacy:
            break
        }
        let token = pending.begin(.update(job.paused(paused)), for: job.id)
        do {
            let updated = try await source.setPaused(id: job.id, paused: paused)
            take(updated)
        } catch {
            if pending.isNewest(token, for: job.id) {
                refusal = RefusedChange(paused ? String(localized: "Couldn't pause “\(job.name)”") : String(localized: "Couldn't resume “\(job.name)”"), error: error)
            }
        }
        pending.settle(token, for: job.id)
    }

    /// How often Tasks reads the list again: every 5 s while a Run Now waits for its run, every
    /// 10 s while a run is going on, so "Running now" ends when the run does; otherwise never.
    var refreshInterval: Duration? {
        if !askedRuns.isEmpty { return .seconds(5) }
        return jobs.contains(where: \.isRunning) ? .seconds(10) : nil
    }

    /// Run Now: the row says it's starting until the list shows the run. Hermes only marks the
    /// task due, and its scheduler starts the run at its next tick (`docs/tasks.md` §1), so Tasks
    /// reads the list until the run shows (`refreshInterval`) or `runWait` has passed.
    func runNow(_ job: CronJob, source: TasksSource) async {
        guard !isAdding(job), !starting.contains(job.id) else { return }
        let source = scoped(source)
        switch source {
        case .none:
            return
        case .unavailable(let failure):
            refusal = RefusedChange(String(localized: "Couldn't run “\(job.name)”"), error: failure, undone: false)
            return
        case .backend, .legacy:
            break
        }
        let before = gatewayJobs.first { $0.id == job.id } ?? job
        starting.insert(job.id)
        do {
            if let updated = try await source.runNow(id: job.id) {
                take(updated)
            }
            AccessibilityNotification.Announcement(String(localized: "\(job.name) started")).post()
            askedRuns[job.id] = (before, Date.now.addingTimeInterval(Self.runWait))
            await load(source: source)
        } catch {
            starting.remove(job.id)
            refusal = RefusedChange(String(localized: "Couldn't run “\(job.name)”"), error: error, undone: false)
        }
    }

    /// Ends "Starting…" for each Run Now whose run the list now shows, or that has waited long
    /// enough. A task that's gone (a one-shot that ran) has nothing left to show.
    private func settleAskedRuns() {
        let now = Date.now
        for (id, asked) in askedRuns {
            let shown = gatewayJobs.first { $0.id == id }.map { $0.showsRun(askedOf: asked.before) } ?? true
            if shown || now >= asked.until {
                askedRuns[id] = nil
                starting.remove(id)
            }
        }
    }

    /// Delete, once Tasks has asked: the row goes now, and comes back if the gateway refuses (§1).
    func remove(_ job: CronJob, source: TasksSource) async {
        guard !isAdding(job) else { return }
        let source = scoped(source)
        switch source {
        case .none:
            return
        case .unavailable(let failure):
            refusal = RefusedChange(String(localized: "Couldn't delete “\(job.name)”"), error: failure)
            return
        case .backend, .legacy:
            break
        }
        let token = pending.begin(.remove, for: job.id)
        do {
            try await source.delete(id: job.id)
            gatewayJobs.removeAll { $0.id == job.id }
        } catch {
            if pending.isNewest(token, for: job.id) {
                refusal = RefusedChange(String(localized: "Couldn't delete “\(job.name)”"), error: error)
            }
        }
        pending.settle(token, for: job.id)
    }

    private func take(_ job: CronJob) {
        if let index = gatewayJobs.firstIndex(where: { $0.id == job.id }) {
            gatewayJobs[index] = job
        }
    }

    private static let newPrefix = "new-task-"

    private static func reason(_ error: any Error) -> String {
        (error as? HermesError)?.errorDescription ?? error.localizedDescription
    }

    private static func order(_ lhs: CronJob, _ rhs: CronJob) -> Bool {
        switch (lhs.isPaused, rhs.isPaused) {
        case (false, true): return true
        case (true, false): return false
        default: return (lhs.nextRunAt ?? .distantFuture) < (rhs.nextRunAt ?? .distantFuture)
        }
    }
}

extension BotWorkspace {
    /// Active transport for scheduled jobs (`BackendDomain.cron`) scoped to `profile`
    /// (defaulting to `selectedProfile`, never hardcoded to `backendProfile`), with atomic
    /// whole-domain fallback on unrouted 404 for dual-configured records.
    func tasksSource(for profile: String?) -> TasksSource {
        let targetProfile = resolvedTasksProfile(profile)
        switch route(.cron) {
        case .backend:
            guard let backend = roster?.backendClient else { return .none }
            return .backend(backend, profile: targetProfile) { [weak self] error in
                guard let self else { return .fail(error) }
                switch self.recordBackendFailure(error, for: .cron) {
                case .legacy:
                    if let client = self.client { return .legacy(client) }
                    return .fail(error)
                case .missing:
                    return .fail(BackendCapabilities.Failure.backendUpgradeRequired(
                        domain: .cron,
                        detail: self.missingDetail(for: .cron)
                    ))
                case .needsSignIn:
                    return .fail(BackendCapabilities.Failure.needsSignIn(domain: .cron))
                case .backend:
                    return .fail(error)
                }
            }
        case .legacy:
            guard let client else { return .none }
            return .legacy(client)
        case .missing:
            return .unavailable(.backendUpgradeRequired(domain: .cron, detail: missingDetail(for: .cron)))
        case .needsSignIn:
            if roster != nil {
                return .unavailable(.needsSignIn(domain: .cron))
            }
            return .none
        }
    }

    /// Active transport for scheduled jobs in the currently selected profile (`selectedProfile`),
    /// rather than the connection record's fixed `backendProfile`.
    var tasksSource: TasksSource {
        tasksSource(for: selectedProfile)
    }

    private func resolvedTasksProfile(_ profile: String?) -> String {
        if let trimmed = profile?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            return trimmed
        }
        return selectedProfile
    }
}
