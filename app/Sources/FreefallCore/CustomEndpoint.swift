import CryptoKit
import Foundation

/// A planner selected explicitly in Settings. Credentials belong to one exact base URL.
public struct CustomEndpoint: Equatable, Sendable {
    public enum API: String, CaseIterable, Sendable {
        case chat = "Chat Completions"
        case responses = "Responses"
    }

    public static let name = "Custom"
    public static let vendor = "openai-compatible"
    public static let keyName = "FREEFALL_CUSTOM_API_KEY"
    public let base: String
    public let api: API

    public init?(_ input: String, api: API) {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasSuffix("/") { value.removeLast() }
        guard KeyCheck.brainAllows(baseURL: value), let parts = URLComponents(string: value),
              parts.query == nil, parts.fragment == nil, parts.port.map({ (1...65535).contains($0) }) ?? true,
              !value.contains("\\"), !value.contains(where: { $0.isWhitespace }),
              !["/chat/completions", "/responses", "/models"].contains(where: value.hasSuffix)
        else { return nil }
        base = value
        self.api = api
    }

    public var account: String {
        "custom-" + SHA256.hash(data: Data(base.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public func environment(spec: String) -> [String: String] {
        ["FREEFALL_OPENAI_COMPATIBLE_BASE_URL": base, "FREEFALL_PROVIDER": spec,
         "FREEFALL_APP_CUSTOM_API": api == .responses ? "responses" : "chat"]
    }

    public func request(model: String?, key: String) throws -> URLRequest {
        let path = model == nil ? "/models" : (api == .responses ? "/responses" : "/chat/completions")
        guard let url = URL(string: base + path) else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 20)
        if !key.isEmpty { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        if let model {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            var body: [String: Any] = ["model": model, "stream": false]
            let prompt = "Reply OK"
            if api == .responses {
                body["input"] = prompt
                body["store"] = false
                body["max_output_tokens"] = 16
            } else {
                body["messages"] = [["role": "user", "content": prompt]]
                body["max_tokens"] = 16
            }
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    public func result(_ data: Data, listing: Bool) throws -> [String] {
        struct Reply: Decodable {
            struct Model: Decodable { let id: String }
            struct Item: Decodable {}
            let data: [Model]?
            let choices: [Item]?
            let output: [Item]?
        }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        if listing, let models = reply.data {
            return Set(models.map(\.id).filter { !$0.isEmpty }).sorted()
        }
        guard !listing, (api == .responses ? reply.output : reply.choices) != nil
        else { throw URLError(.cannotParseResponse) }
        return []
    }
}
