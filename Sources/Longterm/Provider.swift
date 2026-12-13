import Foundation

enum Provider: String, CaseIterable {
    case codex = "openai-codex"
    case openai, anthropic, google, deepseek, openrouter, compatible

    static let apiProviders = allCases.filter { $0 != .codex }

    var name: String {
        switch self {
        case .codex: "OpenAI Codex"
        case .openai: "OpenAI"
        case .anthropic: "Anthropic"
        case .google: "Google Gemini"
        case .deepseek: "DeepSeek"
        case .openrouter: "OpenRouter"
        case .compatible: localized("OpenAI 兼容")
        }
    }
}
