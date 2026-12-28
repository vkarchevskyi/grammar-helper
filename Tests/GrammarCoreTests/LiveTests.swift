import Foundation
import Testing
@testable import GrammarCore

/// Calls the real models, so it uses plan limits. Run with `LIVE=1 swift test --filter LiveTests`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["LIVE"] != nil))
struct LiveTests {
    @Test(arguments: ["grok", "claude"]) func fixesSeveralMessagesInARow(name: String) async throws {
        let provider: any RewriteProvider = name == "grok" ? GrokProvider() : ClaudeProvider()
        await provider.warmUp()
        let messages = [("she dont like it", "like"), ("see you tomorow", "tomorrow"), ("i has a question", "have")]
        for (text, expected) in messages {
            try await Task.sleep(for: .seconds(3))
            let start = ContinuousClock.now
            let result = try await provider.rewrite(text, style: .grammar)
            print("\(name): \(ContinuousClock.now - start) \(result)")
            #expect(result.contains(expected) && result != text)
        }
        await provider.shutDown()
    }
}
