import Foundation
import Synchronization
import Testing
@testable import HermesKit

/// Pagination and decoding tests for `BackendClient.sessionPage(limit:offset:profile:)`.
@Suite("Backend session paging", .serialized)
struct BackendSessionsTests {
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

    @Test func sessionPagePaginatesTwoPagesWithTotal() async throws {
        let host = "backend-sessions-pages.test"
        defer { StubProtocol.removeRoute(host) }

        let client = makeClient(host: host) { request in
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let offset = Int(query.first { $0.name == "offset" }?.value ?? "0") ?? 0
            if offset == 0 {
                let body = """
                {
                  "sessions": [
                    {"id": "s1", "title": "First", "last_active": 1760000300, "last_read_at": 1760000100},
                    {"not_a_session": true},
                    {"id": "s2", "title": "Second", "last_active": 1760000200, "last_read_at": null}
                  ],
                  "total": 3,
                  "limit": 2,
                  "offset": 0
                }
                """
                return .init(status: 200, body: Data(body.utf8))
            } else {
                let body = """
                {
                  "sessions": [
                    {"id": "s3", "title": "Third", "last_active": 1760000100}
                  ],
                  "total": 3,
                  "limit": 2,
                  "offset": 2
                }
                """
                return .init(status: 200, body: Data(body.utf8))
            }
        }

        let first = try await client.sessionPage(limit: 2, offset: 0, profile: "researcher")
        #expect(first.sessions.map(\.id) == ["s1", "s2"])
        #expect(first.hasMore == true)
        #expect(first.sessions[0].readMark == .readUntil(Date(timeIntervalSince1970: 1760000100)))
        #expect(first.sessions[1].readMark == .untracked)

        let second = try await client.sessionPage(limit: 2, offset: 2, profile: "researcher")
        #expect(second.sessions.map(\.id) == ["s3"])
        #expect(second.hasMore == false)

        let requests = StubProtocol.requests(for: host)
        #expect(requests.count == 2)
        let firstQuery = queryItems(of: requests[0])
        #expect(requests[0].url?.path() == "/api/sessions")
        #expect(firstQuery["order"] == "recent")
        #expect(firstQuery["limit"] == "2")
        #expect(firstQuery["offset"] == "0")
        #expect(firstQuery["profile"] == "researcher")
        let secondQuery = queryItems(of: requests[1])
        #expect(secondQuery["limit"] == "2")
        #expect(secondQuery["offset"] == "2")
        #expect(secondQuery["profile"] == "researcher")
    }

    @Test func sessionPageTotalBoundaries() async throws {
        let host = "backend-sessions-boundary.test"
        defer { StubProtocol.removeRoute(host) }

        let client = makeClient(host: host) { request in
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let offset = Int(query.first { $0.name == "offset" }?.value ?? "0") ?? 0
            if offset == 0 {
                let body = """
                {
                  "sessions": [
                    {"id": "s1", "title": "One"},
                    {"id": "s2", "title": "Two"}
                  ],
                  "total": 2,
                  "limit": 2,
                  "offset": 0
                }
                """
                return .init(status: 200, body: Data(body.utf8))
            }
            let empty = """
            {"sessions": [], "total": 0, "limit": 50, "offset": 50}
            """
            return .init(status: 200, body: Data(empty.utf8))
        }

        let exact = try await client.sessionPage(limit: 2, offset: 0, profile: nil)
        #expect(exact.sessions.count == 2)
        #expect(exact.hasMore == false)

        let empty = try await client.sessionPage(limit: 50, offset: 50, profile: nil)
        #expect(empty.sessions.isEmpty)
        #expect(empty.hasMore == false)

        let req = try #require(StubProtocol.requests(for: host).first)
        #expect(queryItems(of: req)["profile"] == nil)
    }

    @Test func sessionPageWithoutTotalFallsBackToCountEqualsLimitAndClampsLimit() async throws {
        let host = "backend-sessions-nototal.test"
        defer { StubProtocol.removeRoute(host) }

        let client = makeClient(host: host) { request in
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let limit = Int(query.first { $0.name == "limit" }?.value ?? "0") ?? 0
            let offset = Int(query.first { $0.name == "offset" }?.value ?? "0") ?? 0
            if limit == 100 && offset == 0 {
                let rows = (0..<100).map { #"{"id":"s\#($0)"}"# }.joined(separator: ",")
                return .init(status: 200, body: Data(#"{"sessions":[\#(rows)]}"#.utf8))
            }
            if offset == 0 {
                return .init(status: 200, body: Data(#"{"sessions":[{"id":"a"},{"id":"b"}]}"#.utf8))
            }
            return .init(status: 200, body: Data(#"{"sessions":[{"id":"c"}]}"#.utf8))
        }

        // Requesting 200 clamps to 100; returning 100 rows without `total` implies `hasMore == true`.
        let clamped = try await client.sessionPage(limit: 200, offset: 0, profile: nil)
        #expect(clamped.sessions.count == 100)
        #expect(clamped.hasMore == true)

        // Returning `sessions.count == limit` without `total` sets `hasMore == true`.
        let full = try await client.sessionPage(limit: 2, offset: 0, profile: nil)
        #expect(full.sessions.count == 2)
        #expect(full.hasMore == true)

        // Returning fewer than `limit` without `total` sets `hasMore == false`.
        let short = try await client.sessionPage(limit: 2, offset: 2, profile: nil)
        #expect(short.sessions.count == 1)
        #expect(short.hasMore == false)

        let requests = StubProtocol.requests(for: host)
        #expect(queryItems(of: requests[0])["limit"] == "100")
        #expect(queryItems(of: requests[1])["limit"] == "2")
        #expect(queryItems(of: requests[2])["offset"] == "2")
    }

    @Test func patchSessionSendsOnlyNonNilFieldsAndDecodesReceipt() async throws {
        let host = "backend-sessions-patch.test"
        defer { StubProtocol.removeRoute(host) }

        let client = makeClient(host: host) { request in
            let body = try? JSONDecoder().decode(JSONValue.self, from: request.httpBody ?? Data())
            let title = body?["title"]?.stringValue ?? "Kept"
            var receipt: [String: JSONValue] = ["ok": .bool(true), "title": .string(title)]
            if let pinned = body?["pinned"] { receipt["pinned"] = pinned }
            if let archived = body?["archived"] { receipt["archived"] = archived }
            let encoded = (try? JSONEncoder().encode(JSONValue.object(receipt))) ?? Data()
            return .init(status: 200, body: encoded)
        }

        let receipt1 = try await client.patchSession(id: "sess_1", title: "Renamed")
        #expect(receipt1["ok"]?.boolValue == true)
        #expect(receipt1["title"]?.stringValue == "Renamed")

        let receipt2 = try await client.patchSession(
            id: "sess_2",
            archived: true,
            pinned: true,
            profile: "researcher",
            requestID: "req-42",
            expectedRevision: 7
        )
        #expect(receipt2["ok"]?.boolValue == true)
        #expect(receipt2["pinned"]?.boolValue == true)
        #expect(receipt2["archived"]?.boolValue == true)

        let requests = StubProtocol.requests(for: host)
        #expect(requests.count == 2)
        #expect(requests[0].httpMethod == "PATCH")
        #expect(requests[0].url?.path() == "/api/sessions/sess_1")
        let body1 = try JSONValue.decode(try #require(requests[0].httpBody))
        if case .object(let dict1) = body1 {
            #expect(Set(dict1.keys) == ["title"])
            #expect(dict1["title"] == .string("Renamed"))
        } else {
            Issue.record("Expected JSON object body")
        }

        #expect(requests[1].httpMethod == "PATCH")
        #expect(requests[1].url?.path() == "/api/sessions/sess_2")
        let body2 = try JSONValue.decode(try #require(requests[1].httpBody))
        if case .object(let dict2) = body2 {
            #expect(Set(dict2.keys) == ["archived", "pinned", "profile", "request_id", "expected_revision"])
            #expect(dict2["archived"] == .bool(true))
            #expect(dict2["pinned"] == .bool(true))
            #expect(dict2["profile"] == .string("researcher"))
            #expect(dict2["request_id"] == .string("req-42"))
            #expect(dict2["expected_revision"] == .number(7))
            #expect(dict2["title"] == nil)
            #expect(dict2["hidden"] == nil)
            #expect(dict2["unread"] == nil)
        } else {
            Issue.record("Expected JSON object body")
        }
    }

    @Test func fencedPatchSessionRetriesOnRevisionConflictAndFallsBackWhenSnapshotUnrouted() async throws {
        let host = "backend-sessions-fenced.test"
        defer { StubProtocol.removeRoute(host) }

        let patchAttempts = Mutex(0)
        let client = makeClient(host: host) { request in
            let path = request.url?.path() ?? ""
            if path == "/api/sessions/s1/mutation-snapshot" {
                let rev = patchAttempts.withLock { $0 } == 0 ? 1 : 2
                return .init(status: 200, body: Data(#"{"exists":true,"runtime_revision":\#(rev),"runtime_generation":0}"#.utf8))
            }
            if path == "/api/sessions/s1", request.httpMethod == "PATCH" {
                let attempt = patchAttempts.withLock { count -> Int in
                    count += 1
                    return count
                }
                if attempt == 1 {
                    return .init(status: 409, body: Data(#"{"detail":"revision_conflict"}"#.utf8))
                }
                return .init(status: 200, body: Data(#"{"ok":true,"pinned":true}"#.utf8))
            }
            if path == "/api/sessions/s2/mutation-snapshot" {
                return .init(status: 404, body: Data(#"{"detail":"No such API endpoint: /api/sessions/s2/mutation-snapshot"}"#.utf8))
            }
            if path == "/api/sessions/s2", request.httpMethod == "PATCH" {
                return .init(status: 200, body: Data(#"{"ok":true,"title":"Plain edit"}"#.utf8))
            }
            return .init(status: 404, body: Data())
        }

        let r1 = try await client.fencedPatchSession(id: "s1", pinned: true, profile: "default")
        #expect(r1["pinned"]?.boolValue == true)
        #expect(patchAttempts.withLock { $0 } == 2)

        let r2 = try await client.fencedPatchSession(id: "s2", title: "Plain edit")
        #expect(r2["title"]?.stringValue == "Plain edit")
    }

    @Test func deleteSessionAndSingleSessionMetadataUseBackendRoutes() async throws {
        let host = "backend-sessions-del-get.test"
        defer { StubProtocol.removeRoute(host) }

        let client = makeClient(host: host) { request in
            if request.httpMethod == "GET", request.url?.path() == "/api/sessions/s9" {
                let body = """
                {"id":"s9","title":"Updated title","model":"anthropic/claude-sonnet-4.6","message_count":4,"pinned":true}
                """
                return .init(status: 200, body: Data(body.utf8))
            }
            if request.httpMethod == "DELETE", request.url?.path() == "/api/sessions/s9" {
                return .init(status: 200, body: Data(#"{"ok":true}"#.utf8))
            }
            return .init(status: 404, body: Data(#"{"detail":"Session not found"}"#.utf8))
        }

        let session = try await client.session(id: "s9", profile: "researcher")
        #expect(session.id == "s9")
        #expect(session.title == "Updated title")
        #expect(session.model == "anthropic/claude-sonnet-4.6")
        #expect(session.messageCount == 4)
        #expect(session.pinned == true)

        try await client.deleteSession(id: "s9", profile: "researcher")

        let requests = StubProtocol.requests(for: host)
        #expect(requests.count == 2)
        #expect(requests[0].httpMethod == "GET")
        #expect(queryItems(of: requests[0])["profile"] == "researcher")
        #expect(requests[1].httpMethod == "DELETE")
        #expect(queryItems(of: requests[1])["profile"] == "researcher")
    }

    @Test func backendOnlyListsSessionsWithoutLegacyKeyWhileDualLegacyFallsBackOn404() async throws {
        let backendHost = "backend-v2-smoke.test"
        let legacyHost = "legacy-v2-fallback.test"
        defer {
            StubProtocol.removeRoute(backendHost)
            StubProtocol.removeRoute(legacyHost)
        }

        let backendClient = makeClient(host: backendHost) { request in
            switch request.url?.path() {
            case "/api/status":
                return .init(status: 200, body: Data(#"{"version":"0.21.6","auth_required":false}"#.utf8))
            case "/api/sessions":
                return .init(status: 200, body: Data(#"{"sessions":[{"id":"b1","title":"Backend Only"}],"total":1,"limit":20,"offset":0}"#.utf8))
            default:
                return .init(status: 404, body: Data(#"{"detail":"No such API endpoint"}"#.utf8))
            }
        }

        // Pure-backend v2 record (no baseURL, no API key): lists sessions over backend with zero legacy calls.
        let pureBot = BotConfiguration(
            name: "Pure",
            accent: "gold",
            backend: BackendLink(url: URL(string: "http://\(backendHost):9119")!, signIn: .token)
        )
        #expect(pureBot.connectionKind == .backendOnly)
        #expect(pureBot.baseURL == nil)
        #expect(!pureBot.legacy)

        let status = try await backendClient.status()
        #expect(status.version == "0.21.6")
        let decisionPure = BackendCapabilities.decide(domain: .sessions, probe: .unprobed, hasBackendSession: true, hasLegacyAPIKey: false)
        #expect(decisionPure == .backend)
        let page = try await backendClient.sessionPage(limit: 20, offset: 0, profile: nil)
        #expect(page.sessions.map(\.id) == ["b1"])
        #expect(StubProtocol.requests(for: legacyHost).isEmpty)

        // Dual legacy record (has API key): unrouted 404 from backend classifies as `.missing` and routes to `.legacy`.
        let oldBackendClient = makeClient(host: legacyHost) { _ in
            .init(status: 404, body: Data(#"{"detail":"No such API endpoint: /api/sessions"}"#.utf8))
        }
        do {
            _ = try await oldBackendClient.sessionPage(limit: 20, offset: 0, profile: nil)
            Issue.record("Expected unrouted 404 from old backend")
        } catch {
            let probe = BackendCapabilities.classifyProbe(from: error)
            let dualDecision = BackendCapabilities.decide(domain: .sessions, probe: probe, hasBackendSession: true, hasLegacyAPIKey: true)
            #expect(dualDecision == .legacy)
            let pureDecision = BackendCapabilities.decide(domain: .sessions, probe: probe, hasBackendSession: true, hasLegacyAPIKey: false)
            guard case .missing = pureDecision else {
                Issue.record("Expected pure backend to fail explicitly with .missing, got \(pureDecision)")
                return
            }
        }
    }
}
