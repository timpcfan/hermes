import HermesKit
import Testing

@Suite("Sidebar hover model")
@MainActor
struct SidebarHoverModelTests {
    @Test func singleSelectClearsPreviousTargetAcrossKinds() {
        let model = SidebarHoverModel()
        let rowA = SidebarHoverModel.Target.row("sess-a")
        let rowB = SidebarHoverModel.Target.row("sess-b")
        let region = SidebarHoverModel.Target.region("Settled")
        let botCard = SidebarHoverModel.Target.botCard("default")

        model.set(rowA, hovering: true)
        #expect(model.active == rowA)
        #expect(model.isHovered(rowA))
        #expect(!model.isHovered(rowB))

        // Moving to another row immediately clears rowA so two rows are never hovered at once.
        model.set(rowB, hovering: true)
        #expect(model.active == rowB)
        #expect(!model.isHovered(rowA))
        #expect(model.isHovered(rowB))

        // Stale exit callback for rowA does not clobber rowB.
        model.set(rowA, hovering: false)
        #expect(model.active == rowB)
        #expect(model.isHovered(rowB))

        // Moving to region header or bot card switches single-select cleanly.
        model.set(region, hovering: true)
        #expect(!model.isHovered(rowB))
        #expect(model.isHovered(region))

        model.set(botCard, hovering: true)
        #expect(!model.isHovered(region))
        #expect(model.isHovered(botCard))

        model.clear()
        #expect(model.active == nil)
        #expect(!model.isHovered(botCard))
    }

    @Test func pruneKeepsActiveTargetWhileBoundingSlots() {
        let model = SidebarHoverModel()
        for i in 0..<20 {
            _ = model.isHovered(.row("sess-\(i)"))
        }
        let active = SidebarHoverModel.Target.row("sess-7")
        model.set(active, hovering: true)
        model.pruneIfNeeded(limit: 10)
        #expect(model.active == active)
        #expect(model.isHovered(active))
        #expect(!model.isHovered(.row("sess-0")))
    }
}
