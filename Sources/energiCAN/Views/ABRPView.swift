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
    @AppStorage("abrp.adjustedSOC") private var adjustedSOC = false
    @AppStorage("abrp.button") private var showButton = true
    @AppStorage("abrp.openOnConnect") private var openOnConnect = false
    @AppStorage("abrp.sendDemo") private var sendDemo = false
    @AppStorage(SignalStore.socOffsetKey) private var socOffset = 0
    @State private var showPreview = false

    var body: some View {
        Form {
            Section {
                Toggle("Send live data to ABRP", isOn: $enabled)
                LockedSecret(title: "ABRP token", value: $token)
            } header: {
                Text("1. Your ABRP token")
            } footer: {
                Text("In ABRP open your vehicle's settings, choose Live data → Generic (\"Link Generic\"), and copy the token it shows. Paste it here. While energiCAN is connected to the bike it sends the charge level, power, speed, charging state, pack voltage/current, battery temperature, odometer and range to ABRP every 5 seconds. Demo data isn't sent unless you turn on Send demo data too.")
            }

            Section {
                LockedSecret(title: "ABRP API key", value: $apiKey)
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
                Toggle("Send demo data too", isOn: $sendDemo)
                Toggle("Send SOC with offset (\(socOffset > 0 ? "+" : "")\(socOffset) %)", isOn: $adjustedSOC)
                TextField("ABRP car model code (optional)", text: $carModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } footer: {
                Text("Location uses the phone's GPS while the app is in use. The ABRP app adds its own location when it's open, so you can leave this off. Send demo data too sends a running demo's made-up numbers to ABRP as if they came from the bike: they replace its real charge level there until the bike sends again. Use it only to try ABRP out. The car model code is only needed if ABRP doesn't already know which bike the token belongs to. SOC with offset sends the state of charge with the Battery % offset from Settings (closer to the dash) instead of the battery's own value; energy left follows it.")
            }

            Section {
                Toggle("ABRP button on the dashboard", isOn: $showButton)
                Toggle("Open ABRP when connected", isOn: $openOnConnect)
                Button("Open ABRP now") { ABRPUploader.openApp() }
            } header: {
                Text("ABRP app")
            } footer: {
                Text("The button sits at the top left of the dashboard once live data is set up. Open ABRP when connected switches to ABRP once per connection, a few seconds after the bike goes live, but not while it's plugged in. energiCAN keeps sending in the background while ABRP is on screen.")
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
        if model.demo != nil, !sendDemo { return "Paused (demo)" }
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

/// A saved secret shown locked (masked, read-only) so it isn't changed by accident.
/// Edit unlocks it; Save asks before replacing a saved value with a different one.
private struct LockedSecret: View {
    let title: String
    @Binding var value: String
    @State private var editing = false
    @State private var draft = ""
    @State private var confirm = false

    var body: some View {
        if value.isEmpty || editing {
            SecureField(title, text: $draft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button(draft.isEmpty ? "Paste" : "Paste over") {
                if let s = UIPasteboard.general.string { draft = s.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
            HStack {
                Button("Save") { save() }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .buttonStyle(.borderless)
                if !value.isEmpty {
                    Spacer()
                    Button("Cancel", role: .cancel) { editing = false; draft = "" }
                        .buttonStyle(.borderless)
                }
            }
            .alert("Change the \(title)?", isPresented: $confirm) {
                Button("Cancel", role: .cancel) {}
                Button("Change", role: .destructive) { commit() }
            } message: {
                Text("The saved \(title) will be replaced. ABRP live data will use the new one from now on.")
            }
        } else {
            HStack {
                Label {
                    LabeledContent(title, value: Self.masked(value))
                } icon: {
                    Image(systemName: "lock.fill").foregroundStyle(.secondary)
                }
                Button("Edit") { draft = value; editing = true }
                    .buttonStyle(.borderless)
                    .padding(.leading, 8)
            }
        }
    }

    private func save() {
        let new = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty || new == value { commit() } else { confirm = true }
    }

    private func commit() {
        value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = ""
        editing = false
    }

    /// Dots and the last 4 characters, so you can tell which one is saved.
    static func masked(_ s: String) -> String {
        s.count <= 4 ? String(repeating: "•", count: s.count) : "••••" + s.suffix(4)
    }
}
