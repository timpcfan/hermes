import HermesKit
import SwiftUI

/// A new chat: the profile's face, one line of speech from it, and a few things to try.
///
/// The face and the greeting used to be three stacked rows (face, profile name, greeting), which
/// said the same thing twice and left the greeting as an afterthought. They're now one group: the
/// face beside a speech bubble that carries the greeting, with the profile this chat starts in on
/// the bubble's second line.
struct EmptyChatView: View {
    let workspace: BotWorkspace
    @Bindable var conversation: ConversationModel
    let centersComposer: Bool
    var composerFocused: Binding<Bool>

    @State private var appeared = false

    var body: some View {
        generalHome
    }

    /// The getting-started checklist (`firstChat`) until it's dismissed or done.
    private var showsChecklist: Bool { !WelcomeProgress.shared.checklistHidden }

    /// The profile this chat will run in: `newChatProfile` is nil for the gateway's own, and New
    /// Chat can start in any profile (`docs/inbox.md` §9). Reading it — not the rail's selection —
    /// is what makes the empty chat say where this chat starts.
    private var profileName: String {
        ProfileRows.profileName(conversation.newChatProfile, home: workspace.bot.profileName)
    }

    /// Who is talking, and what it says, as one group (`docs/chat.md`, "empty chat": the face, then
    /// a bubble). The face is the rail's own — photo, drawn face, or the monogram in its colour.
    private var hello: some View {
        HStack(alignment: .center, spacing: 10) {
            ChatProfileAvatar(profile: profileName, workspace: workspace, size: centersComposer ? 52 : 44)
                .scaleEffect(appeared ? 1 : 0.9)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(greeting)
                    .font(.headline)
                    .foregroundStyle(Theme.primaryText)
                Text("New chat in \(profileName)")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background {
                SpeechBubbleShape()
                    .fill(Theme.surfaceRaised)
                    .overlay {
                        SpeechBubbleShape().stroke(Theme.hairline, lineWidth: 1)
                    }
            }
        }
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 6)
        .accessibilityElement(children: .combine)
    }

    private var generalHome: some View {
        // Short spaces (landscape with the keyboard up) drop the greeting, then everything.
        ViewThatFits(in: .vertical) {
            if showsChecklist { firstChat }
            full
            if !centersComposer {
                VStack {
                    Spacer(minLength: 0)
                    ChatSuggestionChips(conversation: conversation, focused: composerFocused, centered: false)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                }
            }
            Color.clear
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.8).delay(0.05)) {
                appeared = true
            }
        }
    }

    /// The first chat (`firstChat`): the greeting and the getting-started checklist.
    private var firstChat: some View {
        VStack(alignment: centersComposer ? .center : .leading, spacing: 16) {
            if !centersComposer { Spacer().frame(height: 92) } else { Spacer(minLength: 24) }
            hello
            GetStartedCard(workspace: workspace)
                .frame(maxWidth: 480)
                .opacity(appeared ? 1 : 0)
            if centersComposer {
                Spacer().frame(height: 28)
            } else {
                Spacer(minLength: 24)
            }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: centersComposer ? .center : .topLeading)
    }

    private var full: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)
            hello
            // Centred on iPad and Mac: the greeting sits right above the composer, which the chat
            // screen lifts to the middle (and glides down on the first send).
            if centersComposer {
                Spacer().frame(height: 28)
            } else {
                Spacer(minLength: 24)
                ChatSuggestionChips(conversation: conversation, focused: composerFocused, centered: false)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// "Good morning, Sam" once Settings → Chat → You has their name.
    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: .now)
        let name = WelcomeProgress.shared.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            return switch hour {
            case 5..<12: String(localized: "Good morning")
            case 12..<18: String(localized: "Good afternoon")
            case 18..<23: String(localized: "Good evening")
            default: String(localized: "Up late?")
            }
        }
        return switch hour {
        case 5..<12: String(localized: "Good morning, \(name)")
        case 12..<18: String(localized: "Good afternoon, \(name)")
        case 18..<23: String(localized: "Good evening, \(name)")
        default: String(localized: "Up late, \(name)?")
        }
    }
}

/// A rounded rectangle with a small tail on its leading edge, so a bubble reads as speech from the
/// face beside it. The tail is drawn at the height of the first line, not the middle: a bubble with
/// two lines would otherwise point at nothing.
nonisolated struct SpeechBubbleShape: Shape {
    var radius: CGFloat = 14
    var tailWidth: CGFloat = 8
    var tailHeight: CGFloat = 14

    func path(in rect: CGRect) -> Path {
        let inset = min(tailWidth, rect.width / 4)
        let body = CGRect(
            x: rect.minX + inset, y: rect.minY,
            width: max(0, rect.width - inset), height: rect.height
        )
        var path = Path(roundedRect: body, cornerRadius: radius, style: .continuous)

        let middle = rect.minY + max(tailHeight / 2, min(rect.height * 0.34, rect.height - tailHeight / 2))
        var tail = Path()
        tail.move(to: CGPoint(x: body.minX + 1, y: middle - tailHeight / 2))
        tail.addQuadCurve(
            to: CGPoint(x: rect.minX, y: middle),
            control: CGPoint(x: body.minX - inset * 0.5, y: middle - tailHeight * 0.32)
        )
        tail.addQuadCurve(
            to: CGPoint(x: body.minX + 1, y: middle + tailHeight / 2),
            control: CGPoint(x: body.minX - inset * 0.5, y: middle + tailHeight * 0.32)
        )
        tail.closeSubpath()
        path.addPath(tail)
        return path
    }
}

/// Things to try in a new chat, as chips that fill the composer.
struct ChatSuggestionChips: View {
    @Bindable var conversation: ConversationModel
    var focused: Binding<Bool>
    let centered: Bool

    private static let suggestions: [(title: String, symbol: String, prompt: String)] = [
        ("Plan my day", "calendar", "Look at what I have going on and help me plan today."),
        ("Research a topic", "globe", "Research the latest developments in "),
        ("Check my server", "server.rack", "Check disk usage, memory and the busiest processes on this machine."),
        ("Write some code", "chevron.left.forwardslash.chevron.right", "Write a script that "),
    ]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            // Spelled out, not a ForEach: the empty chat's ViewThatFits measures hidden layouts,
            // sometimes on SwiftUI's render thread, where a ForEach building its rows traps.
            HStack(spacing: 8) {
                chip(Self.suggestions[0])
                chip(Self.suggestions[1])
                chip(Self.suggestions[2])
                chip(Self.suggestions[3])
            }
            .padding(.horizontal, 4)
        }
        .scrollClipDisabled()
        .frame(maxWidth: centered ? 680 : .infinity)
    }

    private func chip(_ suggestion: (title: String, symbol: String, prompt: String)) -> some View {
        Button {
            conversation.draft = suggestion.prompt
            focused.wrappedValue = true
        } label: {
            ChipLabel(title: suggestion.title, symbol: suggestion.symbol)
        }
        .buttonStyle(PressableStyle())
    }
}
