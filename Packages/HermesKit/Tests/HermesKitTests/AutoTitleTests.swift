import Foundation
import Testing
@testable import HermesKit

@Suite("AutoTitle")
struct AutoTitleTests {
    // MARK: - Excerpt building

    @Test("Empty session returns nil")
    func emptySessionReturnsNil() {
        #expect(AutoTitle.excerpt(from: []) == nil)
    }

    @Test("Tool-only and machine-opener-only messages return nil")
    func skipsToolAndMachineOnlySession() {
        let messages = [
            SessionMessage(id: 1, role: "system", content: .text("System prompt")),
            SessionMessage(id: 2, role: "user", content: .text("[CONTEXT COMPACTION — previous messages summarized]")),
            SessionMessage(id: 3, role: "user", content: .text("[System: recovery nudge]")),
            SessionMessage(id: 4, role: "user", content: .text("[System note: Your previous turn was interrupted]")),
            SessionMessage(id: 5, role: "user", content: .text("[Runtime note: profile switched]")),
            SessionMessage(id: 6, role: "user", content: .text("[Background process p1 still running after 2m (heartbeat #3)\nCommand: swift test")),
            SessionMessage(
                id: 7,
                role: "assistant",
                content: .none,
                toolCalls: [ToolCall(id: "c1", name: "terminal", arguments: "{}")]
            ),
            SessionMessage(id: 8, role: "tool", content: .text("exit 0"), toolCallID: "c1", toolName: "terminal"),
            SessionMessage(id: 9, role: "assistant", content: .text("[SILENT]")),
            SessionMessage(id: 10, role: "user", content: .text("hidden row"), displayKind: "hidden"),
            SessionMessage(id: 11, role: "user", content: .text("internal"), displayKind: "internal_notification"),
        ]
        #expect(AutoTitle.excerpt(from: messages) == nil)
    }

    @Test("Keeps first user message and recent turns while skipping tool rows and machine openers")
    func keepsOpeningAndRecentTurns() {
        let messages = [
            SessionMessage(id: 1, role: "user", content: .text("[CONTEXT COMPACTION]\nOld summary")),
            SessionMessage(id: 2, role: "user", content: .text("<memory-context>recalled note</memory-context>Fix HTTP 502 on SidebarView.swift")),
            SessionMessage(id: 3, role: "assistant", content: .none, toolCalls: [ToolCall(id: "t1", name: "read_file", arguments: "{}")]),
            SessionMessage(id: 4, role: "tool", content: .text("huge tool output"), toolCallID: "t1", toolName: "read_file"),
            SessionMessage(id: 5, role: "assistant", content: .text("Found the timeout in BackendClient.swift.")),
            SessionMessage(id: 6, role: "user", content: .text("Also check iPhone IOSChatList menu")),
            SessionMessage(id: 7, role: "assistant", content: .text("Wired Auto-name into both lists.")),
        ]

        let excerpt = AutoTitle.excerpt(from: messages)
        #expect(excerpt != nil)
        #expect(excerpt?.contains("User: Fix HTTP 502 on SidebarView.swift") == true)
        #expect(excerpt?.contains("Assistant: Wired Auto-name into both lists.") == true)
        #expect(excerpt?.contains("huge tool output") == false)
        #expect(excerpt?.contains("recalled note") == false)
        #expect(excerpt?.contains("CONTEXT COMPACTION") == false)
    }

    @Test("Truncation order preserves opening user message and newest turns within budget")
    func truncationOrderPreservesOpeningAndNewest() {
        let opening = "Opening topic: migrate HermesKit push relay from v1 to v2 " + String(repeating: "A", count: 500)
        var messages: [SessionMessage] = [
            SessionMessage(id: 1, role: "user", content: .text(opening)),
        ]
        for idx in 2...12 {
            let role = idx.isMultiple(of: 2) ? "assistant" : "user"
            let marker = "TURN_\(idx)_MARKER " + String(repeating: "x", count: 220)
            messages.append(SessionMessage(id: idx, role: role, content: .text(marker)))
        }
        messages.append(SessionMessage(id: 13, role: "user", content: .text("FINAL_USER_DECISION: ship v2 today")))
        messages.append(SessionMessage(id: 14, role: "assistant", content: .text("FINAL_ASSISTANT_STATUS: all 42 tests green")))

        let excerpt = AutoTitle.excerpt(from: messages, maxCharacters: 1000)
        #expect(excerpt != nil)
        guard let excerpt else { return }
        #expect(excerpt.count <= 1000)
        // Opening message comes first (truncated to fit budget).
        #expect(excerpt.hasPrefix("User: Opening topic: migrate HermesKit push relay from v1 to v2"))
        // Newest turns are kept; early middle turns are dropped first.
        #expect(excerpt.contains("FINAL_USER_DECISION: ship v2 today"))
        #expect(excerpt.contains("FINAL_ASSISTANT_STATUS: all 42 tests green"))
        #expect(!excerpt.contains("TURN_2_MARKER"))
    }

    @Test("Single very long user message is capped to budget")
    func singleLongUserMessageCapped() {
        let messages = [
            SessionMessage(id: 1, role: "user", content: .text(String(repeating: "hello ", count: 400))),
        ]
        let excerpt = AutoTitle.excerpt(from: messages, maxCharacters: 1000)
        #expect(excerpt != nil)
        #expect((excerpt?.count ?? 0) <= 1000)
    }

    @Test("Merging opening and recent pages deduplicates overlapping ids in order")
    func mergeMessagesDeduplicates() {
        let opening = [
            SessionMessage(id: 1, role: "user", content: .text("First")),
            SessionMessage(id: 2, role: "assistant", content: .text("Second")),
            SessionMessage(id: 3, role: "user", content: .text("Third")),
        ]
        let recent = [
            SessionMessage(id: 2, role: "assistant", content: .text("Second")),
            SessionMessage(id: 3, role: "user", content: .text("Third")),
            SessionMessage(id: 4, role: "assistant", content: .text("Fourth")),
        ]
        let merged = AutoTitle.mergeMessages(opening: opening, recent: recent)
        #expect(merged.map(\.id) == [1, 2, 3, 4])
    }

    // MARK: - Config language & prompt

    @Test("Language config: empty, pinned, and missing/fallback branches")
    func languageConfigAndPromptBranches() {
        // 1. Empty string -> nil -> match user language
        let emptyConfig: JSONValue = .object([
            "auxiliary": .object(["title_generation": .object(["language": .string("   ")])]),
        ])
        #expect(AutoTitle.language(from: emptyConfig) == nil)
        let matchUserPrompt = AutoTitle.instructions(language: AutoTitle.language(from: emptyConfig))
        #expect(matchUserPrompt.contains("same language as the user's messages"))

        // 2. Non-empty language -> pinned in prompt
        let chineseConfig: JSONValue = .object([
            "auxiliary": .object(["title_generation": .object(["language": .string("  Chinese  ")])]),
        ])
        #expect(AutoTitle.language(from: chineseConfig) == "Chinese")
        let pinnedPrompt = AutoTitle.instructions(language: AutoTitle.language(from: chineseConfig))
        #expect(pinnedPrompt.contains("Write the title in Chinese."))
        #expect(!pinnedPrompt.contains("same language as the user's messages"))

        // 3. Missing config / read failure fallback (nil) -> match user language
        let missingConfig: JSONValue = .object([:])
        #expect(AutoTitle.language(from: missingConfig) == nil)
        let fallbackPrompt = AutoTitle.instructions(language: nil)
        #expect(fallbackPrompt.contains("same language as the user's messages"))

        // Prompt enforces naming rather than answering and preserving technical terms
        #expect(fallbackPrompt.contains("Never answer"))
        #expect(fallbackPrompt.contains("technical terms"))
    }

    @Test("Oneshot params route to title_generation without session_id")
    func oneshotParamsShape() {
        let params = AutoTitle.oneshotParams(excerpt: "User: hello", language: "Chinese", profile: "writer")
        #expect(params["task"]?.stringValue == "title_generation")
        #expect(params["input"]?.stringValue == "User: hello")
        #expect(params["profile"]?.stringValue == "writer")
        #expect(params["session_id"] == nil)
        #expect(params["instructions"]?.stringValue?.contains("Write the title in Chinese.") == true)
    }

    // MARK: - Title cleaning

    @Test("Cleans first line, prefixes, quotes, whitespace, trailing punctuation, and length")
    func cleansModelOutput() {
        #expect(AutoTitle.cleanTitle("Title: \"Fix HTTP 502 in SidebarView.swift!\"\nSecond line ignored") == "Fix HTTP 502 in SidebarView.swift")
        #expect(AutoTitle.cleanTitle("标题：「修复 Swift 6.2 编译报错」。") == "修复 Swift 6.2 编译报错")
        #expect(AutoTitle.cleanTitle("  -   `Migrate   relay   v2`...  ") == "Migrate relay v2")
        #expect(AutoTitle.cleanTitle("```json\n{\"title\": \"会话自动命名功能实现。\"}\n```") == "会话自动命名功能实现")
        #expect(AutoTitle.cleanTitle("### Session Title: “Debug C++ parser”？") == "Debug C++ parser")

        let overlong = String(repeating: "a", count: 140)
        #expect(AutoTitle.cleanTitle(overlong)?.count == 100)

        #expect(AutoTitle.cleanTitle("") == nil)
        #expect(AutoTitle.cleanTitle("   \n  ") == nil)
        #expect(AutoTitle.cleanTitle("\"Title: ...\"") == nil)
    }

    // MARK: - SettledList in-place update

    @Test("SettledList.update replaces title while preserving list metadata")
    func settledListUpdatePreservesMetadata() {
        let originalDate = Date(timeIntervalSince1970: 1_700_000_000)
        var row = HermesSession(id: "s1", title: "Old title", lastActive: originalDate, preview: "first msg")
        row.profile = "writer"
        row.keyProfile = "writer"
        row.archived = true

        var list = SettledList()
        let generation = list.reset()
        list.apply(SettledPage(sessions: [row], total: 1), offset: 0, limit: 10, generation: generation)

        var renamed = HermesSession(id: "s1", title: "New auto title", lastActive: nil, preview: nil)
        renamed.keyProfile = "writer"
        list.update(renamed)

        let updated = list.session(forKey: row.stableID)
        #expect(updated?.title == "New auto title")
        #expect(updated?.lastActive == originalDate)
        #expect(updated?.preview == "first msg")
        #expect(updated?.profile == "writer")
        #expect(updated?.keyProfile == "writer")
    }
}
