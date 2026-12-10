import Foundation
import Testing
@testable import HermesKit

/// The device's own "keep this profile out of the rail" list: stored per gateway, never moving the
/// order or the shortcut numbers of the profiles still shown.
@Suite("Hidden profiles")
struct HiddenProfilesTests {
    private static let ordered = ["paimon", "money", "work", "writer"]

    /// A `UserDefaults` of its own, so a run never reads or writes the app's.
    private func makeDefaults() throws -> UserDefaults {
        let name = "HiddenProfilesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    // MARK: - Storing and loading

    @Test func savingAndLoadingKeepsTheList() throws {
        let defaults = try makeDefaults()
        let gateway = UUID()
        var hidden = HiddenProfiles()
        let hidMoney = hidden.hide("money")
        let hidWork = hidden.hide("work")
        let hidMoneyAgain = hidden.hide("money")
        hidden.save(gatewayID: gateway, to: defaults)

        #expect(hidMoney && hidWork)
        #expect(!hidMoneyAgain, "already hidden")
        let loaded = HiddenProfiles.load(gatewayID: gateway, from: defaults)
        #expect(loaded == hidden)
        #expect(loaded.names == ["money", "work"])
        #expect(loaded.contains("money") && loaded.contains("work"))
        #expect(!loaded.contains("paimon"))
        // Stored under the gateway's own key, so nothing else in the defaults moved.
        #expect(defaults.stringArray(forKey: HiddenProfiles.key(for: gateway)) == ["money", "work"])
    }

    @Test func showingTheLastOneRemovesTheKey() throws {
        let defaults = try makeDefaults()
        let gateway = UUID()
        var hidden = HiddenProfiles(["money"])
        hidden.save(gatewayID: gateway, to: defaults)
        #expect(defaults.object(forKey: HiddenProfiles.key(for: gateway)) != nil)

        let shown = hidden.show("money")
        let shownAgain = hidden.show("money")
        hidden.save(gatewayID: gateway, to: defaults)
        #expect(shown)
        #expect(!shownAgain, "already shown")
        #expect(hidden.isEmpty)
        #expect(defaults.object(forKey: HiddenProfiles.key(for: gateway)) == nil)
        #expect(HiddenProfiles.load(gatewayID: gateway, from: defaults).isEmpty)
    }

    @Test func everyGatewayKeepsItsOwnList() throws {
        let defaults = try makeDefaults()
        let one = UUID(), other = UUID()
        #expect(HiddenProfiles.key(for: one) != HiddenProfiles.key(for: other))

        HiddenProfiles(["money"]).save(gatewayID: one, to: defaults)
        HiddenProfiles(["writer", "work"]).save(gatewayID: other, to: defaults)

        #expect(HiddenProfiles.load(gatewayID: one, from: defaults).names == ["money"])
        #expect(HiddenProfiles.load(gatewayID: other, from: defaults).names == ["work", "writer"])
        #expect(HiddenProfiles.load(gatewayID: UUID(), from: defaults).isEmpty)
    }

    @Test func namesAreTrimmedAndBlankOnesDropped() throws {
        let defaults = try makeDefaults()
        let gateway = UUID()
        var hidden = HiddenProfiles(["  money ", "", "   ", "\n"])
        #expect(hidden.names == ["money"])
        #expect(hidden.contains(" money"))
        #expect(hidden.contains("money\n"))
        #expect(!hidden.contains("  "))

        let shown = hidden.show("  money ")
        #expect(shown)
        #expect(hidden.isEmpty)
        hidden = HiddenProfiles(["money"])
        hidden.save(gatewayID: gateway, to: defaults)
        #expect(HiddenProfiles.load(gatewayID: gateway, from: defaults).names == ["money"])
    }

    // MARK: - Which profiles stay in the rail

    @Test func hidingLeavesTheOthersInPlace() {
        let hidden = HiddenProfiles(["money", "writer"])
        #expect(hidden.visible(in: Self.ordered) == ["paimon", "work"])
        // A profile the gateway no longer lists changes nothing.
        #expect(HiddenProfiles(["ghost"]).visible(in: Self.ordered) == Self.ordered)
        #expect(HiddenProfiles().visible(in: Self.ordered) == Self.ordered)
    }

    @Test func showingAProfilePutsItBackWhereItWas() {
        var hidden = HiddenProfiles(["money", "work"])
        #expect(hidden.visible(in: Self.ordered) == ["paimon", "writer"])
        let showedMoney = hidden.show("money")
        #expect(showedMoney)
        #expect(hidden.visible(in: Self.ordered) == ["paimon", "money", "writer"])
        let showedWork = hidden.show("work")
        #expect(showedWork)
        #expect(hidden.visible(in: Self.ordered) == Self.ordered)
    }

    // MARK: - Hiding the selected profile

    @Test func hidingTheSelectedProfileFallsBackToTheGatewaysOwn() {
        let hidden = HiddenProfiles(["money"])
        #expect(hidden.resolvedSelection(selected: "money", in: Self.ordered, home: "paimon") == "paimon")
        // A profile that was never hidden is left alone.
        #expect(hidden.resolvedSelection(selected: "work", in: Self.ordered, home: "paimon") == "work")
    }

    @Test func hidingTheSelectedProfileFallsBackToTheNextShownOne() {
        // The gateway's own is hidden too: the first profile still shown in the rail's order, whichever
        // hidden profile was selected.
        let hidden = HiddenProfiles(["money", "paimon"])
        #expect(hidden.resolvedSelection(selected: "money", in: Self.ordered, home: "paimon") == "work")
        #expect(hidden.resolvedSelection(selected: "paimon", in: Self.ordered, home: "paimon") == "work")
        // A custom order decides which one is first.
        let reordered = ["writer", "paimon", "money", "work"]
        #expect(hidden.resolvedSelection(selected: "paimon", in: reordered, home: "paimon") == "writer")
    }

    // MARK: - When everything would be hidden

    @Test func theLastShownProfileCantBeHidden() {
        let hidden = HiddenProfiles(["money", "work", "writer"])
        #expect(hidden.visible(in: Self.ordered) == ["paimon"])
        #expect(!hidden.canHide("paimon", in: Self.ordered), "the rail keeps one profile")
        // While another profile stays shown, one more can be hidden.
        #expect(HiddenProfiles(["money"]).canHide("work", in: Self.ordered))
        #expect(HiddenProfiles(["money"]).canHide("work", in: ["paimon", "money", "work"]))
        // With one profile in all, nothing can be hidden.
        #expect(!HiddenProfiles().canHide("paimon", in: ["paimon"]))
        #expect(!HiddenProfiles().canHide("paimon", in: []))
    }

    @Test func aListThatHidEverythingFallsBackToTheGatewaysOwn() {
        // The views never write this (the last shown profile can't be hidden), so it only comes
        // from a list read back: nothing is shown, and the selection goes where it goes when a
        // profile is no longer available.
        let hidden = HiddenProfiles(["paimon", "money", "work", "writer"])
        #expect(hidden.visible(in: Self.ordered).isEmpty)
        #expect(hidden.resolvedSelection(selected: "money", in: Self.ordered, home: "paimon") == "paimon")
        #expect(!hidden.canHide("money", in: Self.ordered))
    }
}
