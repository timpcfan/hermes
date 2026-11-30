import Foundation
import Testing
@testable import HermesKit

/// Backend Cron CRUD decoding tests and HTTP error / `isUnroutedPath` semantics.
@Suite("Backend cron and error mapping", .serialized)
struct BackendCronAndErrorsTests {
    private func loadFixture(_ name: String) throws -> Data {
        let url = try #require(
            Bundle.module.url(forResource: "Fixtures/backend/\(name)", withExtension: nil),
            "Missing fixture Fixtures/backend/\(name)"
        )
        return try Data(contentsOf: url)
    }

    private func makeClient(
        host: String,
        handler: @escaping @Sendable (URLRequest) -> StubProtocol.Response
    ) -> BackendClient {
        StubProtocol.lock.withLock { StubProtocol.routes[host] = handler }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return BackendClient(
            baseURL: URL(string: "http://\(host):9119")!,
            credential: .sessionToken("test-token"),
            session: URLSession(configuration: configuration)
        )
    }

    @Test func cronJobsFixtureDecodesTopLevelArray() async throws {
        let host = "backend-cron-list.test"
        defer { StubProtocol.removeRoute(host) }
        let fixture = try loadFixture("cron-jobs.json")
        let client = makeClient(host: host) { _ in .init(status: 200, body: fixture) }

        let jobs = try await client.cronJobs(profile: "default")
        #expect(jobs.count == 2)

        let brief = try #require(jobs.first { $0.id == "job_brief" })
        #expect(brief.name == "Morning briefing")
        #expect(brief.scheduleDisplay == "every day at 07:30")
        #expect(brief.enabled == true)
        #expect(brief.state == "scheduled")
        #expect(brief.deliver == "telegram")
        #expect(brief.repeatCompleted == 41)
        #expect(brief.lastStatus == "ok")

        let backup = try #require(jobs.first { $0.id == "job_backup" })
        #expect(backup.name == "Check NAS backups")
        #expect(backup.scheduleDisplay == "0 6 * * *")
        #expect(backup.enabled == false)
        #expect(backup.isPaused == true)
        #expect(backup.hasFailed == true)
        #expect(backup.skills == ["synology"])

        let req = try #require(StubProtocol.requests(for: host).last)
        #expect(req.url?.path() == "/api/cron/jobs")
        #expect(req.url?.query() == "profile=default")
    }

    @Test func cronWriteOperationsUseBareObjectsAndExpectedPaths() async throws {
        let host = "backend-cron-crud.test"
        defer { StubProtocol.removeRoute(host) }
        let sampleJob = Data(#"""
        {
          "id": "job_new",
          "name": "Hydrate",
          "prompt": "Drink water",
          "skills": ["arxiv"],
          "schedule": {"kind": "interval", "expr": "every 2h", "display": "every 2h"},
          "schedule_display": "every 2h",
          "repeat": {"times": null, "completed": 0},
          "enabled": true,
          "state": "scheduled",
          "deliver": "local"
        }
        """#.utf8)
        let pausedJob = Data(#"""
        {
          "id": "job_new",
          "name": "Hydrate",
          "prompt": "Drink water",
          "skills": ["arxiv"],
          "schedule_display": "every 2h",
          "enabled": false,
          "state": "paused",
          "deliver": "local"
        }
        """#.utf8)

        let client = makeClient(host: host) { request in
            let path = request.url?.path() ?? ""
            if request.httpMethod == "DELETE" {
                return .init(status: 200, body: Data(#"{"ok":true}"#.utf8))
            }
            if path.hasSuffix("/pause") {
                return .init(status: 200, body: pausedJob)
            }
            return .init(status: 200, body: sampleJob)
        }

        let created = try await client.createCronJob(
            NewCronJob(name: "Hydrate", schedule: "every 2h", prompt: "Drink water", skills: ["arxiv"]),
            profile: "default"
        )
        #expect(created.id == "job_new")
        #expect(created.scheduleDisplay == "every 2h")

        let updated = try await client.updateCronJob(
            id: "job_new",
            updates: ["name": .string("Hydrate often"), "schedule": .string("every 1h")],
            profile: "default"
        )
        #expect(updated.id == "job_new")

        let paused = try await client.pauseCronJob(id: "job_new", profile: "default")
        #expect(paused.enabled == false)
        #expect(paused.isPaused == true)

        let resumed = try await client.resumeCronJob(id: "job_new", profile: "default")
        #expect(resumed.enabled == true)

        let triggered = try await client.triggerCronJob(id: "job_new", profile: "default")
        #expect(triggered.id == "job_new")

        try await client.deleteCronJob(id: "job_new", profile: "default")

        let requests = StubProtocol.requests(for: host)
        #expect(requests.map { "\($0.httpMethod ?? "") \($0.url?.path() ?? "")" } == [
            "POST /api/cron/jobs",
            "PUT /api/cron/jobs/job_new",
            "POST /api/cron/jobs/job_new/pause",
            "POST /api/cron/jobs/job_new/resume",
            "POST /api/cron/jobs/job_new/trigger",
            "DELETE /api/cron/jobs/job_new",
        ])

        let updateBody = try #require(JSONValue.parse(requests[1].httpBody ?? Data()))
        #expect(updateBody["updates"]?["name"] == .string("Hydrate often"))
        #expect(updateBody["updates"]?["schedule"] == .string("every 1h"))
    }

    @Test func maps401And403And404And409Errors() async {
        let unauthHost = "backend-err-401.test"
        defer { StubProtocol.removeRoute(unauthHost) }
        let unauthClient = makeClient(host: unauthHost) { _ in
            .init(status: 401, body: Data(#"{"error":"unauthenticated","detail":"Unauthorized","reason":"no_cookie","login_url":"/login"}"#.utf8))
        }
        await #expect(throws: BackendClient.Failure.signInRequired) {
            _ = try await unauthClient.skills()
        }

        let forbiddenHost = "backend-err-403.test"
        defer { StubProtocol.removeRoute(forbiddenHost) }
        let forbiddenClient = makeClient(host: forbiddenHost) { _ in
            .init(status: 403, body: Data(#"{"detail":"Forbidden"}"#.utf8))
        }
        await #expect(throws: BackendClient.Failure.http(403, "Forbidden")) {
            _ = try await forbiddenClient.toolsets()
        }

        let unroutedHost = "backend-err-404-unrouted.test"
        defer { StubProtocol.removeRoute(unroutedHost) }
        let unroutedClient = makeClient(host: unroutedHost) { _ in
            .init(status: 404, body: Data(#"{"detail":"No such API endpoint: /api/skills"}"#.utf8))
        }
        do {
            _ = try await unroutedClient.skills()
            Issue.record("Expected 404 error")
        } catch let failure as BackendClient.Failure {
            #expect(failure == .http(404, "No such API endpoint: /api/skills"))
            #expect(failure.isUnroutedPath == true)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        let missingResourceHost = "backend-err-404-missing.test"
        defer { StubProtocol.removeRoute(missingResourceHost) }
        let missingResourceClient = makeClient(host: missingResourceHost) { _ in
            .init(status: 404, body: Data(#"{"detail":"Job not found"}"#.utf8))
        }
        do {
            _ = try await missingResourceClient.pauseCronJob(id: "missing")
            Issue.record("Expected 404 error")
        } catch let failure as BackendClient.Failure {
            #expect(failure == .http(404, "Job not found"))
            #expect(failure.isUnroutedPath == false)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        let conflictHost = "backend-err-409.test"
        defer { StubProtocol.removeRoute(conflictHost) }
        let conflictClient = makeClient(host: conflictHost) { _ in
            .init(status: 409, body: Data(#"{"detail":"Job is already running or was claimed by another scheduler"}"#.utf8))
        }
        await #expect(throws: BackendClient.Failure.http(409, "Job is already running or was claimed by another scheduler")) {
            _ = try await conflictClient.triggerCronJob(id: "job_brief")
        }
    }

    @Test(arguments: [
        ("No such API endpoint: /api/skills", true),
        ("NO SUCH API ENDPOINT: /api/cron/jobs", true),
        ("Upstream endpoint is likely missing on this Hermes version", true),
        ("Headless backend (hermes serve): web UI disabled — use `hermes dashboard`", true),
        ("Job not found", false),
        ("Session not found", false),
        ("Not Found", false),
        ("Plugin not found", false),
    ])
    func isUnroutedPathRecognisesMissingRoutesOnly(detail: String, expected: Bool) {
        #expect(BackendClient.isUnroutedPath(detail) == expected)
        #expect(BackendClient.Failure.http(404, detail).isUnroutedPath == expected)
        #expect(BackendClient.Failure.http(403, detail).isUnroutedPath == false)
    }
}
