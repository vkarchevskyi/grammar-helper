import Foundation
import Testing
@testable import GrammarCore

struct ProviderTests {
    @Test func cleanRestoresWhitespaceAndDropsTags() throws {
        #expect(try Prompt.clean("<text-0a1b2c3d>\nHi.\n</text-0a1b2c3d>", original: "  hi\n") == "  Hi.\n")
        #expect(throws: RewriteError.emptyReply) { try Prompt.clean(" \n", original: "hi") }
    }

    @Test func messageWrapsTextInUnguessableTag() {
        #expect(Prompt.message(text: "hi", style: .formal, tag: "text-1").hasSuffix("<text-1>\nhi\n</text-1>"))
        #expect(Prompt.randomTag() != Prompt.randomTag())
    }

    @Test func environmentDropsPaidKeys() {
        let result = CommandLineTool.environment(from: [
            "XAI_API_KEY": "x", "CURSOR_API_KEY": "x", "ANTHROPIC_AUTH_TOKEN": "x", "CLAUDECODE": "1", "HOME": "/h",
        ])
        #expect(Set(result.keys) == ["HOME", "PATH"])
    }

    @Test func grokUsesFastModelAndDeniesTools() {
        #expect(GrokProvider.arguments(model: .v4_6, fast: true).contains("grok-4.6[fast=true]"))
        let standard = GrokProvider.arguments(model: .v4_7, fast: false)
        #expect(standard.contains("grok-4.7"))
        #expect(standard.filter { $0 == "--deny" }.count == GrokProvider.deniedTools.count)
    }

    @Test func grokIsAskedToReplyWithoutThinking() {
        #expect(GrokProvider.systemPrompt.hasPrefix(Prompt.system))
        #expect(GrokProvider.message(text: "hi", style: .grammar).hasSuffix(">\nReply immediately without thinking."))
    }

    @Test func grokStopsOnToolUse() {
        let call: [String: Any] = ["method": "session/update", "params": ["update": ["sessionUpdate": "tool_call"]]]
        let permission: [String: Any] = ["id": 9, "method": "session/request_permission"]
        for message in [call, permission] {
            #expect(throws: RewriteError.toolUseBlocked) { try GrokProvider.event(in: message, waitingFor: 1) }
        }
    }

    @Test func grokReadsTextAndResult() throws {
        let chunk: [String: Any] = ["method": "session/update", "params": [
            "update": ["sessionUpdate": "agent_message_chunk", "content": ["type": "text", "text": "Hi"]]]]
        guard case .text("Hi") = try GrokProvider.event(in: chunk, waitingFor: 1) else { return #expect(Bool(false)) }
        guard case .finished = try GrokProvider.event(in: ["id": 1, "result": [:]], waitingFor: 1) else { return #expect(Bool(false)) }
        #expect(throws: RewriteError.failed("Grok: no")) {
            try GrokProvider.event(in: ["id": 1, "error": ["message": "no"]], waitingFor: 1)
        }
    }

    @Test func claudeReadsResultAndError() throws {
        #expect(try ClaudeProvider.reply(in: ["type": "assistant"]) == nil)
        #expect(try ClaudeProvider.reply(in: ["type": "result", "result": "Hi"]) == "Hi")
        #expect(throws: RewriteError.failed("limit")) {
            try ClaudeProvider.reply(in: ["type": "result", "is_error": true, "result": "limit"])
        }
    }

    @Test func codexUsesSubscriptionAndNoTools() {
        #expect(CodexProvider.arguments.contains("chatgpt"))
        let thread = CodexProvider.threadParameters(model: "m", directory: "/d")
        #expect(thread["ephemeral"] as? Bool == true)
        #expect(thread["isolatedDynamicTools"] as? Bool == true)
        #expect((thread["dynamicTools"] as? [Any])?.isEmpty == true)
        #expect((thread["environments"] as? [Any])?.isEmpty == true)
    }

    @Test func codexReadsTextAndTurnEnd() throws {
        func event(_ method: String, _ params: [String: Any]) throws -> CodexProvider.Event {
            try CodexProvider.event(in: ["method": method, "params": params], waitingFor: 1)
        }
        guard case .text("Hi") = try event("item/completed", ["item": ["type": "agentMessage", "text": "Hi"]]),
              case .turnEnded = try event("turn/completed", ["turn": ["status": "completed"]]),
              case .response = try CodexProvider.event(in: ["id": 1, "result": [:]], waitingFor: 1)
        else { return #expect(Bool(false)) }
        #expect(throws: RewriteError.failed("Codex: limit")) {
            try event("turn/completed", ["turn": ["status": "failed", "error": ["message": "limit"]]])
        }
        #expect(throws: RewriteError.toolUseBlocked) {
            try event("item/started", ["item": ["type": "commandExecution"]])
        }
    }

    @Test func processTimesOutAndReportsExit() async throws {
        let directory = FileManager.default.temporaryDirectory
        let slow = try JSONLineProcess(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["20"], directory: directory)
        await #expect(throws: RewriteError.timedOut) {
            try await slow.withTimeout(.milliseconds(100)) { try await slow.next() }
        }
        let ended = try JSONLineProcess(executable: URL(fileURLWithPath: "/usr/bin/true"), arguments: [], directory: directory)
        await #expect(throws: RewriteError.processEnded("true")) { try await ended.next() }
    }
}
