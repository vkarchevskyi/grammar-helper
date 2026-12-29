import Foundation

/// Runs Codex as an app server. One process stays open; each message gets its own thread, which is never saved.
public actor CodexProvider: RewriteProvider {
    private let model: String
    private let queue = SerialQueue()
    private var process: JSONLineProcess?
    private var lastID = 0

    public init(model: String = "gpt-6-luna") { self.model = model }

    /// Allows only the ChatGPT sign-in, never API billing, and skips the user's own Codex hooks.
    static let arguments = ["app-server", "--forced-login-method", "chatgpt", "--disable", "hooks"]

    /// `isolatedDynamicTools` starts a thread with only the tools listed in `dynamicTools`, so with none at all.
    static func threadParameters(model: String, directory: String) -> [String: Any] {
        ["model": model, "cwd": directory, "ephemeral": true,
         "baseInstructions": Prompt.system, "developerInstructions": "",
         "isolatedDynamicTools": true, "dynamicTools": [Any](), "environments": [Any](),
         "sandbox": "read-only", "approvalPolicy": "never"]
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
        return try Prompt.clean(reply, original: text)
    }

    public func shutDown() { stop() }

    private func stop() {
        process?.terminate()
        process = nil
    }

    private func prepare() async throws {
        if process?.isRunning == true { return }
        stop()
        process = try JSONLineProcess(executable: CommandLineTool.find("codex"), arguments: Self.arguments,
                                      directory: CommandLineTool.workingDirectory())
        _ = try await call("initialize", [
            "clientInfo": ["name": "grammar_helper", "version": "1"], "capabilities": ["experimentalApi": true],
        ])
        try process?.send(["method": "initialized"])
    }

    private func ask(_ text: String, _ style: RewriteStyle) async throws -> String {
        try await prepare()
        let directory = try CommandLineTool.workingDirectory().path
        let started = try await call("thread/start", Self.threadParameters(model: model, directory: directory))
        guard let id = (started["thread"] as? [String: Any])?["id"] as? String else {
            throw RewriteError.failed("Codex did not open a thread")
        }
        let reply = try await exchange("turn/start", [
            "threadId": id, "effort": "low",
            "input": [["type": "text", "text": Prompt.message(text: text, style: style)]],
        ], untilTurnEnds: true).text
        _ = try? await call("thread/unsubscribe", ["threadId": id]) // Lets the server forget the thread.
        return reply
    }

    private func call(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        try await exchange(method, params, untilTurnEnds: false).result
    }

    /// Sends a request and reads until its response, or until the turn it started has ended.
    private func exchange(_ method: String, _ params: [String: Any],
                          untilTurnEnds: Bool) async throws -> (result: [String: Any], text: String) {
        guard let process else { throw RewriteError.processEnded("codex") }
        lastID += 1
        let id = lastID
        do {
            return try await process.withTimeout(.seconds(30)) {
                try process.send(["id": id, "method": method, "params": params])
                var text = ""
                while true {
                    let message = try await process.next()
                    switch try Self.event(in: message, waitingFor: id) {
                    case .response(let result): if !untilTurnEnds { return (result, text) }
                    case .text(let whole): text = whole
                    case .turnEnded: if untilTurnEnds { return ([:], text) }
                    case .request(let requestID):
                        try process.send(["id": requestID, "error": ["code": -32601, "message": "Not supported"]])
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
        case response([String: Any]), text(String), turnEnded, request(Any), other
    }

    static func event(in message: [String: Any], waitingFor id: Int) throws -> Event {
        guard let method = message["method"] as? String else {
            guard message["id"] as? Int == id else { return .other }
            if let error = message["error"] as? [String: Any] { throw failure(error) }
            return .response(message["result"] as? [String: Any] ?? [:])
        }
        if let requestID = message["id"] { return .request(requestID) }
        let params = message["params"] as? [String: Any]
        switch method {
        case "item/started", "item/completed":
            let item = params?["item"] as? [String: Any]
            switch item?["type"] as? String {
            case "agentMessage": return method == "item/completed" ? .text(item?["text"] as? String ?? "") : .other
            case "userMessage", "reasoning": return .other
            default: throw RewriteError.toolUseBlocked
            }
        case "turn/completed":
            let turn = params?["turn"] as? [String: Any]
            guard turn?["status"] as? String == "completed" else { throw failure(turn?["error"] as? [String: Any]) }
            return .turnEnded
        default: return .other
        }
    }

    private static func failure(_ error: [String: Any]?) -> RewriteError {
        .failed("Codex: " + (error?["message"] as? String ?? "could not finish the rewrite"))
    }
}
