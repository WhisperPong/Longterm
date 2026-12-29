import Foundation
import Testing

@testable import Longterm

struct ModelDiscoveryTests {
    @Test @MainActor func pickerSearchesProviderNameLabelAndIDWithoutChangingOrder() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var api = APIProviders()
        api.keys[.deepseek] = "stub"
        api.compatible = try CompatibleAPI(address: "https://models.example.org/v1", key: "stub", models: "custom")
        let providers = ModelProviders(catalogDirectory: directory) { _ in
            Data(
                """
                {"data":[
                    {"id":"alpha","name":"Best","created":1},
                    {"id":"beta","name":"Fast","created":2}
                ]}
                """.utf8)
        }
        providers.restoreAPI(api)
        await providers.refreshModels(.deepseek)

        #expect(providers.models(matching: "") == providers.models)
        #expect(providers.models(matching: "deepSEEK").map(\.id) == ["beta", "alpha"])
        #expect(providers.models(matching: "FAST").map(\.id) == ["beta"])
        #expect(providers.models(matching: "alpha").map(\.label) == ["Best"])
        #expect(providers.models(matching: "missing").isEmpty)
        let custom = try #require(providers.models(matching: "custom").first)
        #expect(providers.historyPrompt(for: custom).contains("https://models.example.org/v1"))
    }

    @Test func deepSeekReplacesBundledIDsAndUsesRemoteLimits() async throws {
        var api = APIProviders()
        try api.loadCatalog()
        api.keys[.deepseek] = "test-key"
        let models = try await api.discover(.deepseek) { request in
            #expect(request.url?.absoluteString == "https://api.deepseek.com/models")
            #expect(request.httpMethod == "GET")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
            #expect(request.httpBody == nil)
            return Data(
                """
                {"data":[
                    {"id":"deepseek-flash","name":"Latest Flash","context_window":1048576,"max_output_tokens":393216},
                    {"id":"deepseek-future"}, {"id":"deepseek-flash"}, {"id":" "}
                ]}
                """.utf8)
        }
        api.setCatalog(models, for: .deepseek)
        #expect(api.models.map(\.id) == ["deepseek-flash", "deepseek-future"])
        #expect(api.models.first?.label == "Latest Flash")
        #expect(api.models.first?.contextWindow == 1_048_576)
        #expect(api.models.first?.maxTokens == 393_216)
        #expect(api.models.allSatisfy { $0.service == .deepseek })
    }

    @Test func bearerProvidersDiscoverTextModelsWithoutMixingCredentialsOrHidingNewIDs() async throws {
        var api = APIProviders()
        api.keys = [.openai: "openai", .openrouter: "openrouter", .deepseek: "not-used"]
        api.compatible = try CompatibleAPI(
            address: "https://models.example.org/api/v1", key: "compatible", models: "")
        let destinations: [Provider: String] = [
            .openai: "https://api.openai.com/v1/models",
            .openrouter: "https://openrouter.ai/api/v1/models",
            .compatible: "https://models.example.org/api/v1/models",
        ]
        for (provider, url) in destinations {
            let models = try await api.discover(provider) { request in
                #expect(request.url?.absoluteString == url)
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + provider.rawValue)
                return Data(
                    """
                    {"data":[
                        {"id":"text-embedding-3-large"},
                        {"id":"older","created":120},
                        {"id":"future-chat","created":130,"context_length":65536,"top_provider":{"max_completion_tokens":9012},"supported_parameters":["tools","tool_choice"]},
                        {"id":"speech","architecture":{"output_modalities":["audio"]}},
                        {"id":"gpt-image-5"},
                        {"id":"text-only","supported_parameters":["temperature"]}
                    ]}
                    """.utf8)
            }
            #expect(models.map(\.id) == ["future-chat", "older"])
            #expect(models.first?.contextWindow == 65536)
            #expect(models.first?.maxTokens == 9012)
            api.setCatalog(models, for: provider)
        }
        #expect(api.models.count == 6)
        api.compatible = try CompatibleAPI(
            address: "https://models.example.org/api/v1", key: "compatible", models: "custom, older")
        #expect(api.models.filter { $0.service == .compatible }.map(\.id) == ["future-chat", "older", "custom"])
    }

    @Test func nativeCatalogsReadEveryPageAndKeepKeysOutOfURLs() async throws {
        var api = APIProviders()
        api.keys = [.anthropic: "test-claude-secret", .google: "test-gemini-secret"]
        let claude = try await api.discover(.anthropic) { request in
            let url = try #require(request.url)
            #expect(url.host == "api.anthropic.com" && url.path == "/v1/models")
            #expect(!url.absoluteString.contains("secret"))
            #expect(request.value(forHTTPHeaderField: "x-api-key") == "test-claude-secret")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
            if url.query?.contains("after_id=claude-new") == true {
                return Data(#"{"data":[{"id":"claude-old"}],"has_more":false}"#.utf8)
            }
            return Data(
                """
                {"data":[{"id":"claude-new","display_name":"New Claude","max_input_tokens":200000,"max_tokens":64000}],
                "has_more":true,"last_id":"claude-new"}
                """.utf8)
        }
        #expect(claude.map(\.label) == ["New Claude", "claude-old"])
        #expect(claude.first?.contextWindow == 200000)
        #expect(claude.first?.maxTokens == 64000)

        let gemini = try await api.discover(.google) { request in
            let url = try #require(request.url)
            #expect(url.host == "generativelanguage.googleapis.com" && url.path == "/v1beta/models")
            #expect(!url.absoluteString.contains("secret"))
            #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "test-gemini-secret")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            if url.query?.contains("pageToken=next") == true {
                return Data(
                    #"{"models":[{"name":"models/gemini-two","supportedGenerationMethods":["generateContent"]}]}"#
                        .utf8)
            }
            return Data(
                """
                {"models":[
                    {"name":"models/gemini-one","displayName":"One","inputTokenLimit":80000,"outputTokenLimit":8192,"supportedGenerationMethods":["generateContent"]},
                    {"name":"models/other","supportedGenerationMethods":["embedContent"]},
                    {"name":"models/gemini-tts","supportedGenerationMethods":["generateContent"]}
                ],"nextPageToken":"next"}
                """.utf8)
        }
        #expect(gemini.map(\.id) == ["gemini-one", "gemini-two"])
        #expect(gemini.first?.label == "One")
        #expect(gemini.first?.contextWindow == 80000)
        #expect(gemini.first?.maxTokens == 8192)
    }

    @MainActor @Test func refreshCachesLastSuccessAndDoesNotBlockOtherProvidersOnFailure() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var connections = APIProviders()
        try connections.loadCatalog()
        connections.keys = [.deepseek: "secret-key", .openai: "secret-openai"]
        let first = ModelProviders(catalogDirectory: directory) { request in
            if request.url?.host == "api.openai.com" { throw URLError(.notConnectedToInternet) }
            return Data(#"{"data":[{"id":"deepseek-next"}]}"#.utf8)
        }
        first.restoreAPI(connections)
        await first.refreshModels()
        #expect(first.models.filter { $0.service == .deepseek }.map(\.id) == ["deepseek-next"])
        #expect(first.catalogErrors[.openai] != nil)
        #expect(first.catalogErrors[.deepseek] == nil)
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            #expect(try !String(contentsOf: file, encoding: .utf8).contains("secret-"))
        }
        let offline = ModelProviders(catalogDirectory: directory) { _ in throw URLError(.notConnectedToInternet) }
        offline.restoreAPI(connections)
        await offline.refreshModels()
        #expect(offline.models.filter { $0.service == .deepseek }.map(\.id) == ["deepseek-next"])
        #expect(offline.catalogErrors[.deepseek] != nil)
        #expect(!offline.busy)
    }

    @Test func discoveryOnlyReusesKnownMetadataForIDsStillOffered() throws {
        var api = APIProviders()
        try api.loadCatalog()
        api.keys[.openai] = "test"
        let bundled = try #require(api.models.first { $0.contextWindow != nil && $0.maxTokens != nil })
        api.setCatalog([Model(provider: "openai", id: bundled.id)], for: .openai)
        #expect(api.models.count == 1)
        #expect(api.models.first?.contextWindow == bundled.contextWindow)
        #expect(api.models.first?.maxTokens == bundled.maxTokens)
        api.setCatalog([Model(provider: "openai", id: bundled.id, contextWindow: 900000)], for: .openai)
        #expect(api.models.first?.contextWindow == 900000)
    }
}
