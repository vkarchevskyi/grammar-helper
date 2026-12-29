import Foundation
import GrammarCore

enum ProviderKind: String, CaseIterable {
    case grok46 = "grok-4.6", grok47 = "grok-4.7", claude, codex

    var title: String {
        switch self {
        case .grok46: "Grok 4.6"
        case .grok47: "Grok 4.7"
        case .claude: "Claude Sonnet"
        case .codex: "Codex (GPT-6-Luna)"
        }
    }
}

@MainActor
enum Settings {
    static var provider: ProviderKind {
        get { UserDefaults.standard.string(forKey: "provider").flatMap(ProviderKind.init) ?? .grok46 }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "provider") }
    }

    static var grokFast: Bool {
        get { UserDefaults.standard.object(forKey: "grokFast") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "grokFast") }
    }

    static func makeProvider() -> any RewriteProvider {
        switch provider {
        case .grok46: GrokProvider(model: .v4_6, fast: grokFast)
        case .grok47: GrokProvider(model: .v4_7, fast: grokFast)
        case .claude: ClaudeProvider()
        case .codex: CodexProvider()
        }
    }
}
