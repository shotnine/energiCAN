import SwiftUI

/// Ride-screen page of named distance counters (Trip A/B, chain, tyres…), counted from the
/// bike's odometer. Tap a counter to edit it, long-press to reset it.
struct CountersPage: View {
    @EnvironmentObject var counters: CounterStore
    @EnvironmentObject var signals: SignalStore
    @AppStorage("useMiles") private var useMiles = false
    @State private var editing: OdoCounter?
    @State private var adding = false
    @State private var resetting: OdoCounter?

    var body: some View {
        let odo = signals.value(for: .odometer) ?? counters.lastOdoKm
        ScrollView {
            VStack(spacing: 12) {
                if counters.counters.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                            .font(.system(size: 40)).foregroundStyle(.green)
                        Text("Trip counters").font(.title2.bold())
                        Text("Keep as many named counters as you like: Trip A and B, chain, tyres, service. They count from the bike's odometer, so they keep up even when the app isn't open, and can remind you every so many km.")
                            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .padding(.vertical, 30)
                }
                ForEach(counters.counters) { c in
                    card(c, odo: odo)
                        .onTapGesture { editing = c }
                        .onLongPressGesture { resetting = c }
                }
                Button {
                    adding = true
                } label: {
                    Label("Add counter", systemImage: "plus.circle.fill")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.bordered)
                if !counters.counters.isEmpty {
                    Text("Tap to edit · hold to reset").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .sheet(isPresented: $adding) { CounterEditor(counter: nil) }
        .sheet(item: $editing) { CounterEditor(counter: $0) }
        .confirmationDialog("Reset \(resetting?.name ?? "")?", isPresented: Binding(
            get: { resetting != nil }, set: { if !$0 { resetting = nil } }
        ), titleVisibility: .visible, presenting: resetting) { c in
            Button("Reset to 0", role: .destructive) { counters.set(c.id, toKm: 0) }
        }
    }

    private func card(_ c: OdoCounter, odo: Double?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(c.name).font(.headline)
                if let next = c.toNextReminder(odo) {
                    Label("Reminder in \(dist(next, decimals: 0))", systemImage: "bell")
                        .font(.caption).foregroundStyle(next < c.remindEveryKm * 0.05 ? .orange : .secondary)
                }
            }
            Spacer()
            Text(c.distance(odo).map { dist($0, decimals: $0 < 1000 ? 1 : 0) } ?? "–")
                .font(.system(size: 34, weight: .heavy, design: .rounded).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(16)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Tap to edit, hold to reset")
    }

    private func dist(_ km: Double, decimals: Int) -> String {
        let v = useMiles ? km / 1.609344 : km
        return String(format: "%.\(decimals)f %@", v, useMiles ? "mi" : "km")
    }
}

private struct CounterEditor: View {
    let counter: OdoCounter?
    @EnvironmentObject var counters: CounterStore
    @EnvironmentObject var signals: SignalStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("useMiles") private var useMiles = false
    @State private var name = ""
    @State private var distance = ""
    @State private var remind = false
    @State private var every = ""
    @State private var confirmDelete = false

    private var unit: String { useMiles ? "mi" : "km" }
    private func toKm(_ s: String) -> Double? {
        Double(s.replacingOccurrences(of: ",", with: ".")).map { useMiles ? $0 * 1.609344 : $0 }
    }
    private func fromKm(_ km: Double) -> String {
        String(format: "%.1f", useMiles ? km / 1.609344 : km)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("e.g. Rear tyre", text: $name)
                    if counter == nil {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(OdoCounter.suggestions, id: \.self) { s in
                                    Button(s) { name = s }.buttonStyle(.bordered).font(.footnote)
                                }
                            }
                        }
                    }
                }
                Section {
                    HStack {
                        TextField("0", text: $distance).keyboardType(.decimalPad)
                        Text(unit).foregroundStyle(.secondary)
                    }
                } header: {
                    Text(counter == nil ? "Already done" : "Distance")
                } footer: {
                    Text(counter == nil ? "For a part that's already been used, enter its distance so far. Leave 0 to start fresh." : "Change this to correct the counter.")
                }
                Section {
                    Toggle("Remind me", isOn: $remind)
                    if remind {
                        HStack {
                            Text("Every")
                            TextField("1000", text: $every).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                            Text(unit).foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text("A notification and a note on the ride screen each time the counter passes a multiple of this distance.")
                }
                if counter != nil {
                    Section {
                        Button("Delete counter", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .navigationTitle(counter == nil ? "New counter" : "Edit counter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .confirmationDialog("Delete \(counter?.name ?? "")?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let c = counter { counters.delete(c.id) }
                    dismiss()
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard let c = counter else { distance = "0"; every = useMiles ? "600" : "1000"; return }
        name = c.name
        let odo = signals.value(for: .odometer) ?? counters.lastOdoKm
        distance = fromKm(c.distance(odo) ?? 0)
        remind = c.remindEveryKm > 0
        every = c.remindEveryKm > 0 ? String(format: "%.0f", useMiles ? c.remindEveryKm / 1.609344 : c.remindEveryKm)
                                    : (useMiles ? "600" : "1000")
    }

    private func save() {
        let n = name.trimmingCharacters(in: .whitespaces)
        let km = max(0, toKm(distance) ?? 0)
        let interval = remind ? max(0, toKm(every) ?? 0) : 0
        if var c = counter {
            let odo = signals.value(for: .odometer) ?? counters.lastOdoKm
            let distChanged = abs((c.distance(odo) ?? 0) - km) > 0.05
            c.name = n
            c.remindEveryKm = interval
            counters.update(c)
            if distChanged { counters.set(c.id, toKm: km) }
        } else {
            counters.add(name: n, alreadyKm: km, remindEveryKm: interval)
        }
        dismiss()
    }
}
