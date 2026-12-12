import SwiftUI

struct DiagnosticsView: View {
    /// Pushed from Settings rather than shown as its own tab.
    var embedded = false
    @EnvironmentObject var transport: BLETransport
    @EnvironmentObject var elm: ELM327
    @EnvironmentObject var diag: Diagnostics

    var body: some View {
        NavRoot(embedded: embedded) {
            List {
                Section {
                    Button {
                        Task { await diag.runDongleCheck() }
                    } label: {
                        Label("Test dongle", systemImage: "checklist")
                    }
                    .disabled(!transport.isReady || diag.running)
                    ForEach(diag.checks) { c in
                        HStack(alignment: .top) {
                            Image(systemName: c.passed == true ? "checkmark.circle.fill" :
                                    c.passed == false ? "xmark.circle.fill" : "exclamationmark.circle.fill")
                                .foregroundStyle(c.passed == true ? Color.green : c.passed == false ? Color.red : Color.yellow)
                            VStack(alignment: .leading) {
                                Text(c.name)
                                Text(c.detail).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Dongle check")
                } footer: {
                    Text("Checks the firmware version, CAN extended addressing (ATCEA) support, and whether the dongle keeps up with 0x200 traffic. Turn the ignition on first.")
                }

                Section {
                    LabeledContent("Request header") {
                        TextField("7DF", text: $diag.requestHeader)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.characters).autocorrectionDisabled()
                            .font(.body.monospaced())
                    }
                    LabeledContent("Extended address") {
                        TextField("none", text: $diag.extendedAddress)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.characters).autocorrectionDisabled()
                            .font(.body.monospaced())
                    }
                    HStack {
                        Button("Read OBD-II codes") { Task { await diag.readOBDCodes() } }
                        Spacer()
                        Button("Read UDS codes") { Task { await diag.readUDSCodes() } }
                    }
                    .buttonStyle(.bordered)
                    .disabled(!transport.isReady || diag.running)

                    if diag.running { ProgressView() }
                    if let m = diag.message {
                        Text(m).font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(diag.dtcs) { d in
                        if d.source == "OBD 03" {
                            FaultCodeRow(code: d.code)
                        } else {
                            VStack(alignment: .leading) {
                                Text(d.code).font(.body.monospaced().bold())
                                Text("\(d.status) · \(d.source)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    NavigationLink { FaultCodesView() } label: { Label("Look up a fault code", systemImage: "magnifyingglass") }
                } header: {
                    Text("Fault codes (experimental)")
                } footer: {
                    Text("Read-only. Stored codes are history: a healthy bike can list dozens, so a code here doesn't mean something is wrong now. Read OBD-II codes uses header 7DF and no extended address. UDS codes are shown raw.")
                }

                Section("Terminal") {
                    NavigationLink("ELM327 terminal") { TerminalView() }
                }
            }
            .navigationTitle("Diagnostics")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { ConnectionButton() } }
        }
    }
}

struct TerminalView: View {
    @EnvironmentObject var elm: ELM327
    @EnvironmentObject var transport: BLETransport
    @State private var input = ""

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(elm.terminal.enumerated()), id: \.offset) { i, line in
                            Text(line)
                                .font(.caption.monospaced())
                                .foregroundStyle(line.hasPrefix(">") ? Color.green : line.hasPrefix("!") ? Color.orange : Color.primary)
                                .textSelection(.enabled)
                                .id(i)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: elm.terminal.count) { _, n in
                    proxy.scrollTo(n - 1, anchor: .bottom)
                }
            }
            Divider()
            HStack {
                TextField("AT command", text: $input)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
                    .onSubmit(send)
                Button("Send", action: send)
                    .disabled(input.isEmpty || !transport.isReady)
            }
            .padding()
        }
        .navigationTitle("Terminal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ForEach(["ATI", "AT@1", "ATRV", "ATDP", "ATCEA F1", "ATCEA", "ATCS"], id: \.self) { cmd in
                        Button(cmd) { input = cmd; send() }
                    }
                    Divider()
                    Button("Clear", role: .destructive) { elm.clearTerminal() }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
    }

    private func send() {
        let cmd = input.trimmingCharacters(in: .whitespaces)
        guard !cmd.isEmpty else { return }
        input = ""
        Task { await elm.sendRaw(cmd) }
    }
}
