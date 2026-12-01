import Foundation

/// What an attach to the gateway does about the turn it finds running (`docs/chat.md` §2, §4b,
/// `session.resume`'s `running`). Hermes can start a turn by itself the moment the last one ends
/// (a background process's completion notice, its own queue), while this app is still finishing
/// that last turn: taking `running` for "already shown" there left the new turn with nothing on
/// screen, and Up Next waited on a reply nobody could see.
public enum RemoteTurnAttach {
    /// The turn this chat has on screen, as the attach finds it.
    public enum Shown: Sendable, Equatable {
        /// No turn here.
        case none
        /// A turn here is still working.
        case working
        /// The turn here has ended and is being finished: its stored rows are being read.
        case finishing

        /// - Parameters:
        ///   - liveFinished: the turn on screen, finished or not; nil when there is none.
        ///   - isFinishing: the chat is reading the stored rows of the turn that just ended.
        public init(liveFinished: Bool?, isFinishing: Bool) {
            if liveFinished == false {
                self = .working
            } else if liveFinished == true || isFinishing {
                self = .finishing
            } else {
                self = .none
            }
        }
    }

    public enum Decision: Sendable, Equatable {
        /// Show the running turn now.
        case begin
        /// The turn here is finishing: remember the running one, and show it as soon as that
        /// finish hands over (`showsRememberedTurn`).
        case beginAfterFinish
        /// Nothing runs here: the stored rows may hold a turn that stopped partway.
        case recoverStored
        /// Leave the turn here as it is.
        case keep
    }

    public static func decision(running: Bool, shown: Shown) -> Decision {
        switch (running, shown) {
        case (true, .none): .begin
        case (true, .finishing): .beginAfterFinish
        case (true, .working): .keep
        case (false, .none): .recoverStored
        case (false, .working), (false, .finishing): .keep
        }
    }

    /// Whether a turn an attach remembered still starts now: the turn here, and its finish, have
    /// gone. When another turn already shows, the remembered one was that turn.
    public static func showsRememberedTurn(remembered: Bool, shown: Shown) -> Bool {
        remembered && shown == .none
    }
}
