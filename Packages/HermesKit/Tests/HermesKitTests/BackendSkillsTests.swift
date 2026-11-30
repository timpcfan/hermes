import Foundation
import Testing
@testable import HermesKit

/// Fixture loading and REST contract tests for backend model options, skills and toolsets.
@Suite("Backend skills, toolsets and model options", .serialized)
struct BackendSkillsTests {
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

    @Test func skillsFixtureDecodesTopLevelArray() async throws {
        let host = "backend-skills.test"
        defer { StubProtocol.removeRoute(host) }
        let fixture = try loadFixture("skills.json")
        let client = makeClient(host: host) { _ in .init(status: 200, body: fixture) }

        let skills = try await client.skills(profile: "researcher")
        #expect(skills.count == 5)

        let gh = try #require(skills.first { $0.name == "github-pr-workflow" })
        #expect(gh.enabled == true)
        #expect(gh.locked == false)
        #expect(gh.usage == 14)
        #expect(gh.provenance == "bundled")
        #expect(gh.category == "software-development")

        let watcher = try #require(skills.first { $0.name == "blogwatcher" })
        #expect(watcher.enabled == false)
        #expect(watcher.provenance == "external")

        let synology = try #require(skills.first { $0.name == "synology" })
        #expect(synology.locked == true)
        #expect(synology.provenance == "agent")

        let req = try #require(StubProtocol.requests(for: host).last)
        #expect(req.url?.path() == "/api/skills")
        #expect(req.url?.query() == "profile=researcher")
        #expect(req.value(forHTTPHeaderField: "X-Hermes-Session-Token") == "test-token")
    }

    @Test func skillDecodesWhenOptionalBackendFieldsAreOmitted() throws {
        let minimal = Data(#"[{"name":"minimal-skill","description":"Minimal"}]"#.utf8)
        let skills = try JSONDecoder().decode([Skill].self, from: minimal)
        let skill = try #require(skills.first)
        #expect(skill.name == "minimal-skill")
        #expect(skill.description == "Minimal")
        #expect(skill.enabled == nil)
        #expect(skill.locked == nil)
        #expect(skill.usage == nil)
        #expect(skill.provenance == nil)
    }

    @Test func setSkillEnabledSendsTogglePut() async throws {
        let host = "backend-skills-toggle.test"
        defer { StubProtocol.removeRoute(host) }
        let client = makeClient(host: host) { _ in
            .init(status: 200, body: Data(#"{"ok":true,"name":"arxiv","enabled":false}"#.utf8))
        }

        try await client.setSkillEnabled(false, name: "arxiv", profile: "writer")
        let req = try #require(StubProtocol.requests(for: host).last)
        #expect(req.httpMethod == "PUT")
        #expect(req.url?.path() == "/api/skills/toggle")
        #expect(req.url?.query() == "profile=writer")
        let body = try #require(JSONValue.parse(req.httpBody ?? Data()))
        #expect(body["name"] == .string("arxiv"))
        #expect(body["enabled"] == .bool(false))
        #expect(body["profile"] == .string("writer"))
    }

    @Test func toolsetsFixtureDecodesTopLevelArray() async throws {
        let host = "backend-toolsets.test"
        defer { StubProtocol.removeRoute(host) }
        let fixture = try loadFixture("toolsets.json")
        let client = makeClient(host: host) { _ in .init(status: 200, body: fixture) }

        let toolsets = try await client.toolsets(profile: "default")
        #expect(toolsets.count == 4)

        let core = try #require(toolsets.first { $0.name == "core" })
        #expect(core.enabled == true)
        #expect(core.available == true)
        #expect(core.configured == true)
        #expect(core.platform == "cli")
        #expect(core.platformLabel == "CLI")
        #expect(core.tools?.contains("terminal") == true)

        let browser = try #require(toolsets.first { $0.name == "browser" })
        #expect(browser.enabled == false)
        #expect(browser.configured == false)

        let req = try #require(StubProtocol.requests(for: host).last)
        #expect(req.url?.path() == "/api/tools/toolsets")
        #expect(req.url?.query() == "profile=default")
    }

    @Test func setToolsetEnabledSendsPutToNamedPath() async throws {
        let host = "backend-toolsets-toggle.test"
        defer { StubProtocol.removeRoute(host) }
        let client = makeClient(host: host) { _ in
            .init(status: 200, body: Data(#"{"ok":true,"name":"browser","platform":"cli","enabled":true}"#.utf8))
        }

        try await client.setToolsetEnabled(true, name: "browser", profile: nil)
        let req = try #require(StubProtocol.requests(for: host).last)
        #expect(req.httpMethod == "PUT")
        #expect(req.url?.path() == "/api/tools/toolsets/browser")
        #expect(req.url?.query() == nil)
        let body = try #require(JSONValue.parse(req.httpBody ?? Data()))
        #expect(body["enabled"] == .bool(true))
        #expect(body["profile"] == nil)
    }

    @Test func modelOptionsFixtureDecodesWithModelOptionsRead() async throws {
        let host = "backend-models.test"
        defer { StubProtocol.removeRoute(host) }
        let fixture = try loadFixture("model-options.json")
        let client = makeClient(host: host) { _ in .init(status: 200, body: fixture) }

        let raw = try await client.modelOptionsJSON(refresh: true, profile: "ops")
        let options = try ModelOptions.read(raw)
        #expect(options.provider == "openrouter")
        #expect(options.model == "anthropic/claude-sonnet-4.6")
        #expect(options.providers.count == 3)
        #expect(options.usableProviders.map(\.slug) == ["openrouter", "nous"])

        let req = try #require(StubProtocol.requests(for: host).last)
        #expect(req.url?.path() == "/api/model/options")
        let query = req.url?.query() ?? ""
        #expect(query.contains("include_unconfigured=false"))
        #expect(query.contains("refresh=1"))
        #expect(query.contains("profile=ops"))
    }
}
