import Foundation
import Testing
@testable import HermesKit

/// What an attach does about a turn Hermes runs while this chat still finishes the last one
/// (`docs/chat.md` §2, §4b): the new turn must show once the finish hands over, never wait behind
/// a reply that isn't on screen.
@Suite("Attaching to a turn the gateway runs")
struct RemoteTurnAttachTests {
    @Test func aTurnStartedWhileTheLastOneFinishesIsRememberedNotSkipped() {
        #expect(RemoteTurnAttach.Shown(liveFinished: true, isFinishing: true) == .finishing)
        #expect(RemoteTurnAttach.decision(running: true, shown: .finishing) == .beginAfterFinish)
        // Finishing can begin before the finish's own flag: the live turn has ended.
        #expect(RemoteTurnAttach.Shown(liveFinished: true, isFinishing: false) == .finishing)
        #expect(RemoteTurnAttach.Shown(liveFinished: nil, isFinishing: true) == .finishing)
        #expect(RemoteTurnAttach.decision(running: true, shown: .finishing) == .beginAfterFinish)
    }

    @Test func aChatWithNothingOnScreenShowsTheRunningTurnAtOnce() {
        #expect(RemoteTurnAttach.Shown(liveFinished: nil, isFinishing: false) == .none)
        #expect(RemoteTurnAttach.decision(running: true, shown: .none) == .begin)
        // Nothing runs, nothing shows: the stored rows may hold a turn that stopped partway.
        #expect(RemoteTurnAttach.decision(running: false, shown: .none) == .recoverStored)
    }

    @Test func aTurnAlreadyOnScreenIsLeftAlone() {
        #expect(RemoteTurnAttach.Shown(liveFinished: false, isFinishing: false) == .working)
        #expect(RemoteTurnAttach.decision(running: true, shown: .working) == .keep)
        #expect(RemoteTurnAttach.decision(running: false, shown: .working) == .keep)
        #expect(RemoteTurnAttach.decision(running: false, shown: .finishing) == .keep)
    }

    @Test func theRememberedTurnStartsOnceTheFinishHandsOver() {
        let decision = RemoteTurnAttach.decision(running: true, shown: .finishing)
        #expect(decision == .beginAfterFinish)
        // Still finishing: it waits.
        #expect(!RemoteTurnAttach.showsRememberedTurn(remembered: true, shown: .finishing))
        // The finish handed over and nothing else started: it shows now.
        #expect(RemoteTurnAttach.showsRememberedTurn(remembered: true, shown: .none))
        // Events already started the next turn: the remembered one was that turn.
        #expect(!RemoteTurnAttach.showsRememberedTurn(remembered: true, shown: .working))
        #expect(!RemoteTurnAttach.showsRememberedTurn(remembered: false, shown: .none))
    }

    @Test func aGatewayThatSaysNothingRunsCancelsTheRememberedTurn() {
        // The turn ended before the finish handed over: a later attach says so, and the
        // remembered one must not show as a phantom reply.
        #expect(RemoteTurnAttach.decision(running: false, shown: .finishing) == .keep)
        #expect(!RemoteTurnAttach.showsRememberedTurn(remembered: false, shown: .none))
    }
}
