import SwiftUI

/// Enter a Home Assistant server and long-lived token, and switch now-playing publishing on. The
/// token is held in the Keychain by ``HomeAssistantSettings``; this sheet only edits it.
struct HomeAssistantSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var store = HomeAssistantSettings.shared
    @State private var testing = false
    @State private var testResult: Bool?

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            Form {
                Section {
                    Toggle("Publish now playing", isOn: $store.enabled)
                } footer: {
                    Text("Sends the current track to Home Assistant as \(HomeAssistantClient.entityID), with the artist, album, artwork and play state as attributes.")
                }

                Section {
                    TextField("http://homeassistant.local:8123", text: $store.baseURL)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    SecureField("Long-lived access token", text: $store.token)
                        .textContentType(.password)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } header: {
                    Text("Server")
                } footer: {
                    Text("Create a token in Home Assistant under your profile → Security → Long-lived access tokens.")
                }

                Section {
                    Button(action: runTest) {
                        HStack {
                            Text("Test connection")
                            Spacer()
                            if testing {
                                ProgressView()
                            } else if let testResult {
                                Image(systemName: testResult ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(testResult ? Color.green : Color.red)
                            }
                        }
                    }
                    .disabled(testing || store.baseURL.isEmpty || store.token.isEmpty)
                }
            }
            .navigationTitle("Home Assistant")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func runTest() {
        testing = true
        testResult = nil
        let client = HomeAssistantClient(baseURL: store.baseURL, token: store.token)
        Task {
            let ok = await client.testConnection()
            testing = false
            testResult = ok
        }
    }
}
