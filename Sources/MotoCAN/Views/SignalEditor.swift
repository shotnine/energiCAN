import SwiftUI

struct SignalEditor: View {
    @AppStorage("useFahrenheit") private var useFahrenheit = false
    @EnvironmentObject var signals: SignalStore
    @EnvironmentObject var frames: FrameStore
    @Environment(\.dismiss) private var dismiss
    @State private var def: SignalDef

    init(initial: SignalDef, sample: [UInt8]? = nil) {
        _def = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $def.name)
                    Picker("Role", selection: $def.role) {
                        ForEach(SignalRole.allCases) { Text($0.label).tag($0) }
                    }
                    .onChange(of: def.role) { _, r in
                        if def.unit.isEmpty { def.unit = r.defaultUnit }
                    }
                }
                Section("Location in frame") {
                    TextField("CAN ID (hex)", text: $def.canID)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .font(.body.monospaced())
                    Stepper("Start byte: \(def.startByte)", value: $def.startByte, in: 0...7)
                    Stepper("Length: \(def.length) byte\(def.length == 1 ? "" : "s")", value: $def.length, in: 1...4)
                    Toggle("Big-endian (Motorola)", isOn: $def.bigEndian)
                    Toggle("Signed", isOn: $def.signed)
                }
                Section {
                    Stepper("Shift right: \(def.bitShift) bits", value: $def.bitShift, in: 0...31)
                    Stepper(def.bitLength == 0 ? "Bit length: all" : "Bit length: \(def.bitLength)",
                            value: $def.bitLength, in: 0...32)
                } header: {
                    Text("Bit field (advanced)")
                } footer: {
                    Text("For values that don't fill whole bytes: the bytes are combined, shifted right, then masked to the bit length.")
                }
                Section {
                    numberField("Scale", value: $def.scale)
                    numberField("Offset", value: $def.offset)
                    TextField("Unit", text: $def.unit)
                    Stepper("Decimals: \(def.decimals)", value: $def.decimals, in: 0...4)
                } header: {
                    Text("Conversion")
                } footer: {
                    Text("value = raw × scale + offset. Example: a 16-bit voltage in 0.1 V steps uses scale 0.1.")
                }
                Section("Live preview") {
                    if let data = liveData {
                        LabeledContent("Frame", value: data.hexString).font(.callout.monospaced())
                        LabeledContent("Value", value: def.decode(data).map { def.displayString($0, fahrenheit: useFahrenheit, miles: UserDefaults.standard.bool(forKey: "useMiles")) } ?? "out of range")
                    } else {
                        Text("No frames for this ID yet. Start the sniffer to preview.").foregroundStyle(.secondary)
                    }
                }
                Section {
                    Toggle("Verified against the bike's display", isOn: $def.verified)
                    TextField("Notes", text: $def.notes, axis: .vertical)
                }
                if signals.signals.contains(where: { $0.id == def.id }) {
                    Section {
                        Button("Delete signal", role: .destructive) {
                            signals.signals.removeAll { $0.id == def.id }
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(signals.signals.contains(where: { $0.id == def.id }) ? "Edit signal" : "New signal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        def.canID = def.canID.trimmingCharacters(in: .whitespaces).uppercased()
                        signals.upsert(def)
                        dismiss()
                    }
                    .disabled(def.numericID == nil || def.name.isEmpty)
                }
            }
        }
    }

    private var liveData: [UInt8]? {
        guard let id = def.numericID else { return nil }
        return frames.entries.first { $0.id == id }?.data
    }

    private func numberField(_ title: String, value: Binding<Double>) -> some View {
        LabeledContent(title) {
            TextField(title, value: value, format: .number)
                .keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.trailing)
        }
    }
}
