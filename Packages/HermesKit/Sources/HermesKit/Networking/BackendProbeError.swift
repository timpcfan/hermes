import Foundation

/// Classified failure from probing a Hermes backend (`hermes serve`) before saving a connection.
///
/// Keeps sign-in problems, unreachable hosts, and outdated backends distinct so the connection
/// editor and pairing flow show specific, actionable inline guidance.
public enum BackendProbeError: Error, LocalizedError, Equatable, Sendable {
    case signInRequired(message: String, suggestion: String?)
    case unreachable(message: String, suggestion: String?)
    case unsupportedVersion(message: String, suggestion: String?)
    case other(message: String, suggestion: String?)

    public var errorDescription: String? {
        switch self {
        case .signInRequired(let message, _),
             .unreachable(let message, _),
             .unsupportedVersion(let message, _),
             .other(let message, _):
            message
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .signInRequired(_, let suggestion),
             .unreachable(_, let suggestion),
             .unsupportedVersion(_, let suggestion),
             .other(_, let suggestion):
            suggestion
        }
    }

    /// Maps an arbitrary networking, auth, or RPC error from `probeBackend` into a classified probe failure.
    public static func classify(_ error: any Error, url: URL) -> BackendProbeError {
        if let already = error as? BackendProbeError { return already }
        let host = url.host() ?? url.absoluteString

        if let failure = error as? BackendClient.Failure {
            switch failure {
            case .signInRequired:
                return .signInRequired(
                    message: "This backend requires a sign-in.",
                    suggestion: "Check your session token or username and password, then try again."
                )
            case .invalidCredentials:
                return .signInRequired(
                    message: failure.errorDescription ?? "The username or password is wrong.",
                    suggestion: "Check the dashboard credentials configured for `hermes serve`."
                )
            case .tokenNotFound:
                return .signInRequired(
                    message: "This backend requires a sign-in or a local session token.",
                    suggestion: "Use Automatic only on the same computer as `hermes serve`; otherwise choose Session token or Username & password."
                )
            case .rateLimited:
                return .signInRequired(
                    message: failure.errorDescription ?? "Too many sign-in attempts.",
                    suggestion: "Wait a minute, then try again."
                )
            case .notHermes:
                return .unreachable(
                    message: failure.errorDescription ?? "That address isn't a Hermes backend (`hermes serve`).",
                    suggestion: "Check the backend address and port (default 9119)."
                )
            case .http(401, _):
                return .signInRequired(
                    message: "This backend requires a sign-in.",
                    suggestion: "Choose Session token or Username & password, then try again."
                )
            case .http(404, let detail) where detail.map(BackendClient.isUnroutedPath) ?? true:
                return .unsupportedVersion(
                    message: "This Hermes backend is too old for the app.",
                    suggestion: "Run `hermes update`, then restart `hermes serve`."
                )
            case .http(let status, _) where BackendClient.Failure.busyStatuses.contains(status):
                return .unreachable(
                    message: "Can't reach the Hermes backend at \(host) right now.",
                    suggestion: unreachableSuggestion(for: url, host: host)
                )
            case .http(_, let detail):
                return .other(
                    message: detail ?? failure.errorDescription ?? "The Hermes backend returned an error.",
                    suggestion: nil
                )
            }
        }

        if let rpc = error as? GatewayRPCError {
            if rpc.code == -32601 {
                return .unsupportedVersion(
                    message: "This Hermes backend is too old for the app.",
                    suggestion: "Run `hermes update`, then restart `hermes serve`."
                )
            }
            return .other(message: rpc.errorDescription ?? rpc.message, suggestion: nil)
        }

        if let socketError = error as? GatewaySocket.Failure {
            switch socketError {
            case .closed(let reason) where reason.localizedCaseInsensitiveContains("sign-in"):
                return .signInRequired(
                    message: reason,
                    suggestion: "Check your session token or username and password, then try again."
                )
            case .handshakeTimedOut, .timedOut, .notConnected:
                return .unreachable(
                    message: "Can't reach the Hermes backend at \(host).",
                    suggestion: unreachableSuggestion(for: url, host: host)
                )
            case .closed(let reason):
                return .unreachable(
                    message: reason,
                    suggestion: unreachableSuggestion(for: url, host: host)
                )
            }
        }

        if let hermes = error as? HermesError {
            switch hermes {
            case .unsupportedServer:
                return .unsupportedVersion(
                    message: "This Hermes backend is too old for the app.",
                    suggestion: "Run `hermes update`, then restart `hermes serve`."
                )
            case .unauthorized, .server(401, _, _):
                return .signInRequired(
                    message: hermes.errorDescription ?? "This backend requires a sign-in.",
                    suggestion: "Choose Session token or Username & password, then try again."
                )
            case .unreachable:
                return .unreachable(
                    message: hermes.errorDescription ?? "Can't reach Hermes at \(host).",
                    suggestion: hermes.recoverySuggestion ?? unreachableSuggestion(for: url, host: host)
                )
            default:
                return .other(message: hermes.errorDescription ?? "Couldn't connect.", suggestion: hermes.recoverySuggestion)
            }
        }

        if let urlError = error as? URLError {
            let mapped = HermesError.from(urlError: urlError, host: host)
            return .unreachable(
                message: mapped.errorDescription ?? "Can't reach Hermes at \(host).",
                suggestion: unreachableSuggestion(for: url, host: host)
            )
        }

        let nsError = error as NSError
        if nsError.domain == NSPOSIXErrorDomain || nsError.domain == "kNWErrorDomainPOSIX" {
            return .unreachable(
                message: "Can't reach Hermes at \(host).",
                suggestion: unreachableSuggestion(for: url, host: host)
            )
        }

        return .other(message: error.localizedDescription, suggestion: nil)
    }

    private static func unreachableSuggestion(for url: URL, host: String) -> String {
        if HermesError.isTailnet(host) {
            return "This is a Tailscale address: turn on Tailscale on this device and check that `hermes serve` is running."
        }
        return "Check that `hermes serve` (or Hermes Desktop) is running and reachable at \(url.absoluteString)."
    }
}
