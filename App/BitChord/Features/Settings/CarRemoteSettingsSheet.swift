import SwiftUI
import UIKit

/// Turn the car web remote on/off and see the address to type into a browser. The server itself is
/// ``CarRemoteServer``; this sheet only flips the setting and shows the phone's address.
struct CarRemoteSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var store = CarRemoteSettings.shared
    @State private var ipAddress: String?

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            Form {
                Section {
                    Toggle("Web remote", isOn: $store.enabled)
                } footer: {
                    Text("Hosts a web page on your Wi-Fi so a browser \u{2014} like a car's screen \u{2014} can see and control what's playing. No app is needed on the other device. Anyone on the same Wi-Fi can control playback (there's no password), and it only works while Waveon is open or playing.")
                }

                if store.enabled {
                    Section {
                        if let address {
                            LabeledContent("Address") {
                                Text(address)
                                    .textSelection(.enabled)
                                    .foregroundStyle(.tint)
                            }
                            Button {
                                UIPasteboard.general.string = address
                            } label: {
                                Label("Copy address", systemImage: "doc.on.doc")
                            }
                        } else {
                            Text("Join a Wi-Fi network to get an address.")
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("Open in a browser")
                    } footer: {
                        Text("On a phone, tablet, or car screen on the same Wi-Fi, type this into any web browser.")
                    }

                    Section {
                        TextField("Port", value: $store.port, format: .number.grouping(.never))
                            .keyboardType(.numberPad)
                    } header: {
                        Text("Port")
                    } footer: {
                        Text("Change this only if the port clashes with something else (1024\u{2013}65535).")
                    }
                }
            }
            .navigationTitle("Car web remote")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { ipAddress = CarRemoteServer.localIPv4() }
            .onChange(of: store.enabled) { applyServer() }
            .onChange(of: store.port) { applyServer() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        applyServer()
                        dismiss()
                    }
                }
            }
        }
    }

    private var address: String? {
        guard let ipAddress else { return nil }
        return "http://\(ipAddress):\(validPort)"
    }

    private var validPort: Int {
        (1024...65535).contains(store.port) ? store.port : 8787
    }

    private func applyServer() {
        CarRemoteServer.shared.apply(enabled: store.enabled, port: UInt16(validPort))
    }
}
