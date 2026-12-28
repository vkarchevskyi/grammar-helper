/// Runs async jobs one after another, so a warm-up never overlaps a rewrite.
actor SerialQueue {
    private var last: Task<Void, Never>?

    func run<T: Sendable>(_ job: @escaping @Sendable () async throws -> T) async throws -> T {
        let previous = last
        let task = Task {
            await previous?.value
            return try await job()
        }
        last = Task { _ = await task.result }
        return try await task.value
    }
}
