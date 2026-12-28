import Foundation

public protocol RewriteProvider: Sendable {
    /// Starts the model process ahead of time, so the next rewrite is quick.
    func warmUp() async
    func rewrite(_ text: String, style: RewriteStyle) async throws -> String
    func shutDown() async
}

public enum RewriteError: LocalizedError, Equatable {
    case notInstalled(String)
    case processEnded(String)
    case timedOut
    case emptyReply
    case toolUseBlocked
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notInstalled(let name): "The \(name) command was not found"
        case .processEnded(let name): "\(name) stopped unexpectedly. Check that you are signed in"
        case .timedOut: "The model took too long"
        case .emptyReply: "The model returned nothing"
        case .toolUseBlocked: "Stopped: the text made the model try to use a tool"
        case .failed(let message): message
        }
    }
}
