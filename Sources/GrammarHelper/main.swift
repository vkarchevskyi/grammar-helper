import AppKit
import GrammarCore

// `GrammarHelper --rewrite <style> [grok|grok-4.7|grok-standard|claude|codex]` rewrites standard input and exits. Handy for testing a provider.
let arguments = CommandLine.arguments
if let flag = arguments.firstIndex(of: "--rewrite") {
    let options = arguments.dropFirst(flag + 1)
    guard let style = options.first.flatMap(RewriteStyle.init) else {
        print("Styles: " + RewriteStyle.allCases.map(\.rawValue).joined(separator: ", "))
        exit(2)
    }
    let provider: any RewriteProvider = switch options.dropFirst().first {
    case "claude": ClaudeProvider()
    case "codex": CodexProvider()
    case "grok-4.7": GrokProvider(model: .v4_7)
    case "grok-standard": GrokProvider(fast: false)
    default: GrokProvider()
    }
    let text = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
    do {
        await provider.warmUp()
        try await Task.sleep(for: .seconds(4)) // Claude is still loading when warmUp returns.
        let start = ContinuousClock.now
        print(try await provider.rewrite(text, style: style))
        FileHandle.standardError.write(Data("took \(ContinuousClock.now - start)\n".utf8))
        await provider.shutDown()
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
        exit(1)
    }
}

let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
