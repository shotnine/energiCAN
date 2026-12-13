import SwiftUI
import UniformTypeIdentifiers

/// The spreadsheet as a file, written only when the rider actually shares it.
private struct ServiceCSV: Transferable {
    let text: String
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { item in
            let url = FileManager.default.temporaryDirectory
                .appending(path: "energiCAN service history \(ServiceLog.day(Date())).csv")
            try item.text.write(to: url, atomically: true, encoding: .utf8)
            return SentTransferredFile(url)
        }
    }
}

/// Settings → Service history: what was done to the bike, and when. Shareable as text or a spreadsheet.
struct ServiceHistoryView: View {
    @ObservedObject private var log = ServiceLog.shared
    @AppStorage("useMiles") private var useMiles = false
    @AppStorage(BikeProfile.modelKey) private var bikeModel = ""
    @AppStorage(BikeProfile.yearKey) private var bikeYear = 0
    @AppStorage(BikeProfile.vinKey) private var savedVIN = ""
    @AppStorage("service.shareVIN") private var shareVIN = false
    @State private var editing: ServiceEntry?

    private var bike: ServiceLog.Bike {
        .init(model: bikeModel, year: bikeYear, vin: shareVIN ? savedVIN : "")
    }

    var body: some View {
        List {
            if log.entries.isEmpty {
                Section {
                    Text("Nothing recorded yet. Tap + to add a service, repair or software update.")
                        .foregroundStyle(.secondary)
                } footer: {
                    Text("Service history stays on this phone. You can share it as text or as a spreadsheet, for example when you sell the bike.")
                }
            } else {
                Section {
                    ForEach(log.entries) { e in
                        Button { editing = e } label: { row(e) }
                    }
                    .onDelete { idx in log.delete(Set(idx.map { log.entries[$0].id })) }
                }
                if !savedVIN.isEmpty {
                    Section {
                        Toggle("Include the VIN when sharing", isOn: $shareVIN)
                    }
                }
            }
        }
        .navigationTitle("Service history")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if !log.entries.isEmpty {
                    Menu {
                        ShareLink("Share as text", item: ServiceLog.text(log.entries, bike: bike, miles: useMiles))
                        ShareLink("Share as spreadsheet (CSV)", item: ServiceCSV(text: ServiceLog.csv(log.entries, miles: useMiles)),
                                  preview: SharePreview("Service history"))
                    } label: {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                }
                Button {
                    var e = ServiceEntry()
                    e.km = AppModel.shared.signals.value(for: .odometer)
                    editing = e
                } label: {
                    Label("Add", systemImage: "plus")
                }
            }
        }
        .sheet(item: $editing) { e in
            ServiceEntryEditor(entry: e, isNew: !log.entries.contains { $0.id == e.id })
        }
    }

    private func row(_ e: ServiceEntry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(e.kind).font(.headline).foregroundStyle(Color.primary)
                Spacer()
                Text(e.date, format: .dateTime.day().month().year()).foregroundStyle(.secondary)
            }
            let detail = [ServiceLog.distance(e.km, miles: useMiles), e.by].filter { !$0.isEmpty }.joined(separator: " · ")
            if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
            if !e.notes.isEmpty { Text(e.notes).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
        }
        .padding(.vertical, 2)
    }
}

private struct ServiceEntryEditor: View {
    @State var entry: ServiceEntry
    let isNew: Bool
    @Environment(\.dismiss) private var dismiss
    @AppStorage("useMiles") private var useMiles = false
    @State private var odoText = ""
    @State private var confirmDelete = false

    private var unit: String { useMiles ? "mi" : "km" }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Service", selection: $entry.kind) {
                        ForEach(ServiceLog.kinds, id: \.self) { Text($0) }
                    }
                    DatePicker("Date", selection: $entry.date, in: ...Date(), displayedComponents: .date)
                    HStack {
                        Text("Odometer")
                        TextField(unit, text: $odoText).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        Text(unit).foregroundStyle(.secondary)
                    }
                    if let odo = AppModel.shared.signals.value(for: .odometer) {
                        Button("Use the bike's odometer") {
                            odoText = String(format: "%.0f", useMiles ? odo / 1.609344 : odo)
                        }
                    }
                    TextField("Done by (dealer or yourself)", text: $entry.by)
                }
                Section("Notes") {
                    TextField("Parts, costs, anything worth keeping", text: $entry.notes, axis: .vertical)
                        .lineLimit(3...10)
                }
                if !isNew {
                    Section {
                        Button("Delete", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .navigationTitle(isNew ? "Add service" : "Service")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let v = Double(odoText.replacingOccurrences(of: ",", with: "."))
                        entry.km = v.map { useMiles ? $0 * 1.609344 : $0 }
                        ServiceLog.shared.save(entry)
                        dismiss()
                    }
                }
            }
            .confirmationDialog("Delete this service?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { ServiceLog.shared.delete([entry.id]); dismiss() }
            }
            .onAppear {
                if let km = entry.km { odoText = String(format: "%.0f", useMiles ? km / 1.609344 : km) }
            }
        }
    }
}
