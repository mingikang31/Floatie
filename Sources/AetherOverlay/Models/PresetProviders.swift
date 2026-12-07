import Foundation

/// Built-in providers. IDs and profile IDs are hardcoded so logins persist across launches.
enum PresetProviders {
    private static func make(_ id: String, _ profile: String, _ name: String, _ url: String, _ newChat: String?, _ icon: String, _ hosts: [String]) -> AIProvider {
        AIProvider(
            id: UUID(uuidString: id)!,
            name: name,
            startURL: URL(string: url)!,
            newChatURL: newChat.flatMap { URL(string: $0) },
            icon: icon,
            profileID: UUID(uuidString: profile)!,
            isolatedProfile: true,
            allowedHosts: hosts
        )
    }

    static let gemini = make("A1000000-0000-4000-8000-000000000001", "B1000000-0000-4000-8000-000000000001",
                             "Gemini", "https://gemini.google.com/app", "https://gemini.google.com/app", "sparkles", ["gemini.google.com"])
    static let claude = make("A1000000-0000-4000-8000-000000000002", "B1000000-0000-4000-8000-000000000002",
                             "Claude", "https://claude.ai/new", "https://claude.ai/new", "asterisk", ["claude.ai"])
    static let chatGPT = make("A1000000-0000-4000-8000-000000000003", "B1000000-0000-4000-8000-000000000003",
                              "ChatGPT", "https://chatgpt.com", "https://chatgpt.com", "bubble.left.and.bubble.right", ["chatgpt.com", "chat.openai.com", "auth.openai.com", "auth0.openai.com"])
    static let perplexity = make("A1000000-0000-4000-8000-000000000004", "B1000000-0000-4000-8000-000000000004",
                                 "Perplexity", "https://www.perplexity.ai", "https://www.perplexity.ai", "magnifyingglass", ["perplexity.ai"])
    static let copilot = make("A1000000-0000-4000-8000-000000000005", "B1000000-0000-4000-8000-000000000005",
                              "Copilot", "https://copilot.microsoft.com", "https://copilot.microsoft.com", "airplane", ["copilot.microsoft.com"])
    static let deepSeek = make("A1000000-0000-4000-8000-000000000006", "B1000000-0000-4000-8000-000000000006",
                               "DeepSeek", "https://chat.deepseek.com", "https://chat.deepseek.com", "water.waves", ["chat.deepseek.com"])

    static let all: [AIProvider] = [gemini, claude, chatGPT, perplexity, copilot, deepSeek]
}
