import Foundation

/// Any model on OpenRouter, reached with the user's own key through its Anthropic-compatible Messages
/// endpoint, so every request is the same Messages body talkflow already builds for Anthropic. Opt-in:
/// nothing here is used until the user saves a key in Settings > API keys.
///
/// The model serves meeting notes (summary and Ask). A Claude model (`anthropic/...`) also answers Claude
/// punctuation and spoken corrections. While it is set up it comes after Azure AI Foundry and before the
/// direct Anthropic and OpenAI keys, since the user chose it on purpose.
///
/// Docs: https://openrouter.ai/docs/api/api-reference/anthropic-messages/create-messages
enum OpenRouter {
    static let messagesURL = URL(string: "https://openrouter.ai/api/v1/messages")!
    static let defaultModel = "anthropic/claude-sonnet-5.5"

    struct Config: Equatable {
        let model: String
    }

    static func headers(_ key: String) -> [String: String] {
        ["authorization": "Bearer \(key)", "anthropic-version": "2023-06-01", "content-type": "application/json",
         "HTTP-Referer": "https://talkflow.live", "X-Title": "talkflow"]
    }

    /// Nil without a key; a blank model means `defaultModel`. Pure, for the self-test.
    static func config(model: String?, hasKey: Bool) -> Config? {
        guard hasKey else { return nil }
        let name = (model ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return Config(model: name.isEmpty ? defaultModel : name)
    }

    /// What is saved now, or nil when OpenRouter is not set up.
    static var current: Config? { config(model: Preferences.openRouterModel, hasKey: APIKeys.hasKey(.openRouter)) }

    /// Claude punctuation and corrections only go to a Claude model.
    static func usableForClaude(_ model: String) -> Bool { model.lowercased().hasPrefix("anthropic/") }

    /// The closest built-in model, which decides only the request options that differ by model (Haiku takes
    /// no effort setting). The model's own id is what is sent.
    static func standIn(model: String) -> NotesAIModel {
        let name = model.lowercased()
        if name.contains("haiku") { return .claudeHaiku }
        if name.contains("opus") { return .claudeOpus }
        return .claudeSonnet
    }

    /// A tiny real request (a few tokens, billed to the user's OpenRouter account) that proves the key and
    /// model work together, before they are saved. Calls `completion` on the main queue with nil on
    /// success, else a short message for Settings.
    static func test(model: String, key: String, completion: @escaping (String?) -> Void) {
        var request = URLRequest(url: messagesURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        for (name, value) in headers(key) { request.setValue(value, forHTTPHeaderField: name) }
        let body: [String: Any] = ["model": model, "max_tokens": 8, "messages": [["role": "user", "content": "Reply with OK."]]]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        CloudTranscriber.session.dataTask(with: request) { _, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            let message: String?
            if let error {
                message = (error as? URLError)?.code == .timedOut ? "OpenRouter did not answer in 30 seconds." : "Couldn't reach OpenRouter."
            } else {
                message = testMessage(status: code, model: model)
            }
            DispatchQueue.main.async { completion(message) }
        }.resume()
    }

    /// Plain words for a test's HTTP status. Pure, for the self-test.
    static func testMessage(status: Int, model: String) -> String? {
        switch status {
        case 200..<300: return nil
        case 401, 403: return "OpenRouter rejected this key. Create one at openrouter.ai/keys."
        case 402: return "Your OpenRouter account is out of credits."
        case 400, 404: return "OpenRouter has no model \"\(model)\". Copy the id from openrouter.ai/models."
        case 429: return "OpenRouter says this model is busy. Try again in a minute."
        default: return "OpenRouter answered with error \(status)."
        }
    }
}
