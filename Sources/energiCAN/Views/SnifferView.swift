import SwiftUI

struct SnifferView: View {
    /// Pushed from Settings rather than shown as its own tab.
    var embedded = false
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var transport: BLETransport
    @EnvironmentObject var elm: ELM327
    @EnvironmentObject var frames: FrameStore
    @EnvironmentObject var recorder: Recorder
    @State private var error: String?
    @State private var showFilter = false

    var body: some View {
        NavRoot(embedded: embedded) {
            List {
                Section {
                    controls
                    stats
                    if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
                }
                Section {
                    ForEach(frames.entries) { e in
                        NavigationLink(value: e.id) {
                            FrameRow(entry: e)
                        }
                    }
                } header: {
                    Text("\(frames.entries.count) IDs")
                } footer: {
                    if frames.entries.isEmpty {
                        Text("Start monitoring with the ignition on. If you get BUFFER FULL, narrow the filter (for example ID 200, mask 7F0).")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Sniffer")
            .navigationDestination(for: UInt32.self) { id in
                FrameDetailView(canID: id)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { frames.clear() } label: { Image(systemName: "trash") }
                }
                ToolbarItem(placement: .topBarTrailing) { ConnectionButton() }
            }
            .sheet(isPresented: $showFilter) { FilterSheet() }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button {
                    Task {
                        if elm.isMonitoring {
                            await model.stopStreaming()
                        } else {
                            do { try await model.startSniffing(); error = nil }
                            catch { self.error = error.localizedDescription }
                        }
                    }
                } label: {
                    Label(elm.isMonitoring ? "Stop" : "Monitor",
                          systemImage: elm.isMonitoring ? "stop.fill" : "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(elm.isMonitoring ? .red : .green)
                .disabled(!transport.isReady || elm.mode == .busy)

                Button {
                    showFilter = true
                } label: {
                    Label(filterLabel, systemImage: "line.3.horizontal.decrease.circle")
                }
                .buttonStyle(.bordered)

                Spacer()

                Button {
                    recorder.isRecording ? recorder.stop() : recorder.start()
                } label: {
                    Image(systemName: recorder.isRecording ? "record.circle.fill" : "record.circle")
                        .font(.title2)
                        .foregroundStyle(recorder.isRecording ? Color.red : Color.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(recorder.isRecording ? "Stop recording" : "Record")
            }
            if !recorder.isRecording, let file = recorder.currentFile {
                HStack {
                    ShareLink(item: file) { Label("Share recording", systemImage: "square.and.arrow.up") }
                        .buttonStyle(.bordered)
                    NavigationLink { LogsView() } label: { Label("All recordings", systemImage: "doc.text") }
                        .buttonStyle(.bordered)
                }
                .font(.footnote)
                Text("Saved as \(file.lastPathComponent). Also in the Files app under energiCAN → Logs.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var stats: some View {
        HStack {
            Text(String(format: "%.0f frames/s", frames.framesPerSecond))
            Spacer()
            if elm.overflowCount > 0 {
                Text("\(elm.overflowCount)× BUFFER FULL").foregroundStyle(.orange)
            }
            if recorder.isRecording {
                Text("● \(recorder.framesWritten)").foregroundStyle(.red)
            }
        }
        .font(.footnote.monospacedDigit())
        .foregroundStyle(.secondary)
    }

    private var filterLabel: String {
        let f = model.sniffFilter
        if f.isEmpty { return "All IDs" }
        return f.mask.isEmpty ? "ID \(f.id)" : "\(f.id)/\(f.mask)"
    }
}

private struct FrameRow: View {
    let entry: FrameStore.Entry

    var body: some View {
        let now = Date().timeIntervalSince1970
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.idHex).font(.body.monospaced().bold())
                Text(String(format: "%.0f Hz", entry.rate))
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            .frame(width: entry.extended ? 92 : 52, alignment: .leading)
            HStack(spacing: 4) {
                ForEach(Array(entry.data.enumerated()), id: \.offset) { i, b in
                    let age = i < entry.changedAt.count ? now - entry.changedAt[i] : 99
                    Text(String(format: "%02X", b))
                        .font(.callout.monospaced())
                        .padding(.horizontal, 2)
                        .background(age < 1 ? Color.green.opacity(0.35 * (1 - age)) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 3))
                }
            }
        }
    }
}

private struct FilterSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var id = ""
    @State private var mask = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("ID (hex), empty for all", text: $id)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .font(.body.monospaced())
                    TextField("Mask (hex), optional", text: $mask)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .font(.body.monospaced())
                } footer: {
                    Text("Only the ID → one exact ID (ATCRA). ID + mask → every ID where the masked bits match (ATCF/ATCM). Example: 200 with mask 700 passes 200–2FF. The bike sends about 1300 frames/s, which is more than BLE carries, so filter to a range.")
                }
                Section("Presets") {
                    Button("All IDs") { id = ""; mask = "" }
                    Button("0x200 only") { id = "200"; mask = "" }
                    Button("0x100–0x1FF") { id = "100"; mask = "700" }
                    Button("0x200–0x2FF") { id = "200"; mask = "700" }
                    Button("0x300–0x3FF") { id = "300"; mask = "700" }
                    Button("0x400–0x7FF") { id = "400"; mask = "400" }
                }
            }
            .navigationTitle("Receive filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        model.sniffFilter = CANFilter(id: id.uppercased(), mask: mask.uppercased())
                        dismiss()
                        if model.elm.isMonitoring {
                            Task { try? await model.startSniffing() }
                        }
                    }
                }
            }
            .onAppear { id = model.sniffFilter.id; mask = model.sniffFilter.mask }
        }
    }
}

/// Shows one ID's bytes interpreted several ways, to help spot signals.
struct FrameDetailView: View {
    @AppStorage("useFahrenheit") private var useFahrenheit = false
    @EnvironmentObject var frames: FrameStore
    @EnvironmentObject var signals: SignalStore
    let canID: UInt32
    @State private var draft: SignalDef?

    var body: some View {
        let entry = frames.entries.first { $0.id == canID }
        List {
            if let e = entry {
                Section("Latest") {
                    LabeledContent("Data", value: e.data.hexString).font(.body.monospaced())
                    LabeledContent("Count", value: "\(e.count)")
                    LabeledContent("Rate", value: String(format: "%.1f Hz", e.rate))
                }
                Section("Bytes") {
                    ForEach(Array(e.data.enumerated()), id: \.offset) { i, b in
                        HStack {
                            Text("[\(i)]").foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
                            Text(String(format: "%02X", b)).bold().frame(width: 30)
                            Text("\(b)").frame(width: 40, alignment: .trailing)
                            Text(String(b, radix: 2).leftPad(8)).foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                draft = SignalDef(name: "\(e.idHex) byte \(i)", canID: e.idHex, startByte: i, length: 1)
                            } label: { Image(systemName: "plus.circle") }
                            .buttonStyle(.borderless)
                        }
                        .font(.callout.monospaced())
                    }
                }
                Section("16-bit pairs (big-endian / little-endian)") {
                    ForEach(0..<max(0, e.data.count - 1), id: \.self) { i in
                        let be = Int(e.data[i]) << 8 | Int(e.data[i + 1])
                        let le = Int(e.data[i + 1]) << 8 | Int(e.data[i])
                        HStack {
                            Text("[\(i)–\(i + 1)]").foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                            Text("\(be)").frame(maxWidth: .infinity, alignment: .trailing)
                            Text("\(le)").frame(maxWidth: .infinity, alignment: .trailing).foregroundStyle(.secondary)
                            Button {
                                draft = SignalDef(name: "\(e.idHex) [\(i)-\(i + 1)]", canID: e.idHex, startByte: i, length: 2)
                            } label: { Image(systemName: "plus.circle") }
                            .buttonStyle(.borderless)
                        }
                        .font(.callout.monospaced())
                    }
                }
                let existing = signals.signals.filter { $0.numericID == canID }
                if !existing.isEmpty {
                    Section("Signals on this ID") {
                        ForEach(existing) { def in
                            Button {
                                draft = def
                            } label: {
                                HStack {
                                    Text(def.name)
                                    Spacer()
                                    Text(signals.readings[def.id].map { def.displayString($0.value, fahrenheit: useFahrenheit, miles: UserDefaults.standard.bool(forKey: "useMiles")) } ?? "–")
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            } else {
                Text("No frames for this ID yet.")
            }
        }
        .navigationTitle(entry?.idHex ?? String(format: "%03X", canID))
        .sheet(item: $draft) { def in
            SignalEditor(initial: def, sample: entry?.data)
        }
    }
}

extension String {
    func leftPad(_ n: Int) -> String {
        count >= n ? self : String(repeating: "0", count: n - count) + self
    }
}
