import Foundation
import GrammarCore

enum ProviderKind: String, CaseIterable {
    case grok, claude

    var title: String { self == .grok ? "Grok 4.7" : "Claude Sonnet" }
}

@MainActor
enum Settings {
    static var provider: ProviderKind {
        get { UserDefaults.standard.string(forKey: "provider").flatMap(ProviderKind.init) ?? .grok }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "provider") }
    }

    static var grokFast: Bool {
        get { UserDefaults.standard.object(forKey: "grokFast") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "grokFast") }
    }

    static func makeProvider() -> any RewriteProvider {
        switch provider {
        case .grok: GrokProvider(fast: grokFast)
        case .claude: ClaudeProvider()
        }
    }
}
