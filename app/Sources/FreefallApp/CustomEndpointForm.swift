import FreefallClient
import FreefallCore
import SwiftUI

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct CustomEndpointForm: View {
    @Environment(\.onboardingStatic) private var isStatic
    @ObservedObject var state: AppState
    var changed: () -> Void = {}
    let applied: () -> Void
    @ViewState private var base = ""
    @ViewState private var api = CustomEndpoint.API.chat
    @ViewState private var model = ""
    @ViewState private var key = ""
    @ViewState private var models: [String] = []
    @ViewState private var busy = false
    @ViewState private var note = ""
    @ViewState private var appliedKey = false

    @ViewState private var approvedBase: String?
    private var endpoint: CustomEndpoint? { CustomEndpoint(base, api: api, allowLANHTTP: approvedBase == base) }
    private var id: String { model.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var token: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("OpenAI-compatible planner for the brain started by this app. Apply to send screenshots to this server.")
                .font(T.callout).foregroundStyle(P.ink2)
            Group {
                if isStatic {
                    OBFieldLook(text: "Base URL · https://gateway.example/v1", placeholder: true)
                } else {
                    TextField("Base URL", text: $base, prompt: Text("Base URL · https://gateway.example/v1"))
                        .onChange(of: base) { _, _ in key = ""; models = []; note = "" }
                }
            }
            .obControl("Base URL", hint: "Enter the server address including its API version")
            if CustomEndpoint(base, api: api, allowLANHTTP: true)?.usesLANHTTP == true {
                Toggle("Allow HTTP for this LAN address", isOn: Binding(
                    get: { approvedBase == base },
                    set: { approvedBase = $0 ? base : nil; changed() }
                )).toggleStyle(.checkbox)
                Text("Only use this on a trusted network. HTTP sends your key and screenshots without encryption.")
                    .font(T.callout).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
            } else if endpoint == nil {
                Text("Include https:// or http:// and the API version. HTTP requires localhost or a private IPv4 address.")
                    .font(T.callout).foregroundStyle(P.ink2)
            }
            Picker("API", selection: $api) {
                ForEach(CustomEndpoint.API.allCases, id: \.self) { Text($0.rawValue) }
            }
            if isStatic {
                OBFieldLook(text: "Custom API key (optional)", placeholder: true)
                OBFieldLook(text: "Vision model ID", placeholder: true)
            } else {
                SecureField("Custom API key", text: $key, prompt: Text(
                    endpoint.map { KeychainStore.has(account: $0.account) } == true
                        ? "Saved for this URL · type to replace" : "Custom API key (optional)"))
                HStack {
                    TextField("Model", text: $model, prompt: Text("Vision model ID"))
                    if !models.isEmpty {
                        Menu("Choose") {
                            ForEach(models, id: \.self) { name in Button(name) { model = name } }
                        }.fixedSize()
                    }
                }
            }
            HStack {
                Button("Fetch models") { run(listing: true) }
                Button("Test connection") { run(listing: false) }.disabled(id.isEmpty)
                Spacer()
                Button("Apply") { save() }.disabled(id.isEmpty)
                    .obControl("Apply custom model", hint: "Save this server, key and model for Freefall")
                if busy { ProgressView().controlSize(.small) }
            }.disabled(endpoint == nil)
            Text("Test sends a short text request that may incur a charge. No screenshot is sent during testing.")
                .font(T.callout).foregroundStyle(P.ink2)
            if !note.isEmpty { Text(note).font(T.callout) }
        }
        .textFieldStyle(.roundedBorder)
        .disabled(busy)
        .onAppear {
            let configured = state.brainBaseURL(vendor: CustomEndpoint.vendor) ?? ""
            base = state.customEndpoint?.base ?? CustomEndpoint(configured, api: .chat)?.base ?? ""
            approvedBase = state.customEndpoint?.usesLANHTTP == true ? base : nil
            api = state.customEndpoint?.api ?? .chat
            model = state.provider == CustomEndpoint.name ? state.model : state.defaults.string(forKey: "customModel") ?? ""
        }
        .onChange(of: [base, api.rawValue, model, key]) { _, _ in
            if endpoint != state.customEndpoint || id != state.model || !token.isEmpty { changed() }
        }
        .onChange(of: model) { _, _ in note = "" }
        .onChange(of: key) { _, _ in
            if !appliedKey { note = "" }
            appliedKey = false
        }
        .onChange(of: api) { _, _ in note = "" }
    }

    private func save() {
        guard let endpoint, !id.isEmpty else { return }
        if !token.isEmpty && !KeychainStore.save(token, account: endpoint.account) {
            note = "Could not save the key to Keychain."
            return
        }
        state.applyCustom(endpoint, model: id)
        appliedKey = !key.isEmpty
        key = ""
        applied()
        note = "Applied to the app’s own brain."
    }

    private func run(listing: Bool) {
        guard let endpoint else { return }
        let selected = listing ? nil : id
        let credential = token.isEmpty ? KeychainStore.read(account: endpoint.account) ?? "" : token
        busy = true
        note = ""
        Task { @MainActor in
            defer { busy = false }
            let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            do {
                let request = try endpoint.request(model: selected, key: credential)
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                if listing && http.statusCode == 404 {
                    note = "This server has no model list. Enter the model ID and use Test connection."
                    return
                }
                guard (200...299).contains(http.statusCode) else {
                    note = "HTTP \(http.statusCode)." + (listing ? " You can enter a model ID manually." : " Check the URL, API, key and model.")
                    return
                }
                let names = try endpoint.result(data, listing: listing)
                if listing { models = names }
                note = listing ? "Found \(names.count) models. Choose one with vision support." : "Text request succeeded."
            } catch {
                note = listing ? "Could not load models. Enter a model ID manually." : "Check the connection, Base URL and API format."
            }
        }
    }
}
