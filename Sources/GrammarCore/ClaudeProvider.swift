import Foundation

/// Runs Claude Code in print mode. Each message gets a fresh process, started in advance.
public actor ClaudeProvider: RewriteProvider {
    private let model: String
    private let queue = SerialQueue()
    private var spare: JSONLineProcess?

    public init(model: String = "sonnet") { self.model = model }

    static func arguments(model: String) -> [String] {
        ["-p", "--safe-mode", "--model", model, "--tools", "", "--no-session-persistence",
         "--system-prompt", Prompt.system,
         "--input-format", "stream-json", "--output-format", "stream-json", "--verbose"]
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

    public func shutDown() {
        spare?.terminate()
        spare = nil
    }

    private func prepare() throws {
        if spare?.isRunning != true { spare = try start() }
    }

    private func start() throws -> JSONLineProcess {
        try JSONLineProcess(executable: CommandLineTool.find("claude"),
                            arguments: Self.arguments(model: model),
                            directory: CommandLineTool.workingDirectory())
    }

    private func ask(_ text: String, _ style: RewriteStyle) async throws -> String {
        try prepare()
        guard let process = spare else { throw RewriteError.processEnded("claude") }
        spare = nil
        defer { process.terminate() }
        return try await process.withTimeout(.seconds(30)) {
            try process.send(["type": "user", "message": ["role": "user", "content": Prompt.message(text: text, style: style)]])
            while true {
                if let reply = try Self.reply(in: try await process.next()) { return reply }
            }
        }
    }

    static func reply(in event: [String: Any]) throws -> String? {
        guard event["type"] as? String == "result" else { return nil }
        let result = event["result"] as? String
        guard event["is_error"] as? Bool != true, let result else {
            throw RewriteError.failed(result ?? "Claude could not finish the rewrite")
        }
        return result
    }
}
