import SwiftUI

/// Settings → ABRP live data: token, options and what was last sent.
struct ABRPView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var abrp: ABRPUploader
    @AppStorage("abrp.enabled") private var enabled = false
    @AppStorage("abrp.token") private var token = ""
    @AppStorage("abrp.apiKey") private var apiKey = ""
    @AppStorage("abrp.gps") private var sendGPS = true
    @AppStorage("abrp.carModel") private var carModel = ""
    @State private var showPreview = false

    var body: some View {
        Form {
            Section {
                Toggle("Send live data to ABRP", isOn: $enabled)
                SecureField("ABRP token", text: $token)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !token.isEmpty {
                    Button("Paste over token") { if let s = UIPasteboard.general.string { token = s.trimmingCharacters(in: .whitespacesAndNewlines) } }
                } else {
                    Button("Paste token") { if let s = UIPasteboard.general.string { token = s.trimmingCharacters(in: .whitespacesAndNewlines) } }
                }
            } header: {
                Text("1. Your ABRP token")
            } footer: {
                Text("In ABRP open your vehicle's settings, choose Live data → Generic (\"Link Generic\"), and copy the token it shows. Paste it here. While energiCAN is connected to the bike it sends the charge level, power, speed, charging state, pack voltage/current, battery temperature, odometer and range to ABRP every 5 seconds. Demo data is never sent.")
            }

            Section {
                SecureField("ABRP API key", text: $apiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button(apiKey.isEmpty ? "Paste API key" : "Paste over API key") {
                    if let s = UIPasteboard.general.string { apiKey = s.trimmingCharacters(in: .whitespacesAndNewlines) }
                }
                Link("Get a free API key", destination: URL(string: "https://abetterrouteplanner.com/home/app/api-keys/telemetry")!)
            } header: {
                Text("2. Your API key")
            } footer: {
                Text(ABRPUploader.builtInAPIKey.isEmpty
                     ? "ABRP also needs a telemetry API key. Log in on the ABRP website, open API keys → Telemetry, create a key and paste it here. It's free."
                     : "Optional: leave empty to use energiCAN's own key.")
            }

            Section {
                Toggle("Include phone location", isOn: $sendGPS)
                TextField("ABRP car model code (optional)", text: $carModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } footer: {
                Text("Location uses the phone's GPS while the app is in use. The ABRP app adds its own location when it's open, so you can leave this off. The car model code is only needed if ABRP doesn't already know which bike the token belongs to.")
            }

            Section {
                LabeledContent("Status", value: statusText)
                if let sent = abrp.lastSent {
                    LabeledContent("Last sent", value: sent.formatted(date: .omitted, time: .standard))
                    LabeledContent("Points this session", value: "\(abrp.sentCount)")
                }
                if let err = abrp.lastError {
                    Text(err).font(.footnote).foregroundStyle(.red)
                }
                Button("Send one point now") { abrp.sendNow(model: model) }
                    .disabled(token.isEmpty || effectiveKeyMissing)
                Button("Show what would be sent") { showPreview = true }
            } header: {
                Text("Status")
            } footer: {
                Text("ABRP processes live data about a minute after it arrives.")
            }

        }
        .navigationTitle("ABRP live data")
        .alert("Telemetry", isPresented: $showPreview) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(previewText)
        }
    }

    private var effectiveKeyMissing: Bool {
        apiKey.trimmingCharacters(in: .whitespaces).isEmpty && ABRPUploader.builtInAPIKey.isEmpty
    }

    private var statusText: String {
        if !enabled { return "Off" }
        if token.isEmpty { return "Needs token" }
        if effectiveKeyMissing { return "Needs API key" }
        if model.demo != nil { return "Paused (demo)" }
        if let s = abrp.lastStatus { return s == "ok" ? "Sending" : s }
        return "Waiting for the bike"
    }

    private var previewText: String {
        guard let t = ABRPUploader.telemetry(model: model, includeLocation: sendGPS, carModel: carModel),
              let d = try? JSONSerialization.data(withJSONObject: t, options: [.sortedKeys, .prettyPrinted]),
              let s = String(data: d, encoding: .utf8) else {
            return "No charge level from the bike yet, so nothing would be sent."
        }
        return s
    }
}
