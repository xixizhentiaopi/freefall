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

    public static let lanEnv = "FREEFALL_APP_LAN_BASE_URL"
    public let usesLANHTTP: Bool

    // Only canonical RFC 1918 IPv4 literals qualify. Avoid DNS and alternate IP spellings.
    private static func privateIPv4(_ host: String) -> Bool {
        let octets = host.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
        guard octets.count == 4, octets.map({ String($0) }).joined(separator: ".") == host else { return false }
        return octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1]))
            || (octets[0] == 192 && octets[1] == 168)
    }

    public init?(_ input: String, api: API, allowLANHTTP: Bool = false) {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasSuffix("/") { value.removeLast() }
        guard let parts = URLComponents(string: value) else { return nil }
        let lan = parts.scheme?.lowercased() == "http" && Self.privateIPv4(parts.percentEncodedHost ?? "")
        guard KeyCheck.brainAllows(baseURL: value, allowCleartext: lan && allowLANHTTP),
              parts.query == nil, parts.fragment == nil, parts.port.map({ (1...65535).contains($0) }) ?? true,
              !value.contains("\\"), !value.contains(where: { $0.isWhitespace }),
              !["/chat/completions", "/responses", "/models"].contains(where: value.hasSuffix)
        else { return nil }
        usesLANHTTP = lan
        base = value
        self.api = api
    }

    public var account: String {
        "custom-" + SHA256.hash(data: Data(base.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public func environment(spec: String) -> [String: String] {
        var env = ["FREEFALL_OPENAI_COMPATIBLE_BASE_URL": base, "FREEFALL_PROVIDER": spec,
                   "FREEFALL_APP_CUSTOM_API": api == .responses ? "responses" : "chat"]
        if usesLANHTTP { env[Self.lanEnv] = base }
        return env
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
