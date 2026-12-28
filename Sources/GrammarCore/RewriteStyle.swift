public enum RewriteStyle: String, CaseIterable, Sendable {
    case grammar, formal, informal, friendly, concise, confident

    /// Styles offered in the overlay. Plain grammar fixes have their own hotkey.
    public static let overlayStyles: [RewriteStyle] = [.formal, .informal, .friendly, .concise, .confident]

    public var title: String {
        switch self {
        case .grammar: "Fix grammar"
        case .formal: "Formal"
        case .informal: "Informal"
        case .friendly: "Friendly"
        case .concise: "Concise"
        case .confident: "Confident"
        }
    }

    var instruction: String {
        let change = switch self {
        case .grammar: "Otherwise keep the wording, tone and style."
        case .formal: "Also rewrite it in a formal, professional tone."
        case .informal: "Also rewrite it in a casual, conversational tone."
        case .friendly: "Also rewrite it in a warm, friendly tone."
        case .concise: "Also make it as short and clear as possible without losing information."
        case .confident: "Also make it direct and confident, without hedging."
        }
        return "Fix every mistake in grammar, verb tense, spelling, punctuation and capitalization. " + change
    }
}
