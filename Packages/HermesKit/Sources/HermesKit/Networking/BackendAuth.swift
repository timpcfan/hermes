import Foundation
import os

/// Which stage of 401 recovery is running.
public enum BackendAuthRefreshStage: String, Sendable, Equatable {
    /// Re-read session cookies already absorbed from `Set-Cookie` headers (`absorbCookies`) and retry once.
    case cookies
    /// Re-read the loopback start-page session token (`discoverSessionToken`) and retry once.
    case loopbackToken
}

/// Outcome of one single-flight 401 recovery call.
public struct BackendAuthRefreshResult: Sendable, Equatable {
    /// Whether the caller may retry its HTTP request with the current credential.
    public var shouldRetry: Bool
    /// Credential generation active after the refresh settled.
    public var generation: Int
    /// True when this caller joined an in-flight or already-completed refresh rather than running one itself.
    public var coalesced: Bool

    public init(shouldRetry: Bool, generation: Int, coalesced: Bool) {
        self.shouldRetry = shouldRetry
        self.generation = generation
        self.coalesced = coalesced
    }
}

/// Distinct failure classes for `BackendClient.signIn` so callers can distinguish
/// wrong credentials (401), network/reachability errors, server errors (5xx), and rate limits.
public enum BackendSignInFailureKind: Sendable, Equatable {
    case unauthorized
    case network
    case server(status: Int)
    case rateLimited
    case other

    public static func classify(_ error: any Error) -> BackendSignInFailureKind {
        if let failure = error as? BackendClient.Failure {
            switch failure {
            case .invalidCredentials, .signInRequired, .tokenNotFound:
                return .unauthorized
            case .rateLimited:
                return .rateLimited
            case .http(let status, _) where status >= 500:
                return .server(status: status)
            case .http(401, _):
                return .unauthorized
            case .http(429, _):
                return .rateLimited
            case .http, .notHermes:
                return .other
            }
        }
        if let hermes = error as? HermesError {
            switch hermes {
            case .unreachable:
                return .network
            case .unauthorized:
                return .unauthorized
            case .rateLimited:
                return .rateLimited
            case .server(let status, _, _) where status >= 500:
                return .server(status: status)
            default:
                return .other
            }
        }
        if error is URLError {
            return .network
        }
        return .other
    }
}

/// Exponential backoff policy for consecutive `signIn` failures: 0.5 s, 1 s, 2 s (at most 3 backed-off retries).
public struct BackendSignInBackoff: Sendable, Equatable {
    public static let standard = BackendSignInBackoff(
        delays: [.milliseconds(500), .seconds(1), .seconds(2)],
        cooldown: .seconds(60)
    )

    public let delays: [Duration]
    public let cooldown: Duration

    public init(delays: [Duration], cooldown: Duration = .seconds(60)) {
        self.delays = delays
        self.cooldown = cooldown
    }

    /// Delay to wait before the next attempt given `consecutiveFailures`.
    /// Returns `.zero` for the first attempt, `delays[failures - 1]` for up to `delays.count` retries,
    /// and `nil` once consecutive failures exceed the retry cap.
    public func delay(forConsecutiveFailures failures: Int) -> Duration? {
        guard failures > 0 else { return .zero }
        guard failures <= delays.count else { return nil }
        return delays[failures - 1]
    }
}

/// Coordinates single-flight 401 recovery and exponential sign-in backoff for one `BackendClient`.
///
/// Security invariant: this actor never stores password plaintext, cookies, or session tokens.
/// It only tracks generation numbers, in-flight refresh coalescing, and failure counts.
public actor BackendAuthCoordinator {
    static let logger = Logger(subsystem: "co.caffeinatedcode.hermes", category: "backend-auth")

    private let backoff: BackendSignInBackoff
    private let sleeper: @Sendable (Duration) async throws -> Void

    public private(set) var currentGeneration: Int = 0
    private var inFlight: Task<BackendAuthRefreshResult, Never>?

    /// Diagnostic counters (counts only, never secrets).
    public private(set) var cookieRefreshCount: Int = 0
    public private(set) var loopbackRefreshCount: Int = 0

    /// Consecutive `signIn` failure state for exponential backoff.
    public private(set) var consecutiveSignInFailures: Int = 0
    private var lastSignInFailureAt: ContinuousClock.Instant?

    public init(
        backoff: BackendSignInBackoff = .standard,
        sleeper: (@Sendable (Duration) async throws -> Void)? = nil
    ) {
        self.backoff = backoff
        self.sleeper = sleeper ?? { duration in
            try await Task.sleep(for: duration)
        }
    }

    /// Runs at most one auth refresh at a time across concurrent 401 failures.
    ///
    /// Callers whose `failedGeneration` is already older than `currentGeneration` coalesce
    /// immediately without invoking `perform`. Callers arriving while a refresh is in flight
    /// await that same task.
    public func refresh(
        stage: BackendAuthRefreshStage,
        failedGeneration: Int,
        perform: @escaping @Sendable () async -> Bool
    ) async -> BackendAuthRefreshResult {
        if currentGeneration > failedGeneration {
            Self.logger.info("401 single-flight (\(stage.rawValue, privacy: .public)): coalesced onto generation \(self.currentGeneration, privacy: .public)")
            return BackendAuthRefreshResult(shouldRetry: true, generation: currentGeneration, coalesced: true)
        }

        if let existing = inFlight {
            Self.logger.info("401 single-flight (\(stage.rawValue, privacy: .public)): joined in-flight refresh")
            let outcome = await existing.value
            return BackendAuthRefreshResult(shouldRetry: outcome.shouldRetry, generation: outcome.generation, coalesced: true)
        }

        let baseGeneration = currentGeneration
        Self.logger.info("401 single-flight (\(stage.rawValue, privacy: .public)): starting refresh at generation \(baseGeneration, privacy: .public)")

        let task = Task<BackendAuthRefreshResult, Never> {
            let recovered = await perform()
            return BackendAuthRefreshResult(
                shouldRetry: recovered,
                generation: recovered ? baseGeneration + 1 : baseGeneration,
                coalesced: false
            )
        }
        inFlight = task
        let outcome = await task.value
        if inFlight == task {
            inFlight = nil
        }

        if outcome.shouldRetry {
            currentGeneration = max(currentGeneration, outcome.generation)
            switch stage {
            case .cookies: cookieRefreshCount += 1
            case .loopbackToken: loopbackRefreshCount += 1
            }
            Self.logger.info("401 single-flight (\(stage.rawValue, privacy: .public)): refresh succeeded (generation \(self.currentGeneration, privacy: .public))")
        } else {
            Self.logger.warning("401 single-flight (\(stage.rawValue, privacy: .public)): refresh did not recover credential")
        }
        return outcome
    }

    // MARK: - Sign-in exponential backoff

    /// Waits the required exponential backoff before a `signIn` attempt, or throws
    /// `BackendClient.Failure.rateLimited` when consecutive failures exceed the retry cap (3).
    public func waitBeforeSignIn() async throws {
        if let lastFailure = lastSignInFailureAt, ContinuousClock.now - lastFailure >= backoff.cooldown {
            consecutiveSignInFailures = 0
            lastSignInFailureAt = nil
        }

        guard let delay = backoff.delay(forConsecutiveFailures: consecutiveSignInFailures) else {
            Self.logger.warning("sign-in backoff cap reached (\(self.consecutiveSignInFailures, privacy: .public) consecutive failures)")
            throw BackendClient.Failure.rateLimited
        }

        if delay > .zero {
            Self.logger.info("sign-in backoff: waiting before attempt after \(self.consecutiveSignInFailures, privacy: .public) failure(s)")
            try await sleeper(delay)
        }
    }

    /// Records a successful sign-in, resetting backoff state and advancing the credential generation.
    public func recordSignInSuccess() {
        consecutiveSignInFailures = 0
        lastSignInFailureAt = nil
        currentGeneration += 1
        Self.logger.info("sign-in succeeded; backoff reset (generation \(self.currentGeneration, privacy: .public))")
    }

    /// Records a failed sign-in attempt (without logging credentials).
    public func recordSignInFailure(_ error: any Error) {
        consecutiveSignInFailures += 1
        lastSignInFailureAt = ContinuousClock.now
        let kind = BackendSignInFailureKind.classify(error)
        Self.logger.warning("sign-in failed (\(String(describing: kind), privacy: .public)); consecutive failures: \(self.consecutiveSignInFailures, privacy: .public)")
    }

    /// Explicitly resets consecutive sign-in failure state (e.g. when the user changes credentials or server).
    public func resetSignInBackoff() {
        consecutiveSignInFailures = 0
        lastSignInFailureAt = nil
    }
}
