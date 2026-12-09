import Foundation
import Testing
@testable import HermesKit

/// One new chat's `session.create` for the dispatcher serving the socket (`docs/sessions-and-models.md`
/// §2): the legacy one opens a fixed key set that spells the platform `desktop`, the effort
/// `reasoning_effort` and the retry `idempotency_key`; the session authority (Hermes Agent 0.23.3
/// and newer) accepts only its own names — `gui` for the same surface, `reasoning`, `request_id` —
/// and refuses the legacy spellings as 4001 `invalid_params`.
@Suite("A new chat's session.create")
struct SessionCreateContractTests {
    @Test func aLegacySocketGetsTheKeysItAlwaysGot() {
        let create = SessionCreateContract(
            profile: "paimon", model: "auto/deepseek-v4.1-flash", provider: "magpie",
            reasoningEffort: .medium, idempotencyKey: "key-1"
        )
        #expect(create.params(sessionAuthority: false) == [
            "profile": .string("paimon"),
            "model": .string("auto/deepseek-v4.1-flash"),
            "provider": .string("magpie"),
            "source": .string("desktop"),
            "idempotency_key": .string("key-1"),
            "reasoning_effort": .string("medium"),
        ])
    }

    @Test func theSessionAuthorityGetsItsOwnNamesForTheSameThreeDecisions() {
        let create = SessionCreateContract(
            profile: "paimon", model: "auto/deepseek-v4.1-flash", provider: "magpie",
            reasoningEffort: .medium, idempotencyKey: "key-1"
        )
        let params = create.params(sessionAuthority: true)
        #expect(params["source"] == .string("gui"))
        #expect(params["request_id"] == .string("key-1"))
        #expect(params["reasoning"] == .string("medium"))
        // The legacy spellings are what it refuses.
        #expect(params["idempotency_key"] == nil)
        #expect(params["reasoning_effort"] == nil)
        #expect(params["model"] == .string("auto/deepseek-v4.1-flash"))
        #expect(params["provider"] == .string("magpie"))
    }

    @Test func anAbsentEffortRidesNeitherWay() {
        let create = SessionCreateContract(idempotencyKey: "key-1")
        #expect(create.params(sessionAuthority: false)["reasoning_effort"] == nil)
        #expect(create.params(sessionAuthority: true)["reasoning"] == nil)
    }

    @Test func everyCreateSaysWhereItCameFromEitherWay() {
        let create = SessionCreateContract(idempotencyKey: "key-1")
        // The legacy label, and the authority's name for the same surface (`SURFACES` maps
        // `gui` to `desktop`): both stamp the row `desktop`.
        #expect(create.params(sessionAuthority: false)["source"] == .string("desktop"))
        #expect(create.params(sessionAuthority: true)["source"] == .string("gui"))
    }

    @Test func aBotChatsCreateKeepsItsHiddenTitle() {
        let create = SessionCreateContract(
            profile: "work", idempotencyKey: "key-2", title: "Bot Chat", hidden: true, followProfileConfig: true
        )
        for authority in [false, true] {
            let params = create.params(sessionAuthority: authority)
            #expect(params["profile"] == .string("work"))
            #expect(params["title"] == .string("Bot Chat"))
            #expect(params["hidden"] == .bool(true))
            #expect(params["follow_profile_config"] == .bool(true))
        }
    }

    @Test func theRetryCarriesTheSameKeyBothWays() {
        // A create whose answer was lost must ask for the chat that already exists, on either
        // dispatcher: the legacy `idempotency_key`, the authority's `request_id`.
        let create = SessionCreateContract(idempotencyKey: "same-key")
        #expect(create.params(sessionAuthority: false)["idempotency_key"] == .string("same-key"))
        #expect(create.params(sessionAuthority: true)["request_id"] == .string("same-key"))
    }
}
