import Foundation
import Testing
@testable import HermesKit

/// The snooze plugin's routes and the two session routes Snoozed leans on
/// (`docs/inbox.md` §2a Snoozed): what goes out, and what the app reads back.
@Suite("Backend snooze", .serialized)
struct BackendSnoozeTests {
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

    private func queryItems(of request: URLRequest) -> [String: String] {
        guard let url = request.url,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return [:] }
        return Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }

    private func body(of request: URLRequest) throws -> JSONValue {
        try JSONValue.decode(try #require(request.httpBody))
    }

    // MARK: List

    @Test func listAsksForOneProfileAndStampsItsEntries() async throws {
        let host = "backend-snooze-list.test"
        defer { StubProtocol.removeRoute(host) }

        let client = makeClient(host: host) { request in
            let body = """
            {
              "schema_version": 1,
              "server_time": 1764000300,
              "entries": [
                {"stable_id": "s1", "session_id": "s1", "since": 1764000000, "until": 1764003600, "updated_at": 1764000000},
                {"stable_id": "s2", "session_id": "s2", "profile": "ada", "since": 1764000100, "until": null, "updated_at": 1764000100}
              ]
            }
            """
            return .init(status: 200, body: Data(body.utf8))
        }

        let page = try await client.snoozedList(profile: "ada")
        #expect(page.isSupported)
        #expect(page.serverTime == Date(timeIntervalSince1970: 1_764_000_300))
        #expect(page.entries.map(\.stableID) == ["s1", "s2"])
        #expect(page.entries.map(\.profile) == ["ada", "ada"])
        #expect(page.entries[0].until == Date(timeIntervalSince1970: 1_764_003_600))

        let request = try #require(StubProtocol.requests(for: host).first)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.path() == "/api/plugins/hermes-snooze/list")
        #expect(queryItems(of: request) == ["profile": "ada"])
    }

    // MARK: Snooze

    @Test func snoozePostsTheRecordAndAdoptsThePluginsAnswer() async throws {
        let host = "backend-snooze-write.test"
        defer { StubProtocol.removeRoute(host) }

        let client = makeClient(host: host) { request in
            let body = """
            {"ok": true, "entry": {"stable_id": "s1", "session_id": "s1", "profile": "ada",
              "since": 1764000005, "until": 1764007200, "updated_at": 1764000005}}
            """
            return .init(status: 200, body: Data(body.utf8))
        }

        let entry = try await client.snooze(stableID: "s1", sessionID: "s1", profile: "ada",
                                            until: Date(timeIntervalSince1970: 1_764_007_200))
        #expect(entry.stableID == "s1")
        #expect(entry.profile == "ada")
        #expect(entry.since == Date(timeIntervalSince1970: 1_764_000_005))
        #expect(entry.until == Date(timeIntervalSince1970: 1_764_007_200))

        let request = try #require(StubProtocol.requests(for: host).first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/api/plugins/hermes-snooze/snooze")
        // The gateway picks the profile's plugin host by the query; the body's `profile` is not
        // enough, or the record lands in the launch profile's store (`docs/inbox.md` §2a).
        #expect(queryItems(of: request) == ["profile": "ada"])
        let sent = try body(of: request)
        #expect(sent["profile"]?.stringValue == "ada")
        #expect(sent["stable_id"]?.stringValue == "s1")
        #expect(sent["session_id"]?.stringValue == "s1")
        #expect(sent["until"]?.doubleValue == 1_764_007_200)
    }

    @Test func anIndefiniteSnoozeSendsANullUntil() async throws {
        let host = "backend-snooze-forever.test"
        defer { StubProtocol.removeRoute(host) }

        let client = makeClient(host: host) { _ in
            let body = """
            {"ok": true, "entry": {"stable_id": "s1", "session_id": "s1", "profile": "default",
              "since": 1764000005, "until": null, "updated_at": 1764000005}}
            """
            return .init(status: 200, body: Data(body.utf8))
        }

        _ = try await client.snooze(stableID: "s1", sessionID: "s1", profile: "default", until: nil)
        let request = try #require(StubProtocol.requests(for: host).first)
        #expect(queryItems(of: request) == ["profile": "default"])
        let sent = try body(of: request)
        #expect(sent["until"] == .null)
    }

    // MARK: Un-snooze

    @Test func unsnoozeSendsTheCountdownAsItsLockAndReportsTheDeletion() async throws {
        let host = "backend-snooze-remove.test"
        defer { StubProtocol.removeRoute(host) }

        let client = makeClient(host: host) { _ in
            .init(status: 200, body: Data(#"{"ok": true, "deleted": true}"#.utf8))
        }

        let outcome = try await client.unsnooze(stableID: "s1", profile: "ada",
                                                expectedUntil: Date(timeIntervalSince1970: 1_764_007_200))
        #expect(outcome == .deleted(true))
        let request = try #require(StubProtocol.requests(for: host).first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/api/plugins/hermes-snooze/unsnooze")
        #expect(queryItems(of: request) == ["profile": "ada"])
        let sent = try body(of: request)
        #expect(sent["stable_id"]?.stringValue == "s1")
        #expect(sent["expected_until"]?.doubleValue == 1_764_007_200)

        // A record that was already gone answers `deleted: false`, not a 404.
        StubProtocol.lock.withLock {
            StubProtocol.routes[host] = { _ in .init(status: 200, body: Data(#"{"ok": true, "deleted": false}"#.utf8)) }
        }
        let gone = try await client.unsnooze(stableID: "s1", profile: "ada", expectedUntil: nil)
        #expect(gone == .deleted(false))
    }

    @Test func aConflictReadsTheCurrentRecordForTheCallerToAdopt() async throws {
        let host = "backend-snooze-conflict.test"
        defer { StubProtocol.removeRoute(host) }

        let client = makeClient(host: host) { request in
            if request.url?.path() == "/api/plugins/hermes-snooze/unsnooze" {
                return .init(status: 409, body: Data(#"""
                {"ok": false, "current": {"stable_id": "s1", "session_id": "s1", "profile": "ada",
                  "since": 1764000010, "until": 1764300000, "updated_at": 1764000010}}
                """#.utf8))
            }
            let body = """
            {"schema_version": 1, "server_time": 1764000300, "entries": [
              {"stable_id": "s1", "session_id": "s1", "profile": "ada",
               "since": 1764000010, "until": 1764300000, "updated_at": 1764000010}
            ]}
            """
            return .init(status: 200, body: Data(body.utf8))
        }

        let outcome = try await client.unsnooze(stableID: "s1", profile: "ada",
                                                expectedUntil: Date(timeIntervalSince1970: 1_764_007_200))
        let current = try #require({ if case .conflict(let entry) = outcome { return entry } else { return nil } }())
        #expect(current.until == Date(timeIntervalSince1970: 1_764_300_000))

        let requests = StubProtocol.requests(for: host)
        #expect(requests.count == 2)
        #expect(queryItems(of: requests[0]) == ["profile": "ada"])
        #expect(requests[1].url?.path() == "/api/plugins/hermes-snooze/list")
        #expect(queryItems(of: requests[1]) == ["profile": "ada"])
    }

    @Test func aConflictWithAnUnreadableListStillReportsTheConflict() async throws {
        let host = "backend-snooze-conflict-away.test"
        defer { StubProtocol.removeRoute(host) }

        let client = makeClient(host: host) { request in
            if request.url?.path() == "/api/plugins/hermes-snooze/unsnooze" {
                return .init(status: 409, body: Data(#"{"ok": false, "current": {"stable_id": "s1"}}"#.utf8))
            }
            return .init(status: 500, body: Data(#"{"detail": "boom"}"#.utf8))
        }

        let outcome = try await client.unsnooze(stableID: "s1", profile: "ada", expectedUntil: nil)
        #expect(outcome == .conflict(nil))
        // A 5xx is never read as "the plugin isn't installed".
        #expect(StubProtocol.requests(for: host).count == 2)
    }

    // MARK: Session routes

    @Test func latestDescendantAnswersTheNewIdOrNilWhenThereIsNone() async throws {
        let host = "backend-snooze-descendant.test"
        defer { StubProtocol.removeRoute(host) }

        let client = makeClient(host: host) { request in
            if request.url?.path() == "/api/sessions/old/latest-descendant" {
                return .init(status: 200, body: Data(#"{"requested_session_id": "old", "session_id": "new", "path": ["old", "new"], "changed": true}"#.utf8))
            }
            return .init(status: 404, body: Data(#"{"detail": "Session not found"}"#.utf8))
        }

        #expect(try await client.latestDescendant(sessionID: "old", profile: "ada") == "new")
        #expect(try await client.latestDescendant(sessionID: "none", profile: "ada") == nil)
        let request = try #require(StubProtocol.requests(for: host).first)
        #expect(request.url?.path() == "/api/sessions/old/latest-descendant")
        #expect(queryItems(of: request) == ["profile": "ada"])
    }

    @Test func mutationSnapshotDecodesTheFence() async throws {
        let host = "backend-snooze-fence.test"
        defer { StubProtocol.removeRoute(host) }

        let client = makeClient(host: host) { _ in
            .init(status: 200, body: Data(#"{"session_id": "s1", "exists": true, "runtime_revision": 41, "runtime_generation": 2}"#.utf8))
        }

        let snapshot = try await client.mutationSnapshot(sessionID: "s1", profile: "ada")
        #expect(snapshot == MutationSnapshot(exists: true, revision: 41, generation: 2))
        let request = try #require(StubProtocol.requests(for: host).first)
        #expect(request.url?.path() == "/api/sessions/s1/mutation-snapshot")
        #expect(queryItems(of: request) == ["profile": "ada"])
    }
}
