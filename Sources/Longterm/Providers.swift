import Foundation
import Security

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

    var variable: String {
        switch self {
        case .google: "GEMINI_API_KEY"
        case .compatible: "LONGTERM_COMPATIBLE_KEY"
        default: "\(rawValue.uppercased())_API_KEY"
        }
    }

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "app.longterm.provider",
            kSecAttrAccount as String: rawValue,
        ]
    }

    func readKey() throws -> String? {
        var attributes = query
        attributes[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        return (result as? Data).flatMap { String(data: $0, encoding: .utf8) }
    }

    func saveKey(_ key: String) throws {
        let value = [kSecValueData as String: Data(key.utf8)]
        let status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            try check(SecItemAdd(query.merging(value) { _, new in new } as CFDictionary, nil))
        } else {
            try check(status)
        }
    }

    func removeKey() throws {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private func check(_ status: OSStatus) throws {
        if status != errSecSuccess {
            throw AppError(SecCopyErrorMessageString(status, nil) as String? ?? localized("无法访问钥匙串。"))
        }
    }
}

// Pi reads the reference to the environment variable, never the key itself, from models.json.
struct CompatibleEndpoint: Codable {
    struct Entry: Codable { let id: String }
    var baseUrl: String
    var models: [Entry]
    var api = "openai-completions"
    var apiKey = "$" + Provider.compatible.variable

    init(address: String, modelIDs: String) throws {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: address), let host = url.host, url.user == nil, url.password == nil,
            url.query == nil, url.fragment == nil,
            url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host))
        else { throw AppError(localized("请填写 HTTPS 服务地址，本机服务也可使用 HTTP。")) }
        baseUrl = address
        let ids = modelIDs.split { $0.isWhitespace || $0 == "," || $0 == "，" }.map(String.init)
        guard !ids.isEmpty else { throw AppError(localized("请至少填写一个模型 ID。")) }
        models = ids.map(Entry.init)
    }

    func save(to file: URL) throws {
        let config = ["providers": [Provider.compatible.rawValue: self]]
        try JSONEncoder().encode(config).write(to: file, options: .atomic)
    }

    static func load(from file: URL) throws -> Self? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let config = try JSONDecoder().decode([String: [String: Self]].self, from: Data(contentsOf: file))
        return config["providers"]?[Provider.compatible.rawValue]
    }
}
