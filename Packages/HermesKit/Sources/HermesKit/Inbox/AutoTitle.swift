import Foundation

/// Builds the input, prompt and cleaned title for one-shot chat auto-naming (`llm.oneshot`,
/// `task: "title_generation"`, `docs/inbox.md` §5).
///
/// The gateway's built-in title generator keeps its prompt private and only runs on a chat's first
/// message; this type lets the app name (or re-name) any chat from its opening topic and recent
/// turns while honouring the profile's `auxiliary.title_generation.language` setting.
public enum AutoTitle {
    /// Target character budget for the conversation excerpt sent to `llm.oneshot` (matches Hermes
    /// Agent's `MAX_TITLE_INPUT_CHARS`).
    public static let maxExcerptCharacters = 1000
    /// Maximum length of the resulting title, matching `BotWorkspace.rename(_:to:)`.
    public static let maxTitleLength = 100
    /// Maximum number of recent messages included after the opening user message.
    public static let defaultRecentCount = 6

    /// Maximum share of the budget reserved for the opening user message when recent turns follow.
    private static let openingCapWhenRecentPresent = 400
    /// Per-message cap for recent turns when multiple recent messages compete for space.
    private static let recentMessageCap = 320

    private static let machinePrefixes = [
        "[Runtime note:",
        "[System note:",
        "[SYSTEM]",
        "[Model switched",
        "[MODEL SWITCH",
        "[OUT-OF-BAND USER MESSAGE",
        "[Background process ",
    ]

    private static let controlTags = [
        "command-message",
        "command-name",
        "command-args",
        "local-command-caveat",
        "local-command-stderr",
        "local-command-stdout",
        "task-notification",
        "system-reminder",
        "ide_opened_file",
        "ide_selection",
        "memory-context",
    ]

    private static let skippedDisplayKinds: Set<String> = [
        "hidden",
        "compaction_summary",
        "auto_continue",
        "internal_notification",
    ]

    private enum Speaker {
        case user
        case assistant

        var label: String {
            switch self {
            case .user: "User"
            case .assistant: "Assistant"
            }
        }
    }

    private struct Entry {
        var index: Int
        var speaker: Speaker
        var text: String
    }

    // MARK: - Merging & excerpting

    /// Combines an oldest page and a newest page of messages without duplicating overlapping ids.
    public static func mergeMessages(opening: [SessionMessage], recent: [SessionMessage]) -> [SessionMessage] {
        guard !opening.isEmpty else { return recent }
        guard !recent.isEmpty else { return opening }
        var seenIDs = Set<Int>()
        var merged: [SessionMessage] = []
        merged.reserveCapacity(opening.count + recent.count)
        for message in opening {
            if let id = message.id { seenIDs.insert(id) }
            merged.append(message)
        }
        for message in recent {
            if let id = message.id, !seenIDs.insert(id).inserted { continue }
            merged.append(message)
        }
        return merged
    }

    /// Extracts a concise plain-text excerpt from the conversation: the first real user message
    /// (topic) plus up to `recentCount` recent user/assistant messages (current focus), skipping
    /// tool rows and machine-authored openers. Returns `nil` when no usable messages remain.
    public static func excerpt(
        from messages: [SessionMessage],
        maxCharacters: Int = maxExcerptCharacters,
        recentCount: Int = defaultRecentCount
    ) -> String? {
        guard maxCharacters > 0 else { return nil }
        let entries = cleanedEntries(from: messages)
        guard !entries.isEmpty else { return nil }

        let firstUser = entries.first { $0.speaker == .user }
        let recentPool: [Entry]
        if let firstUser {
            recentPool = Array(entries.filter { $0.index != firstUser.index }.suffix(max(0, recentCount)))
        } else {
            recentPool = Array(entries.suffix(max(1, recentCount)))
        }

        // Only one message (or only the opening user message): give it the whole budget.
        guard let opening = firstUser else {
            return packRecentOnly(recentPool, budget: maxCharacters)
        }
        if recentPool.isEmpty {
            return format(opening, limit: maxCharacters)
        }

        let separator = "\n"
        let openingLimit = min(openingCapWhenRecentPresent, max(maxCharacters / 2, maxCharacters - 120))
        let openingLine = format(opening, limit: min(openingLimit, maxCharacters))

        let remainingAfterOpening = maxCharacters - openingLine.count - separator.count
        guard remainingAfterOpening >= 24 else {
            return openingLine
        }

        let recentLines = packRecent(recentPool, budget: remainingAfterOpening, separator: separator)
        if recentLines.isEmpty {
            return openingLine
        }
        return ([openingLine] + recentLines).joined(separator: separator)
    }

    private static func cleanedEntries(from messages: [SessionMessage]) -> [Entry] {
        var result: [Entry] = []
        for (index, message) in messages.enumerated() {
            if message.isWaitingInQueue { continue }
            if let kind = message.displayKind, skippedDisplayKinds.contains(kind) { continue }
            switch message.role {
            case "user":
                if let text = cleanUserMessage(message), !text.isEmpty {
                    result.append(Entry(index: index, speaker: .user, text: text))
                }
            case "assistant":
                if let text = cleanAssistantMessage(message), !text.isEmpty {
                    result.append(Entry(index: index, speaker: .assistant, text: text))
                }
            default:
                // Tool rows, system rows and other non-conversational entries are skipped.
                continue
            }
        }
        return result
    }

    private static func cleanUserMessage(_ message: SessionMessage) -> String? {
        // Steer messages carry the person's own words in `displayContent`.
        if let display = message.displayContent?.trimmingCharacters(in: .whitespacesAndNewlines),
           !display.isEmpty {
            return collapseWhitespace(display)
        }
        var raw = message.content.text
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }

        // Compaction summaries are machine-authored unless a restated user request follows.
        if let restated = CompactionSummary.restatedRequest(raw) {
            raw = restated
        } else if let parts = CompactionSummary.parse(raw) {
            guard !parts.after.isEmpty else { return nil }
            raw = parts.after
        } else if CompactionSummary.matches(raw) {
            return nil
        }

        if HermesScaffold.isHidden(raw) || HermesScaffold.isAutoContinue(raw) || HermesScaffold.isRunEvent(raw) {
            return nil
        }

        let head = raw.drop(while: \.isWhitespace)
        if machinePrefixes.contains(where: { head.hasPrefix($0) }) {
            return nil
        }

        raw = stripControlTags(raw)
        raw = StoredImages.split(raw, typedAsk: message.typedAsk).text
        if let invocation = SkillInvocation.parse(raw.trimmingCharacters(in: .whitespacesAndNewlines)) {
            raw = invocation.instruction
        }
        for marker in ["--- Attached Context ---", "--- Context Warnings ---"] {
            if let range = raw.range(of: marker) {
                raw = String(raw[..<range.lowerBound])
            }
        }
        raw = raw
            .components(separatedBy: "\n")
            .filter { $0.trimmingCharacters(in: .whitespaces) != "[screenshot]" }
            .joined(separator: "\n")
        raw = BotMentions.stripNote(raw)
        raw = AttachedFiles.extract(from: raw).text
        if let agentMessage = BotMentions.parseAgentMessage(raw) {
            raw = agentMessage.body
        } else if let delivery = Delivery.parse(raw, displayKind: message.displayKind) {
            raw = delivery.body
        }

        let collapsed = collapseWhitespace(raw)
        guard !collapsed.isEmpty, !BotMentions.isSilenceMarker(collapsed) else { return nil }
        return collapsed
    }

    private static func cleanAssistantMessage(_ message: SessionMessage) -> String? {
        var raw = message.content.text
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
        if CompactionSummary.matches(raw) || HermesScaffold.isHidden(raw) || HermesScaffold.isRunEvent(raw) {
            return nil
        }
        raw = stripControlTags(raw)
        let collapsed = collapseWhitespace(raw)
        guard !collapsed.isEmpty, !BotMentions.isSilenceMarker(collapsed) else { return nil }
        return collapsed
    }

    private static func stripControlTags(_ text: String) -> String {
        var result = text
        for tag in controlTags {
            let open = "<\(tag)>"
            let close = "</\(tag)>"
            while let start = result.range(of: open),
                  let end = result.range(of: close, range: start.upperBound..<result.endIndex) {
                result.replaceSubrange(start.lowerBound..<end.upperBound, with: " ")
            }
        }
        return result
    }

    /// Walks recent entries newest-first so the latest context always fits, then returns them in
    /// chronological order within `budget`.
    private static func packRecent(_ entries: [Entry], budget: Int, separator: String) -> [String] {
        var chosen: [String] = []
        var remaining = budget
        let perMessageCap = entries.count == 1 ? budget : min(recentMessageCap, budget)

        for entry in entries.reversed() {
            let neededSeparator = chosen.isEmpty ? 0 : separator.count
            let available = remaining - neededSeparator
            let prefixLength = entry.speaker.label.count + 2 // "<Speaker>: "
            guard available > prefixLength + 12 else { break }
            let allowance = min(available, perMessageCap)
            let formatted = format(entry, limit: allowance)
            chosen.append(formatted)
            remaining -= (formatted.count + neededSeparator)
        }
        return chosen.reversed()
    }

    private static func packRecentOnly(_ entries: [Entry], budget: Int) -> String? {
        let lines = packRecent(entries, budget: budget, separator: "\n")
        guard !lines.isEmpty else { return nil }
        return lines.joined(separator: "\n")
    }

    private static func format(_ entry: Entry, limit: Int) -> String {
        let prefix = "\(entry.speaker.label): "
        let bodyBudget = max(0, limit - prefix.count)
        return prefix + truncate(entry.text, limit: bodyBudget)
    }

    private static func truncate(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        guard limit > 1 else { return String(text.prefix(limit)) }
        let slice = String(text.prefix(limit - 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        return slice + "…"
    }

    // MARK: - Config & prompt

    /// Reads `auxiliary.title_generation.language` from a `GET /api/config` response.
    /// Returns `nil` when missing or blank so the prompt falls back to matching the user's language.
    public static func language(from config: JSONValue) -> String? {
        let raw = config["auxiliary"]?["title_generation"]?["language"]?.stringValue?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let raw, !raw.isEmpty else { return nil }
        return raw
    }

    /// System instructions sent to `llm.oneshot` (`task: "title_generation"`).
    public static func instructions(language: String?) -> String {
        let trimmedLanguage = language?.trimmingCharacters(in: .whitespacesAndNewlines)
        let languageRule: String
        if let trimmedLanguage, !trimmedLanguage.isEmpty {
            languageRule = "- Write the title in \(trimmedLanguage)."
        } else {
            languageRule = "- Write the title in the same language as the user's messages."
        }
        return """
            You name chat sessions so the user can recognize them in a sidebar list.
            Given the opening user message and recent turns of a conversation, output a single short title.

            Rules:
            - Name the conversation's topic and current focus. Never answer, continue, or reply to the conversation.
            - Keep it concise (3 to 7 words in English, or a short natural phrase of roughly 4 to 16 characters in CJK).
            - Preserve exact technical terms, filenames, identifiers, numbers, and error codes.
            - Output ONLY the plain title on a single line: no quotes, no markdown, no "Title:" prefix, no trailing punctuation.
            \(languageRule)
            """
    }

    /// JSON-RPC parameters for `llm.oneshot` (`tui_gateway/methods_session.py`).
    /// Omits `session_id` deliberately so Hermes routes to the profile's `auxiliary.title_generation`
    /// backend rather than borrowing a heavy live session model.
    public static func oneshotParams(
        excerpt: String,
        language: String?,
        profile: String?
    ) -> [String: JSONValue] {
        var params: [String: JSONValue] = [
            "task": .string("title_generation"),
            "instructions": .string(instructions(language: language)),
            "input": .string(excerpt),
            "temperature": .number(0.2),
            "max_tokens": .number(256),
        ]
        if let profile = profile?.trimmingCharacters(in: .whitespacesAndNewlines), !profile.isEmpty {
            params["profile"] = .string(profile)
        }
        return params
    }

    // MARK: - Response cleaning

    /// Normalizes a raw `llm.oneshot` response into a clean single-line title, or `nil` when
    /// nothing usable remains.
    public static func cleanTitle(_ raw: String, maxLength: Int = maxTitleLength) -> String? {
        guard maxLength > 0 else { return nil }
        var text = stripCodeFence(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        if let jsonTitle = extractJSONTitle(text) {
            text = jsonTitle
        }

        // First non-empty line.
        guard let firstLine = text
            .split(whereSeparator: \.isNewline)
            .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            .first(where: { !$0.isEmpty })
        else { return nil }

        var cleaned = collapseWhitespace(firstLine)

        // Strip prefixes and wrapping quotes/brackets (up to 3 passes for nested forms like `"Title: 'Foo'"`).
        for _ in 0..<3 {
            let before = cleaned
            cleaned = stripLeadingMarkup(cleaned)
            cleaned = stripTitlePrefix(cleaned)
            cleaned = stripWrappingQuotes(cleaned)
            cleaned = collapseWhitespace(cleaned)
            if cleaned == before { break }
        }

        cleaned = stripTrailingPunctuation(cleaned)
        cleaned = stripWrappingQuotes(cleaned)
        cleaned = stripTrailingPunctuation(cleaned)
        cleaned = collapseWhitespace(cleaned)

        guard !cleaned.isEmpty else { return nil }
        if cleaned.count > maxLength {
            cleaned = String(cleaned.prefix(maxLength)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func stripCodeFence(_ text: String) -> String {
        guard text.hasPrefix("```") else { return text }
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard lines.count >= 2, lines.last?.trimmingCharacters(in: .whitespaces) == "```" else {
            return text
        }
        return lines.dropFirst().dropLast().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractJSONTitle(_ text: String) -> String? {
        guard text.hasPrefix("{"), text.hasSuffix("}"),
              let data = text.data(using: .utf8),
              let json = JSONValue.parse(data),
              let title = json["title"]?.stringValue
        else { return nil }
        return title
    }

    private static func stripLeadingMarkup(_ text: String) -> String {
        var result = text
        while result.hasPrefix("#") {
            let dropped = result.drop(while: { $0 == "#" })
            if dropped.first?.isWhitespace == true {
                result = String(dropped).trimmingCharacters(in: .whitespaces)
            } else {
                break
            }
        }
        for bullet in ["- ", "* ", "• "] {
            if result.hasPrefix(bullet) {
                result = String(result.dropFirst(bullet.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return result
    }

    private static let titlePrefixes = [
        "session title:",
        "chat title:",
        "title:",
        "标题：",
        "标题:",
        "会话标题：",
        "会话标题:",
    ]

    private static func stripTitlePrefix(_ text: String) -> String {
        let lower = text.lowercased()
        for prefix in titlePrefixes {
            if lower.hasPrefix(prefix) {
                return String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return text
    }

    private static let quotePairs: [(Character, Character)] = [
        ("\"", "\""),
        ("'", "'"),
        ("`", "`"),
        ("“", "”"),
        ("‘", "’"),
        ("「", "」"),
        ("『", "』"),
        ("《", "》"),
        ("【", "】"),
    ]

    private static func stripWrappingQuotes(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespaces)
        var changed = true
        while changed, result.count >= 2 {
            changed = false
            if let first = result.first, let last = result.last,
               quotePairs.contains(where: { $0.0 == first && $0.1 == last }) {
                result = String(result.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                changed = true
            }
        }
        // Also strip stray unmatched ASCII quotes/backticks at the very edges.
        let strayQuotes = CharacterSet(charactersIn: "\"'`“”‘’")
        return result.trimmingCharacters(in: strayQuotes).trimmingCharacters(in: .whitespaces)
    }

    private static let trailingPunctuation = CharacterSet(charactersIn: ".!?,;:。！？，；：、…")

    private static func stripTrailingPunctuation(_ text: String) -> String {
        var result = text
        while let last = result.unicodeScalars.last, trailingPunctuation.contains(last) {
            result.unicodeScalars.removeLast()
            result = result.trimmingCharacters(in: .whitespaces)
        }
        return result
    }

    private static func collapseWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
