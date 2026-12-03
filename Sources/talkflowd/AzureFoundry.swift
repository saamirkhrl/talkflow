import Foundation

/// Models deployed in the user's own Microsoft Foundry (Azure AI Foundry) resource, used in place of a raw
/// Anthropic or OpenAI key. Opt-in: nothing here is used until the user saves an endpoint, a deployment and a
/// key in Settings > AI models.
///
/// One deployment serves every AI feature of its kind: a Claude deployment answers meeting notes (summary
/// and Ask), Claude punctuation and spoken corrections; an OpenAI deployment answers meeting notes. While it
/// is set up it takes precedence over the direct keys, since the user chose it on purpose.
///
/// Measured against a real Foundry resource (2026-12-02):
/// - `https://<resource>.services.ai.azure.com` serves both `/anthropic/v1/messages` and
///   `/openai/v1/responses`, so every endpoint form the portal shows is reduced to that host.
/// - The Claude route answers 401 to the `api-key` header and 200 to `x-api-key`; the OpenAI v1 route takes
///   `api-key`. Structured output (`output_config.format`) works on the Claude route.
/// - The OpenAI v1 route takes the deployment name as `model` and no `api-version`.
enum AzureFoundry {
    enum Family: String, CaseIterable, Equatable {
        case claude
        case openAI = "openai"

        var title: String { self == .claude ? "Claude" : "OpenAI" }
    }

    struct Config: Equatable {
        /// `https://<resource>.services.ai.azure.com`, or a custom https host given as is.
        let endpoint: URL
        let family: Family
        /// The deployment's name, sent as `model`.
        let deployment: String

        var messagesURL: URL { endpoint.appendingPathComponent("anthropic/v1/messages") }
        var responsesURL: URL { endpoint.appendingPathComponent("openai/v1/responses") }

        /// What the user's key goes in.
        func authHeaders(_ key: String) -> [String: String] {
            switch family {
            case .claude: return ["x-api-key": key, "anthropic-version": "2023-06-01"]
            case .openAI: return ["api-key": key]
            }
        }

        /// The resource's name, for Settings and the disclosure under a summary.
        var resourceName: String {
            let host = endpoint.host ?? ""
            return host.hasSuffix(".services.ai.azure.com") ? String(host.dropLast(".services.ai.azure.com".count)) : host
        }
    }

    private static let azureSuffixes = [".services.ai.azure.com", ".cognitiveservices.azure.com", ".openai.azure.com"]

    /// Any endpoint the Foundry portal shows (the resource endpoint, a Target URI with a path, the OpenAI
    /// endpoint) or a bare resource name, as the canonical `https://<resource>.services.ai.azure.com`. A
    /// custom https host (an API gateway in front of Foundry) is kept as scheme and host. Nil for anything
    /// that is not https, so a key is never sent in the clear.
    static func normalize(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let resourceName = "^[A-Za-z0-9][A-Za-z0-9-]{1,62}$"
        if trimmed.range(of: resourceName, options: .regularExpression) != nil {
            return URL(string: "https://\(trimmed.lowercased()).services.ai.azure.com")
        }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let components = URLComponents(string: withScheme), components.scheme?.lowercased() == "https",
              let host = components.host?.lowercased(), !host.isEmpty, host.contains(".") else { return nil }
        for suffix in azureSuffixes where host.hasSuffix(suffix) {
            let name = String(host.dropLast(suffix.count))
            guard name.range(of: resourceName, options: .regularExpression) != nil else { return nil }
            return URL(string: "https://\(name).services.ai.azure.com")
        }
        var out = URLComponents()
        out.scheme = "https"
        out.host = host
        out.port = components.port
        return out.url
    }

    /// From the given settings; nil unless all of it is there. Pure, for the self-test.
    static func config(endpoint: String?, family: String?, deployment: String?, hasKey: Bool) -> Config? {
        guard hasKey, let url = endpoint.flatMap(normalize), let family = family.flatMap(Family.init(rawValue:)) else { return nil }
        let name = (deployment ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        return Config(endpoint: url, family: family, deployment: name)
    }

    /// What is saved now, or nil when Foundry is not set up.
    static var current: Config? {
        config(endpoint: Preferences.azureEndpoint, family: Preferences.azureFamily,
               deployment: Preferences.azureDeployment, hasKey: APIKeys.hasKey(.azure))
    }

    /// A Claude deployment, when there is one: what Claude punctuation and spoken corrections call.
    static var claude: Config? {
        guard let config = current, config.family == .claude else { return nil }
        return config
    }

    /// Where a Claude Messages request from dictation goes (Claude punctuation, spoken corrections): the
    /// Foundry Claude deployment when there is one, else Anthropic with the user's key. `model` is the
    /// deployment's name on Foundry, nil for Anthropic (the caller's own choice stands). Nil with neither.
    static func claudeTarget() -> (url: URL, headers: [String: String], model: String?)? {
        if let config = claude, let key = APIKeys.key(for: .azure) {
            return (config.messagesURL, config.authHeaders(key), config.deployment)
        }
        if let c = OpenRouter.current, OpenRouter.usableForClaude(c.model), let key = APIKeys.key(for: .openRouter) {
            return (OpenRouter.messagesURL, OpenRouter.headers(key), c.model)
        }
        guard let key = APIKeys.key(for: .anthropic) else { return nil }
        return (URL(string: "https://api.anthropic.com/v1/messages")!, ["x-api-key": key, "anthropic-version": "2023-06-01"], nil)
    }

    /// Whether Claude can be called at all, by key, by Foundry or by an OpenRouter Claude model.
    static var claudeAvailable: Bool {
        claude != nil || OpenRouter.current.map { OpenRouter.usableForClaude($0.model) } == true || APIKeys.hasKey(.anthropic)
    }

    /// The closest built-in model for a deployment, which decides only the request options that differ by
    /// model (Haiku takes no effort setting). The deployment's own name is what is sent.
    static func standIn(for config: Config) -> NotesAIModel {
        let name = config.deployment.lowercased()
        switch config.family {
        case .claude:
            if name.contains("haiku") { return .claudeHaiku }
            if name.contains("opus") { return .claudeOpus }
            return .claudeSonnet
        case .openAI:
            if name.contains("astra") { return .gptAstra }
            if name.contains("sol") { return .gptSol }
            return .gptLuna
        }
    }

    /// A tiny real request (a few tokens, billed to the user's resource) that proves the endpoint, key and
    /// deployment work together, before they are saved. Calls `completion` on the main queue with nil on
    /// success, else a short message for Settings.
    static func test(_ config: Config, key: String, completion: @escaping (String?) -> Void) {
        var request = URLRequest(url: config.family == .claude ? config.messagesURL : config.responsesURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        for (name, value) in config.authHeaders(key) { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        let body: [String: Any] = config.family == .claude
            ? ["model": config.deployment, "max_tokens": 8, "messages": [["role": "user", "content": "Reply with OK."]]]
            : ["model": config.deployment, "input": "Reply with OK.", "max_output_tokens": 16, "store": false]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        CloudTranscriber.session.dataTask(with: request) { _, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            let message: String?
            if let error {
                message = (error as? URLError)?.code == .timedOut ? "Foundry did not answer in 30 seconds." : "Couldn't reach \(config.endpoint.host ?? "the endpoint"). Check the endpoint."
            } else {
                message = testMessage(status: code, deployment: config.deployment)
            }
            DispatchQueue.main.async { completion(message) }
        }.resume()
    }

    /// Plain words for a test's HTTP status. Pure, for the self-test.
    static func testMessage(status: Int, deployment: String) -> String? {
        switch status {
        case 200..<300: return nil
        case 401, 403: return "Foundry rejected this key. Copy Key 1 from the resource's Keys and Endpoint page."
        case 404: return "There is no deployment named \"\(deployment)\" at this endpoint, or it is a different kind of model."
        case 429: return "Foundry says this deployment is busy or out of quota. Try again in a minute."
        default: return "Foundry answered with error \(status)."
        }
    }
}
