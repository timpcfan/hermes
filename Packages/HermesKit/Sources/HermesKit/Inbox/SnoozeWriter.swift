import Foundation

/// Why a snooze write couldn't reach its two ends (`docs/inbox.md` §2a Snoozed). The writer keeps
/// the order strict: the plugin's record and Hermes' `archived` flag must agree, or a chat silently
/// sinks into Settled or pops into Main long before its time.
public enum SnoozeEffectError: Error, Equatable, Sendable {
    /// The stored session is gone (404): deleting it is the answer, not retrying.
    case missingSession
    /// The request didn't land: signed out, offline, a 5xx. Try again later.
    case unavailable

    /// The same split for a `BackendClient` failure: only a 404 is "gone"; everything else may
    /// come back, so no record is ever removed on it.
    public static func from(_ error: any Error) -> SnoozeEffectError {
        if case BackendClient.Failure.http(404, _)? = error as? BackendClient.Failure {
            return .missingSession
        }
        return .unavailable
    }
}

/// What `POST /api/plugins/hermes-snooze/unsnooze` answered.
public enum UnsnoozeOutcome: Equatable, Sendable {
    case deleted(Bool)
    /// `expected_until` no longer matches: another device changed the countdown. Carries what the
    /// plugin has now, when its list could be read.
    case conflict(SnoozedEntry?)
}

/// The three calls a snooze needs, injected so the order and its repairs are testable without a
/// network (`SnoozeWriterTests`).
public struct SnoozeEffects: Sendable {
    /// `POST /snooze`: writes the record and answers the plugin's entry (server-generated `since`
    /// and `updated_at`).
    public var snoozeRecord: @Sendable (_ stableID: String, _ sessionID: String, _ profile: String, _ until: Date?) async throws -> SnoozedEntry
    /// `POST /unsnooze`, with the countdown read before it as the optimistic lock.
    public var removeRecord: @Sendable (_ stableID: String, _ profile: String, _ expectedUntil: Date?) async throws -> UnsnoozeOutcome
    /// `PATCH /api/sessions/{id}` with `archived`, through the app's usual revision fence.
    public var setArchived: @Sendable (_ session: HermesSession, _ archived: Bool) async throws -> Void

    public init(
        snoozeRecord: @escaping @Sendable (String, String, String, Date?) async throws -> SnoozedEntry,
        removeRecord: @escaping @Sendable (String, String, Date?) async throws -> UnsnoozeOutcome,
        setArchived: @escaping @Sendable (HermesSession, Bool) async throws -> Void
    ) {
        self.snoozeRecord = snoozeRecord
        self.removeRecord = removeRecord
        self.setArchived = setArchived
    }
}

public enum SnoozeWriteError: Error, LocalizedError, Equatable, Sendable {
    case pluginUnavailable
    case archiveFailed

    public var errorDescription: String? {
        switch self {
        case .pluginUnavailable:
            String(localized: "Snoozing needs the hermes-snooze plugin on this gateway.")
        case .archiveFailed:
            String(localized: "Hermes couldn't archive this chat.")
        }
    }
}

/// The two-step writes behind Snoozed (`docs/inbox.md` §2a Snoozed):
/// - snooze: the plugin's record first, then `archived: true`. A record whose archive failed is
///   removed again, so the chat never disappears into Settled without the plugin knowing;
/// - un-snooze: `archived: false` first, then the record. A record that couldn't be removed is a
///   cleanup for the next refresh;
/// - expiry: `archived: false`, then the record with its `until` as the lock. A conflict puts the
///   chat back into the archive and adopts the plugin's newer countdown.
public struct SnoozeWriter: Sendable {
    public var effects: SnoozeEffects

    public init(effects: SnoozeEffects) {
        self.effects = effects
    }

    /// Writes the record, then archives. If Hermes refuses the archive the record is removed
    /// again and the error is thrown: the row stays in Main.
    @discardableResult
    public func snooze(_ session: HermesSession, profile: String, until: Date?) async throws -> SnoozedEntry {
        let entry: SnoozedEntry
        do {
            entry = try await effects.snoozeRecord(session.stableID, session.id, profile, until)
        } catch {
            throw SnoozeWriteError.pluginUnavailable
        }
        do {
            try await effects.setArchived(session, true)
        } catch {
            // The plugin must not keep a record for a chat Hermes never archived: the next list
            // would otherwise leave it in Main with a Snoozed record nobody can see.
            _ = try? await effects.removeRecord(session.stableID, profile, entry.until)
            throw SnoozeWriteError.archiveFailed
        }
        return entry
    }

    /// Un-archives, then removes the record. A record left behind is reported as
    /// `.pendingCleanup`, not thrown: the chat is back in Main, which is what the person asked for.
    public func unsnooze(_ session: HermesSession, profile: String, entry: SnoozedEntry?) async throws -> UnsnoozeResult {
        do {
            try await effects.setArchived(session, false)
        } catch SnoozeEffectError.missingSession {
            // The chat is gone already: all that's left is its record.
            _ = try? await effects.removeRecord(session.stableID, profile, entry?.until)
            return .done
        } catch {
            throw SnoozeWriteError.archiveFailed
        }
        do {
            switch try await effects.removeRecord(session.stableID, profile, entry?.until) {
            case .deleted, .conflict:
                // A conflict is another device's newer countdown; the next list is the truth, and
                // the chat is in Main now either way.
                return .done
            }
        } catch {
            return .pendingCleanup
        }
    }

    /// Puts a chat whose time has come back into Main, then removes its record. A conflict means
    /// another device changed the countdown in between: the chat is archived again and the newer
    /// record is returned to adopt, never left in Main as an unstoppable "settled" row.
    public func expire(_ session: HermesSession, profile: String, entry: SnoozedEntry) async -> ExpireResult {
        do {
            try await effects.setArchived(session, false)
        } catch SnoozeEffectError.missingSession {
            _ = try? await effects.removeRecord(entry.stableID, profile, entry.until)
            return .deleted
        } catch {
            return .retry
        }
        do {
            switch try await effects.removeRecord(entry.stableID, profile, entry.until) {
            case .deleted:
                return .restored
            case .conflict(let current):
                // Its time moved (or it was removed and set aside again): put the chat back where
                // the plugin says it belongs. Worst case Hermes keeps it in Main, never silently
                // in Settled.
                try? await effects.setArchived(session, true)
                return .conflict(current)
            }
        } catch {
            return .retry
        }
    }
}

public enum UnsnoozeResult: Equatable, Sendable {
    case done
    /// `archived: false` landed but the plugin's record didn't go: the next refresh retries it
    /// without the reconciliation grace.
    case pendingCleanup
}

public enum ExpireResult: Equatable, Sendable {
    case restored
    /// The chat was deleted while it waited: its record is cleaned up.
    case deleted
    /// Another device changed or removed the record: the chat was archived again and the newer
    /// record (when the list could be read) is adopted.
    case conflict(SnoozedEntry?)
    /// Offline or a 5xx: keep the record for the next foreground.
    case retry
}

/// The calls hydration needs, injected for the same reason as `SnoozeEffects`.
public struct SnoozeHydrationEffects: Sendable {
    /// `GET /api/sessions/{id}?profile=`.
    public var session: @Sendable (_ sessionID: String, _ profile: String) async throws -> HermesSession
    /// `GET /api/sessions/{id}/latest-descendant?profile=`: nil when there is none (404).
    public var latestDescendant: @Sendable (_ sessionID: String, _ profile: String) async throws -> String?
    public var removeRecord: @Sendable (_ stableID: String, _ profile: String, _ expectedUntil: Date?) async throws -> UnsnoozeOutcome

    public init(
        session: @escaping @Sendable (String, String) async throws -> HermesSession,
        latestDescendant: @escaping @Sendable (String, String) async throws -> String?,
        removeRecord: @escaping @Sendable (String, String, Date?) async throws -> UnsnoozeOutcome
    ) {
        self.session = session
        self.latestDescendant = latestDescendant
        self.removeRecord = removeRecord
    }
}

public enum SnoozeHydrationOutcome: Equatable, Sendable {
    case refreshed(HermesSession)
    /// The stored id rotated (compression): the row is here, and the record's `session_id` should
    /// move to `newSessionID`.
    case moved(HermesSession, newSessionID: String)
    /// Both the id and any descendant are gone: the record was removed.
    case removed
    /// Offline or a 5xx: keep the record and try again later.
    case retry
}

/// Fetches a snoozed chat the app doesn't hold (`docs/inbox.md` §2a Snoozed): by its current id,
/// then by `latest-descendant` when a compression rotated it, and only when both are gone is the
/// record removed. A transient failure never deletes a record.
public struct SnoozeHydrator: Sendable {
    public var effects: SnoozeHydrationEffects

    public init(effects: SnoozeHydrationEffects) {
        self.effects = effects
    }

    public func hydrate(_ entry: SnoozedEntry) async -> SnoozeHydrationOutcome {
        do {
            return .refreshed(try await effects.session(entry.sessionID, entry.profile))
        } catch SnoozeEffectError.missingSession {
            // The stored id is gone: a compression may have moved the chat on.
        } catch {
            return .retry
        }
        let descendant: String?
        do {
            descendant = try await effects.latestDescendant(entry.sessionID, entry.profile)
        } catch {
            return .retry
        }
        guard let descendant else {
            _ = try? await effects.removeRecord(entry.stableID, entry.profile, entry.until)
            return .removed
        }
        guard descendant != entry.sessionID else { return .retry }
        do {
            return .moved(try await effects.session(descendant, entry.profile), newSessionID: descendant)
        } catch SnoozeEffectError.missingSession {
            _ = try? await effects.removeRecord(entry.stableID, entry.profile, entry.until)
            return .removed
        } catch {
            return .retry
        }
    }
}
