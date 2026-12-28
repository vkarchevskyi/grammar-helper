import Foundation

/// A child process that exchanges one JSON object per line.
final class JSONLineProcess: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private var iterator: AsyncStream<Data>.Iterator
    private let name: String
    private let lock = NSLock()
    private var expired = false

    init(executable: URL, arguments: [String], directory: URL) throws {
        name = executable.lastPathComponent
        let output = Pipe()
        let (stream, continuation) = AsyncStream<Data>.makeStream()
        iterator = stream.makeAsyncIterator()

        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = CommandLineTool.environment()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // Writing to a process that has died must fail with an error, not kill the app.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        var buffer = Data()
        output.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                continuation.finish()
                return
            }
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                continuation.yield(Data(buffer[buffer.startIndex..<newline]))
                buffer = Data(buffer[buffer.index(after: newline)...])
            }
        }
        try process.run()
    }

    var isRunning: Bool { process.isRunning }

    func send(_ object: [String: Any]) throws {
        var line = try JSONSerialization.data(withJSONObject: object)
        line.append(UInt8(ascii: "\n"))
        do {
            try input.fileHandleForWriting.write(contentsOf: line)
        } catch {
            throw RewriteError.processEnded(name)
        }
    }

    /// The next JSON object, skipping lines that are not JSON. One caller at a time.
    func next() async throws -> [String: Any] {
        while let line = await iterator.next() {
            if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { return object }
        }
        throw lock.withLock { expired } ? RewriteError.timedOut : RewriteError.processEnded(name)
    }

    /// Runs `body`, and ends the process if it takes longer than `limit`.
    func withTimeout<T>(_ limit: Duration, _ body: () async throws -> T) async throws -> T {
        let timer = Task { [weak self] in
            try await Task.sleep(for: limit)
            guard let self else { return }
            self.lock.withLock { self.expired = true }
            self.terminate()
        }
        defer { timer.cancel() }
        return try await body()
    }

    func terminate() {
        if process.isRunning { process.terminate() }
    }

    deinit { terminate() }
}
