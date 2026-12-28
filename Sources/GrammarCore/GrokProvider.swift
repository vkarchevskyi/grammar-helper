import Foundation

/// Runs Grok Build as an Agent Client Protocol server. One process stays open; each message gets its own session.
public actor GrokProvider: RewriteProvider {
    public enum Model: String, Sendable {
        case v4_6 = "grok-4.6", v4_7 = "grok-4.7"
    }

    private let model: Model
    private let fast: Bool
    private let queue = SerialQueue()
    private var process: JSONLineProcess?
    private var session: String?
    private var lastID = 0
    private var cleanup: Task<Void, Never>?

    public init(model: Model = .v4_6, fast: Bool = true) {
        self.model = model
        self.fast = fast
    }

    /// Grok's thinking can't be switched off and takes most of the time. Asking for less in both places shortens it.
    static let systemPrompt = Prompt.system + " This is a quick edit: do not think, plan, draft or double-check first. "
        + "Start the reply with the rewritten text immediately."

    static func message(text: String, style: RewriteStyle) -> String {
        Prompt.message(text: text, style: style) + "\nReply immediately without thinking."
    }

    /// This mode can't switch the agent's tools off, so every kind is denied. Without these rules,
    /// text containing instructions can make Grok run shell commands.
    static let deniedTools = ["Bash", "Read", "Edit", "Write", "Grep", "Glob", "WebFetch", "WebSearch", "MCPTool"]

    static func arguments(model: Model, fast: Bool) -> [String] {
        ["--permission-mode", "dontAsk"] + deniedTools.flatMap { ["--deny", $0] }
            + ["--disable-web-search", "--no-subagents", "--no-memory",
               "agent", "--no-leader", "-m", model.rawValue + (fast ? "[fast=true]" : ""), "--effort", "low", "stdio"]
    }

    public func warmUp() async {
        try? await queue.run { try await self.prepare() }
    }

    public func rewrite(_ text: String, style: RewriteStyle) async throws -> String {
        let reply = try await queue.run {
            do {
                return try await self.ask(text, style)
            } catch RewriteError.processEnded {
                return try await self.ask(text, style) // The waiting process had died: use a new one.
            }
        }
        Task { await warmUp() }
        return try Prompt.clean(reply, original: text)
    }

    public func shutDown() async {
        stop()
        await cleanup?.value
    }

    private func stop() {
        process?.terminate()
        process = nil
        session = nil
    }

    private func prepare() async throws {
        if process?.isRunning == true, session != nil { return }
        do {
            try await open(fast: fast)
        } catch RewriteError.failed where fast {
            stop()
            try await open(fast: false) // Fast mode is not on every plan.
        }
    }

    private func open(fast: Bool) async throws {
        let directory = try CommandLineTool.workingDirectory()
        if process?.isRunning != true {
            stop()
            process = try JSONLineProcess(executable: CommandLineTool.find("grok"),
                                          arguments: Self.arguments(model: model, fast: fast), directory: directory)
            _ = try await call("initialize", ["protocolVersion": 1, "clientCapabilities": [String: Any]()])
        }
        let result = try await call("session/new", [
            "cwd": directory.path, "mcpServers": [Any](), "_meta": ["systemPromptOverride": Self.systemPrompt],
        ]).result
        guard let id = result["sessionId"] as? String else { throw RewriteError.failed("Grok did not open a session") }
        session = id
    }

    private func ask(_ text: String, _ style: RewriteStyle) async throws -> String {
        try await prepare()
        guard let id = session else { throw RewriteError.processEnded("grok") }
        session = nil
        defer { deleteFromHistory(id) }
        let reply = try await call("session/prompt", [
            "sessionId": id, "prompt": [["type": "text", "text": Self.message(text: text, style: style)]],
        ])
        guard reply.result["stopReason"] as? String == "end_turn" else {
            throw RewriteError.failed("Grok could not finish the rewrite")
        }
        _ = try? await call("session/close", ["sessionId": id])
        return reply.text
    }

    /// Grok saves every session. Delete ours, so the user's messages don't pile up in its history.
    /// One at a time, with retries: deletions that overlap can fail.
    private func deleteFromHistory(_ id: String) {
        let previous = cleanup
        cleanup = Task.detached(priority: .utility) {
            await previous?.value
            for _ in 0..<3 {
                if (try? await CommandLineTool.run("grok", ["sessions", "delete", id])) == 0 { return }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func call(_ method: String, _ params: [String: Any]) async throws -> (result: [String: Any], text: String) {
        guard let process else { throw RewriteError.processEnded("grok") }
        lastID += 1
        let id = lastID
        do {
            return try await process.withTimeout(.seconds(30)) {
                try process.send(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
                var text = ""
                while true {
                    let message = try await process.next()
                    switch try Self.event(in: message, waitingFor: id) {
                    case .text(let part): text += part
                    case .finished(let result): return (result, text)
                    case .request(let requestID):
                        try process.send(["jsonrpc": "2.0", "id": requestID,
                                          "error": ["code": -32601, "message": "Not supported"]])
                    case .other: break
                    }
                }
            }
        } catch {
            stop()
            throw error
        }
    }

    enum Event {
        case text(String), finished([String: Any]), request(Any), other
    }

    static func event(in message: [String: Any], waitingFor id: Int) throws -> Event {
        if message["method"] == nil {
            guard message["id"] as? Int == id else { return .other }
            if let error = message["error"] as? [String: Any] {
                throw RewriteError.failed("Grok: " + (error["message"] as? String ?? "unknown error"))
            }
            return .finished(message["result"] as? [String: Any] ?? [:])
        }
        if message["method"] as? String == "session/request_permission" { throw RewriteError.toolUseBlocked }
        if let requestID = message["id"] { return .request(requestID) }
        guard let update = (message["params"] as? [String: Any])?["update"] as? [String: Any] else { return .other }
        switch update["sessionUpdate"] as? String {
        case "agent_message_chunk": return .text((update["content"] as? [String: Any])?["text"] as? String ?? "")
        case "tool_call": throw RewriteError.toolUseBlocked
        default: return .other
        }
    }
}
