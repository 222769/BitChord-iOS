import SwiftUI

/// Enter a Home Assistant server and long-lived token, and switch now-playing publishing on. The
/// token is held in the Keychain by ``HomeAssistantSettings``; this sheet only edits it.
struct HomeAssistantSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var store = HomeAssistantSettings.shared
    @State private var testing = false
    @State private var testResult: Bool?
    @State private var speakers: [HAMediaPlayer] = []
    @State private var loadingSpeakers = false
    @State private var loadedSpeakers = false

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            Form {
                Section {
                    Toggle("Home Assistant integration", isOn: $store.enabled)
                } footer: {
                    Text("Sends the current track to Home Assistant as \(HomeAssistantClient.entityID), and — with the companion \u{201C}Waveon\u{201D} integration (HACS) — lets Home Assistant control playback and send tracks to your Music Assistant speakers.")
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
                                // Static label, not a spinner — this app avoids looping motion.
                                Text("Testing\u{2026}").foregroundStyle(.secondary)
                            } else if let testResult {
                                Image(systemName: testResult ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(testResult ? Color.green : Color.red)
                            }
                        }
                    }
                    .disabled(testing || store.baseURL.isEmpty || store.token.isEmpty)
                }

                Section {
                    Button(action: importSpeakers) {
                        HStack {
                            Text("Import speakers")
                            Spacer()
                            if loadingSpeakers {
                                // Static label, not a spinner — this app avoids looping motion.
                                Text("Finding\u{2026}").foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(loadingSpeakers || store.baseURL.isEmpty || store.token.isEmpty)
                    if loadedSpeakers {
                        if speakers.isEmpty {
                            Text("No Music Assistant speakers found").foregroundStyle(.secondary)
                        } else {
                            ForEach(speakers) { speaker in
                                Label(speaker.name, systemImage: "hifispeaker.2")
                            }
                        }
                    }
                } header: {
                    Text("Music Assistant speakers")
                } footer: {
                    Text("The players Waveon can send music to from the Audio output screen. Amazon Echo / Alexa devices aren't listed — Music Assistant can't stream to them.")
                }
            }
            .navigationTitle("Home Assistant [BETA]")
            .navigationBarTitleDisplayMode(.inline)
            // If a server is already set up, show its speakers as soon as the sheet opens.
            .onAppear { importSpeakers() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        // Pick up the new server/token/on-off for the live control link right away.
                        AppModel.current?.haControl.reconnect()
                        dismiss()
                    }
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
            // Once we know it's reachable, pull the Music Assistant speakers so the user sees them.
            if ok { importSpeakers() }
        }
    }

    /// Fetches the Music Assistant players from the configured server and lists them, so the user can
    /// see which speakers Waveon will be able to play to.
    private func importSpeakers() {
        let client = HomeAssistantClient(baseURL: store.baseURL, token: store.token)
        guard client.isConfigured else { return }
        loadingSpeakers = true
        Task {
            let found = await client.mediaPlayers()
            speakers = found
            loadingSpeakers = false
            loadedSpeakers = true
        }
    }
}
