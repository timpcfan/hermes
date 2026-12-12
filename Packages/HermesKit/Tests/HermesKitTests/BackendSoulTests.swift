import Foundation
import Testing
@testable import HermesKit

/// Contract tests for `BackendClient.profileSoul(_:)` (issue #10).
///
/// The gateway's dedicated SOUL endpoint resolves the file inside the named
/// profile's own directory (`_resolve_profile_dir(name)/SOUL.md`). The generic
/// `/api/fs/read-text` endpoint resolves a *relative* path against the gateway
/// process's cwd, so reading `SOUL.md` that way returns the launch profile's
/// file for every profile. These tests pin the dedicated endpoint: two
/// profiles must come back with their own text, a missing file must come back
/// as `exists == false` (not an error), and an unknown profile must surface
/// the gateway's 404.
@Suite("Backend profile SOUL", .serialized)
struct BackendSoulTests {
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

    @Test func eachProfileReadsItsOwnSoul() async throws {
        let host = "backend-soul-per-profile.test"
        defer { StubProtocol.removeRoute(host) }
        let client = makeClient(host: host) { request in
            switch request.url?.path() {
            case "/api/profiles/default/soul":
                return .init(status: 200, body: Data(#"{"content":"You are Hermes, the everyday assistant.","exists":true}"#.utf8))
            case "/api/profiles/researcher/soul":
                return .init(status: 200, body: Data(#"{"content":"You are Research Buddy. You dig through papers and the web for answers, and you cite what you find.","exists":true}"#.utf8))
            default:
                return .init(status: 404, body: Data(#"{"detail":"Not found"}"#.utf8))
            }
        }

        let defaultSoul = try await client.profileSoul("default")
        #expect(defaultSoul.exists == true)
        #expect(defaultSoul.content == "You are Hermes, the everyday assistant.")

        let researcherSoul = try await client.profileSoul("researcher")
        #expect(researcherSoul.exists == true)
        #expect(researcherSoul.content == "You are Research Buddy. You dig through papers and the web for answers, and you cite what you find.")
        #expect(researcherSoul.content != defaultSoul.content)

        let requests = StubProtocol.requests(for: host)
        #expect(requests.map { $0.url?.path() } == ["/api/profiles/default/soul", "/api/profiles/researcher/soul"])
    }

    @Test func missingSoulIsNotAnError() async throws {
        let host = "backend-soul-missing.test"
        defer { StubProtocol.removeRoute(host) }
        let client = makeClient(host: host) { _ in
            .init(status: 200, body: Data(#"{"content":"","exists":false}"#.utf8))
        }

        let soul = try await client.profileSoul("writer")
        #expect(soul.exists == false)
        #expect(soul.content == "")
    }

    @Test func unknownProfileSurfacesTheGateways404() async throws {
        let host = "backend-soul-unknown.test"
        defer { StubProtocol.removeRoute(host) }
        let client = makeClient(host: host) { _ in
            .init(status: 404, body: Data(#"{"detail":"Profile 'ghost' does not exist."}"#.utf8))
        }

        await #expect(throws: BackendClient.Failure.http(404, "Profile 'ghost' does not exist.")) {
            _ = try await client.profileSoul("ghost")
        }
        let req = try #require(StubProtocol.requests(for: host).last)
        #expect(req.url?.path() == "/api/profiles/ghost/soul")
    }

    @Test func profileNameIsPathEscaped() async throws {
        let host = "backend-soul-escaped.test"
        defer { StubProtocol.removeRoute(host) }
        let client = makeClient(host: host) { _ in
            .init(status: 200, body: Data(#"{"content":"x","exists":true}"#.utf8))
        }

        _ = try await client.profileSoul("my_profile-2")
        let req = try #require(StubProtocol.requests(for: host).last)
        #expect(req.url?.absoluteString.hasSuffix("/api/profiles/my_profile-2/soul") == true)
    }
}
