import Foundation

/// The answer to a model switch Hermes asked about (`config.set` → `confirm_required`,
/// `docs/sessions-and-models.md` §4.1).
public enum ModelSwitchDecision: Equatable, Sendable {
    /// Switch the chat: this message goes on the picked model, and the person takes the cost
    /// Hermes warned about.
    case switchToThePickedModel
    /// Keep the chat's model: this message goes on it, as it would have.
    case keepCurrentModel
}

/// One question with one answer. The turn's message waits on `wait()` until the person answers,
/// and the wait ends exactly once however the turn ends: the answer, Stop (the turn's task is
/// cancelled), or the chat going away (`cancel`). A checked continuation resumed twice traps, so
/// the first end wins and every later answer or cancel is ignored.
///
/// While it waits, nothing goes to Hermes: the message is not sent on the model the chat had, nor
/// on the one Hermes asked about.
public actor ModelConfirmationGate {
    private enum State {
        case unanswered
        case waiting(CheckedContinuation<ModelSwitchDecision, any Error>)
        case answered(ModelSwitchDecision)
        case cancelled
    }

    private var state: State = .unanswered

    public init() {}

    /// Waits for the person's answer. Throws `CancellationError` when the turn is cancelled
    /// (Stop, the chat closing): the message goes back to the person, not to the gateway.
    public func wait() async throws -> ModelSwitchDecision {
        switch state {
        case .answered(let decision):
            return decision
        case .cancelled:
            throw CancellationError()
        case .waiting:
            // One question has one turn waiting on it; a second waiter would never be answered.
            throw CancellationError()
        case .unanswered:
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    // Cancelled before the continuation was stored: `onCancel`'s `cancel()` may
                    // already have run, or run next. Either way this wait ends now.
                    if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    switch state {
                    case .unanswered:
                        state = .waiting(continuation)
                    case .answered(let decision):
                        continuation.resume(returning: decision)
                    case .cancelled:
                        continuation.resume(throwing: CancellationError())
                    case .waiting:
                        continuation.resume(throwing: CancellationError())
                    }
                }
            } onCancel: {
                Task { await self.cancel() }
            }
        }
    }

    /// The person answered: Switch or Keep Current Model. The first answer wins.
    public func resolve(_ decision: ModelSwitchDecision) {
        switch state {
        case .unanswered:
            state = .answered(decision)
        case .waiting(let continuation):
            state = .answered(decision)
            continuation.resume(returning: decision)
        case .answered, .cancelled:
            break
        }
    }

    /// The turn ended without an answer (Stop, the chat closed): a waiter ends with
    /// `CancellationError`. After this an answer is ignored and a later wait ends at once.
    public func cancel() {
        switch state {
        case .unanswered:
            state = .cancelled
        case .waiting(let continuation):
            state = .cancelled
            continuation.resume(throwing: CancellationError())
        case .answered, .cancelled:
            break
        }
    }
}
