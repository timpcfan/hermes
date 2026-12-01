import Foundation
import Testing
@testable import HermesKit

/// The wait between a message and its model switch (`docs/sessions-and-models.md` §4.1): one
/// question, one answer, and an end that runs once whatever happens to the turn.
@Suite("Model confirmation gate")
struct ModelConfirmationGateTests {
    @Test func anAnswerGivenBeforeTheWaitIsKept() async throws {
        let gate = ModelConfirmationGate()
        await gate.resolve(.keepCurrentModel)
        #expect(try await gate.wait() == .keepCurrentModel)
    }

    @Test func anAnswerEndsTheWait() async throws {
        let gate = ModelConfirmationGate()
        let waiting = Task { try await gate.wait() }
        await gate.resolve(.switchToThePickedModel)
        #expect(try await waiting.value == .switchToThePickedModel)
    }

    @Test func theFirstAnswerWins() async throws {
        let gate = ModelConfirmationGate()
        await gate.resolve(.switchToThePickedModel)
        // A late Keep (the alert's dismissal after Switch, another tap) never undoes the answer.
        await gate.resolve(.keepCurrentModel)
        #expect(try await gate.wait() == .switchToThePickedModel)
    }

    @Test func cancellingEndsTheWaitOnce() async throws {
        let gate = ModelConfirmationGate()
        let waiting = Task { try await gate.wait() }
        await gate.cancel()
        await #expect(throws: CancellationError.self) { try await waiting.value }
        // A late answer is ignored, and a later wait ends at once: the turn is over.
        await gate.resolve(.switchToThePickedModel)
        await #expect(throws: CancellationError.self) { try await gate.wait() }
    }

    @Test func aCancelledTurnEndsTheWait() async throws {
        let gate = ModelConfirmationGate()
        let waiting = Task { try await gate.wait() }
        // Stop cancels the turn's task, not the gate: the wait must still end.
        waiting.cancel()
        await #expect(throws: CancellationError.self) { try await waiting.value }
    }

    @Test func aWaitOnATaskCancelledBeforeItStartsEndsAtOnce() async throws {
        let gate = ModelConfirmationGate()
        let waiting = Task {
            // A stop that lands between the set and the wait: the continuation is never stored.
            withUnsafeCurrentTask { $0?.cancel() }
            return try await gate.wait()
        }
        await #expect(throws: CancellationError.self) { try await waiting.value }
        await gate.resolve(.keepCurrentModel)
        await #expect(throws: CancellationError.self) { try await gate.wait() }
    }
}
