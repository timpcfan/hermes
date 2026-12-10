import Foundation
import Testing
@testable import HermesKit

@Suite("Profile session memory")
struct ProfileSessionMemoryTests {
    @Test("A chat is kept per profile and comes back as itself")
    func remembersAChat() {
        var memory = ProfileSessionMemory()
        memory.remember(.session("p:work:abc"), for: "work")
        #expect(memory.entry(for: "work") == .item(.session("p:work:abc")))
        #expect(memory.entry(for: "home") == nil)
    }

    @Test("The new-chat draft is remembered as a draft, not as nothing")
    func remembersTheDraft() {
        var memory = ProfileSessionMemory()
        memory.remember(nil, for: "work")
        #expect(memory.entry(for: "work") == .draft)
        // A profile that was never opened is different from one left on a draft.
        #expect(memory.entry(for: "home") == nil)
    }

    @Test("Profiles never share a screen")
    func profilesDoNotShare() {
        var memory = ProfileSessionMemory()
        memory.remember(.session("p:work:abc"), for: "work")
        memory.remember(.bot("researcher"), for: "researcher")
        memory.remember(nil, for: "home")
        #expect(memory.entry(for: "work") == .item(.session("p:work:abc")))
        #expect(memory.entry(for: "researcher") == .item(.bot("researcher")))
        #expect(memory.entry(for: "home") == .draft)
    }

    @Test("A Bot Chat is a screen like any other")
    func remembersABotChat() {
        var memory = ProfileSessionMemory()
        memory.remember(.bot("paimon"), for: "paimon")
        #expect(memory.entry(for: "paimon") == .item(.bot("paimon")))
    }

    @Test("Names are trimmed, and an empty name is never kept")
    func trimsNames() {
        var memory = ProfileSessionMemory()
        memory.remember(.session("abc"), for: "  work  ")
        #expect(memory.entry(for: "work") == .item(.session("abc")))
        memory.remember(.session("abc"), for: "   ")
        #expect(memory.isEmpty == false)
    }

    @Test("Forgetting one profile leaves the rest")
    func forgetsOne() {
        var memory = ProfileSessionMemory()
        memory.remember(.session("p:work:abc"), for: "work")
        memory.remember(nil, for: "home")
        memory.forget("work")
        #expect(memory.entry(for: "work") == nil)
        #expect(memory.entry(for: "home") == .draft)
    }

    @Test("A stored value that no longer parses reads as nothing, so callers start a new chat")
    func dropsUnknownStoredValues() {
        let memory = ProfileSessionMemory(entries: ["work": "something:odd"])
        #expect(memory.entry(for: "work") == nil)
    }

    @Test("It survives a trip through UserDefaults, per gateway")
    func roundTripsThroughDefaults() throws {
        let suite = "profileSessionMemoryTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let gateway = UUID()
        let other = UUID()

        var memory = ProfileSessionMemory()
        memory.remember(.session("p:work:abc"), for: "work")
        memory.remember(nil, for: "home")
        memory.save(gatewayID: gateway, to: defaults)

        let read = ProfileSessionMemory.load(gatewayID: gateway, from: defaults)
        #expect(read == memory)
        // Another gateway's memory is its own.
        #expect(ProfileSessionMemory.load(gatewayID: other, from: defaults).isEmpty)

        var cleared = memory
        cleared.removeAll()
        cleared.save(gatewayID: gateway, to: defaults)
        #expect(ProfileSessionMemory.load(gatewayID: gateway, from: defaults).isEmpty)
    }
}

@Suite("Which profile a screen belongs to")
struct ProfileSessionOwnerTests {
    @Test("A foreign profile's chat belongs to that profile")
    func foreignChat() {
        #expect(ProfileSessionOwner.profile(of: .session("p:work:abc"), home: "paimon") == "work")
    }

    @Test("The gateway's own chat belongs to the gateway's own profile")
    func homeChat() {
        #expect(ProfileSessionOwner.profile(of: .session("abc"), home: "paimon") == "paimon")
        #expect(ProfileSessionOwner.profile(of: .session("abc"), home: nil) == "default")
    }

    @Test("A Bot Chat belongs to its Bot's profile")
    func botChat() {
        #expect(ProfileSessionOwner.profile(of: .bot("researcher"), home: "paimon") == "researcher")
    }

    @Test("Screens that run in no profile belong to none")
    func sharedScreens() {
        #expect(ProfileSessionOwner.profile(of: .tasks, home: "paimon") == nil)
        #expect(ProfileSessionOwner.profile(of: .skills, home: "paimon") == nil)
        #expect(ProfileSessionOwner.profile(of: .group("room"), home: "paimon") == nil)
        #expect(ProfileSessionOwner.profile(of: .allProjects, home: "paimon") == nil)
        #expect(ProfileSessionOwner.profile(of: .project("p1"), home: "paimon") == nil)
        #expect(ProfileSessionOwner.profile(of: .board("p1"), home: "paimon") == nil)
    }
}
