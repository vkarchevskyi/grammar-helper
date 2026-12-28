import Foundation

/// Where to find a CLI, and how to run it. Apps opened from Finder don't get the shell's PATH.
enum CommandLineTool {
    static let searchPaths: [String] = {
        let home = NSHomeDirectory()
        return ["\(home)/.local/bin", "\(home)/.grok/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
    }()

    static func find(_ name: String) throws -> URL {
        for directory in searchPaths {
            let path = "\(directory)/\(name)"
            if FileManager.default.isExecutableFile(atPath: path) { return URL(fileURLWithPath: path) }
        }
        throw RewriteError.notInstalled(name)
    }

    /// Runs a command to the end and returns its exit status.
    static func run(_ name: String, _ arguments: [String]) async throws -> Int32 {
        let process = Process()
        process.executableURL = try find(name)
        process.arguments = arguments
        process.environment = environment()
        process.currentDirectoryURL = try workingDirectory()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }

    /// Drops API keys, so the CLIs always use the subscription sign-in and never paid API billing.
    static func environment(from base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var result = base.filter { key, _ in
            !key.hasSuffix("_API_KEY") && !key.hasPrefix("ANTHROPIC_") && !key.hasPrefix("CLAUDE")
        }
        result["PATH"] = searchPaths.joined(separator: ":")
        return result
    }

    /// An empty folder, so the CLIs pick up no project files or instructions.
    static func workingDirectory() throws -> URL {
        let url = URL.applicationSupportDirectory.appending(path: "GrammarHelper/workspace", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
