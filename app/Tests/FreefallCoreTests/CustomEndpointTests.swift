import Foundation
import Testing
@testable import FreefallCore

@Suite struct CustomEndpointTests {
    @Test func isolatedSettings() throws {
        let a = try #require(CustomEndpoint(" https://example.org/v1/ ", api: .chat))
        let b = try #require(CustomEndpoint("http://localhost:8123/v1", api: .responses))
        #expect(a.base == "https://example.org/v1")
        #expect(a.account != b.account)
        #expect(a.account == CustomEndpoint(a.base, api: .responses)?.account)
        let spec = BrainLaunch.spec(provider: "Custom", model: "vision:1")
        #expect(spec == "openai-compatible:vision:1")
        let env = a.environment(spec: spec)
        #expect(env["FREEFALL_OPENAI_COMPATIBLE_BASE_URL"] == a.base)
        #expect(env["FREEFALL_OPENAI_BASE_URL"] == nil)
        #expect(env["OPENAI_API_KEY"] == nil)
        for bad in ["http://remote.test", "https://user:pw@example.org", "https://host/v1?key=x",
                    "https://host/v1/chat/completions", "https://host/v1#secret", ""] {
            #expect(CustomEndpoint(bad, api: .chat) == nil)
        }
        let recipients = Disclosure.recipients(provider: "Custom", liveProvider: nil, openAIKey: false,
                                                baseURL: { _ in a.base })
        #expect(recipients == ["the model server at example.org"])
        #expect(Disclosure.recipients(provider: "Custom", liveProvider: nil, openAIKey: false,
                                      baseURL: { _ in b.base }).isEmpty)
    }

    @Test func probes() throws {
        let a = try #require(CustomEndpoint("https://example.org/v1", api: .chat))
        let list = try a.request(model: nil, key: "")
        #expect(list.url?.path == "/v1/models")
        #expect(list.value(forHTTPHeaderField: "Authorization") == nil)
        let data = Data(#"{"data":[{"id":"b"},{"id":"a"},{"id":"b"}]}"#.utf8)
        let names = try a.result(data, listing: true)
        #expect(names == ["a", "b"])
        for api in CustomEndpoint.API.allCases {
            let endpoint = try #require(CustomEndpoint(a.base, api: api))
            let req = try endpoint.request(model: "vision", key: "test")
            #expect(req.url?.path == (api == .chat ? "/v1/chat/completions" : "/v1/responses"))
            #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer test")
            #expect(req.httpMethod == "POST")
        }
    }
}

extension CustomEndpointTests {
    @Test func lanHTTPRequiresExplicitApproval() throws {
        for host in ["10.0.0.2", "172.16.0.1", "172.31.255.254", "192.168.1.2"] {
            let base = "http://\(host):15722/v1"
            #expect(CustomEndpoint(base, api: .chat) == nil)
            let endpoint = try #require(CustomEndpoint(base, api: .chat, allowLANHTTP: true))
            #expect(endpoint.environment(spec: "openai-compatible:test")[CustomEndpoint.lanEnv] == base)
            let request = try endpoint.request(model: "vision", key: "")
            #expect(request.url?.absoluteString == base + "/chat/completions")
        }
        for host in ["example.org", "172.32.0.1", "169.254.1.1", "10.0.0.1.example.org", "user@10.0.0.2", "010.0.0.2"] {
            #expect(CustomEndpoint("http://\(host)/v1", api: .chat, allowLANHTTP: true) == nil)
        }
    }
}
