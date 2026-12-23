import Foundation
import Security

// Cloud models the person adds in Settings → Models. Their details live in UserDefaults;
// each API key lives only in the login Keychain, under the model's id. Keys never go back
// to the page, into files or into logs.
struct CloudModel: Codable, Equatable {
    var id: String
    var provider: String   // anthropic, openai, gemini or compatible
    var name: String       // shown in pickers
    var model: String      // the provider's model id
    var baseURL: String?   // required for compatible; optional override otherwise

    static let providers = ["anthropic", "openai", "gemini", "compatible"]
    var label: String { name.isEmpty ? model : name }
    var json: [String: Any] {
        ["id": id, "provider": provider, "name": label, "model": model, "baseURL": baseURL ?? "",
         "hasKey": CloudModels.key(for: id) != nil]
    }
}

enum CloudModels {
    #if MARGIN_TESTS
    static let defaults = testDefaults
    #else
    static let defaults = UserDefaults.standard
    #endif
    static let storeKey = "cloudModels"
    static let defaultKey = "defaultModel"
    static let service = "local.margin.anywhere.model-keys"

    static func all() -> [CloudModel] {
        guard let data = defaults.data(forKey: storeKey),
              let list = try? JSONDecoder().decode([CloudModel].self, from: data) else { return [] }
        return list
    }
    static func save(_ list: [CloudModel]) {
        defaults.set(try? JSONEncoder().encode(list), forKey: storeKey)
    }
    static func find(_ choice: String) -> CloudModel? {
        guard choice.hasPrefix("cloud:") else { return nil }
        let id = String(choice.dropFirst(6))
        return all().first { $0.id == id }
    }

    // The picker's default: "" is Apple Intelligence, a name is an Ollama model, cloud:<id> a cloud model.
    static var defaultChoice: String {
        get { defaults.string(forKey: defaultKey) ?? "" }
        set { defaults.set(newValue, forKey: defaultKey) }
    }

    // Validates and normalises a model from the Add form. The key is checked, not stored.
    static func make(_ payload: [String: Any]) throws -> CloudModel {
        let provider = payload["provider"] as? String ?? ""
        guard CloudModel.providers.contains(provider) else { throw failure("Choose a provider.") }
        let model = (payload["model"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty, model.count < 200 else { throw failure("Enter the model name, such as the provider lists it.") }
        var base = (payload["baseURL"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if provider == "compatible" && base.isEmpty { throw failure("Enter the endpoint's base URL, ending in /v1 for most servers.") }
        if !base.isEmpty {
            guard let url = URL(string: base), let scheme = url.scheme, ["https", "http"].contains(scheme), url.host != nil else {
                throw failure("The base URL must start with https://.")
            }
            guard url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else {
                throw failure("Use a base URL without credentials, a query or a fragment. Enter credentials in the API key field.")
            }
            if scheme == "http", !["127.0.0.1", "localhost", "::1"].contains(url.host ?? "") {
                throw failure("Use https:// for remote endpoints. Plain http:// works only for this Mac.")
            }
        }
        let name = (payload["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let id = (payload["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
        return CloudModel(id: id, provider: provider, name: String(name.prefix(60)), model: model, baseURL: base.isEmpty ? nil : base)
    }

    static func add(_ model: CloudModel, key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty && model.provider != "compatible" { throw failure("Enter the API key.") }
        if !trimmed.isEmpty { try setKey(trimmed, for: model.id) }
        else if all().contains(where: { $0.id == model.id }) { try deleteKey(model.id) }
        save(all().filter { $0.id != model.id } + [model])
    }
    static func remove(_ id: String) throws {
        try deleteKey(id)
        save(all().filter { $0.id != id })
        if defaultChoice == "cloud:" + id { defaultChoice = "" }
    }

    // MARK: Keychain

    #if MARGIN_TESTS
    private static var fakeKeys: [String: String] = [:]
    static func setKey(_ key: String, for id: String) throws { fakeKeys[id] = key }
    static func key(for id: String) -> String? { fakeKeys[id] }
    static func deleteKey(_ id: String) throws { fakeKeys[id] = nil }
    #else
    private static func query(_ id: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: id]
    }
    static func setKey(_ key: String, for id: String) throws {
        let changes = [kSecValueData as String: Data(key.utf8)]
        let updated = SecItemUpdate(query(id) as CFDictionary, changes as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw failure("Couldn't update the key in the Keychain.") }
        var item = query(id)
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrLabel as String] = "Margin Anywhere model key"
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw failure("Couldn't save the key in the Keychain (\(status)).") }
    }
    static func key(for id: String) -> String? {
        var item = query(id)
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func deleteKey(_ id: String) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw failure("Couldn't remove the key from the Keychain.")
        }
    }

    #endif

    // MARK: Calls

    // A tiny request that proves the URL, model and key work. Returns the reply's first words.
    static func test(_ model: CloudModel, key: String?) async throws -> String {
        let reply = try await stream(model, key: key, prompt: "Reply with the single word OK.", system: "Answer in one word.", maxTokens: 16) { _ in }
        return String(reply.prefix(40))
    }

    static func complete(_ model: CloudModel, system: String, prompt: String) async throws -> String {
        try await stream(model, key: nil, prompt: prompt, system: system) { _ in }
    }

    // onUpdate receives the complete answer so far, like LocalModels.stream. Cancel the Task to stop.
    static func stream(_ model: CloudModel, key: String? = nil, prompt: String, system: String, maxTokens: Int = 1024,
                       onUpdate: @MainActor (String) -> Void) async throws -> String {
        let secret = key ?? self.key(for: model.id) ?? ""
        if secret.isEmpty && model.provider != "compatible" {
            throw failure("model|This model has no API key. Add it again in Settings → Models.")
        }
        let request = try makeRequest(model, key: secret, prompt: prompt, system: system, maxTokens: maxTokens)
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw failure("model|No response from \(model.label).") }
        guard (200..<300).contains(http.statusCode) else {
            throw failure(httpFailure(http.statusCode, model: model))
        }
        var text = ""
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            guard let data = payload.data(using: .utf8),
                  let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if event["error"] is [String: Any] {
                throw failure("model|\(model.label) stopped with an error.")
            }
            if let chunk = delta(event, provider: model.provider), !chunk.isEmpty {
                text += chunk
                await onUpdate(text)
            }
            if model.provider == "anthropic", event["type"] as? String == "message_stop" { break }
        }
        try Task.checkCancellation()
        guard !text.isEmpty else { throw failure("model|\(model.label) returned an empty answer.") }
        return text
    }

    private static func makeRequest(_ model: CloudModel, key: String, prompt: String, system: String, maxTokens: Int) throws -> URLRequest {
        let body: [String: Any]
        var url: URL
        var headers = ["Content-Type": "application/json"]
        switch model.provider {
        case "anthropic":
            url = URL(string: (model.baseURL ?? "https://api.anthropic.com/v1") + "/messages")!
            headers["x-api-key"] = key
            headers["anthropic-version"] = "2023-06-01"
            body = ["model": model.model, "max_tokens": maxTokens, "stream": true, "system": system,
                    "messages": [["role": "user", "content": prompt]]]
        case "gemini":
            let base = model.baseURL ?? "https://generativelanguage.googleapis.com/v1beta"
            let name = model.model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model.model
            url = URL(string: base + "/models/" + name + ":streamGenerateContent?alt=sse")!
            headers["x-goog-api-key"] = key
            body = ["systemInstruction": ["parts": [["text": system]]],
                    "contents": [["role": "user", "parts": [["text": prompt]]]],
                    "generationConfig": ["maxOutputTokens": maxTokens]]
        default:
            url = URL(string: (model.baseURL ?? "https://api.openai.com/v1") + "/chat/completions")!
            if !key.isEmpty { headers["Authorization"] = "Bearer " + key }
            body = ["model": model.model, "stream": true, "max_tokens": maxTokens,
                    "messages": [["role": "system", "content": system], ["role": "user", "content": prompt]]]
        }
        var request = URLRequest(url: url, timeoutInterval: 180)
        request.httpMethod = "POST"
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private static func delta(_ event: [String: Any], provider: String) -> String? {
        switch provider {
        case "anthropic":
            guard event["type"] as? String == "content_block_delta" else { return nil }
            return (event["delta"] as? [String: Any])?["text"] as? String
        case "gemini":
            let candidate = (event["candidates"] as? [[String: Any]])?.first
            let parts = (candidate?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            return parts.compactMap { $0["text"] as? String }.joined()
        default:
            let choice = (event["choices"] as? [[String: Any]])?.first
            return (choice?["delta"] as? [String: Any])?["content"] as? String
        }
    }

    // A short plain sentence for the page's "kind|message" notice. Never includes the key.
    // Provider errors may echo request content. Only surface known status messages.
    static func httpFailure(_ status: Int, model: CloudModel) -> String {
        switch status {
        case 401, 403: return "model|\(model.label) rejected the API key. Check it in Settings → Models."
        case 404: return "model|\(model.label) wasn't found. Check the model name\(model.provider == "compatible" ? " and base URL" : "")."
        case 429: return "model|\(model.label) is rate limited or out of credit. Try again shortly, or switch model."
        case 500...599: return "model|\(model.label) had a server error (\(status)). Retry, or switch model."
        default: return "model|\(model.label) couldn't answer (\(status))."
        }
    }
}
