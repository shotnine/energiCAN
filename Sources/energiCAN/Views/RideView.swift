import SwiftUI

struct RideView: View {
    /// Pushed from Settings rather than shown as its own tab.
    var embedded = false
    @EnvironmentObject var rides: RideTracker
    /// Only read when a ride starts or ends, so not observed (it changes with every refresh).
    private var signals: SignalStore { AppModel.shared.signals }
    @AppStorage("useMiles") private var useMiles = false

    var body: some View {
        NavRoot(embedded: embedded) {
            List {
                Section {
                    if let ride = rides.active {
                        ActiveRideCard(ride: ride)
                        Button(role: .destructive) {
                            rides.stop(soc: signals.value(for: .soc))
                        } label: {
                            Label("Finish ride", systemImage: "flag.checkered").frame(maxWidth: .infinity)
                        }
                    } else {
                        Button {
                            rides.start(soc: signals.value(for: .soc))
                        } label: {
                            Label("Start ride", systemImage: "play.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .listRowBackground(Color.clear)
                    }
                } footer: {
                    Text("Distance and speed come from GPS. Energy and battery use need power (or voltage and current) and charge level mapped as signals, with the dashboard live. GPS keeps recording with another app on screen (iOS shows the blue location pill).")
                }

                if !rides.history.isEmpty {
                    Section("History") {
                        ForEach(rides.history) { ride in
                            NavigationLink(value: ride) { RideRow(ride: ride) }
                        }
                        .onDelete { rides.delete(at: $0) }
                    }
                    Section("Totals") {
                        let km = rides.history.reduce(0) { $0 + $1.distanceKm }
                        let kwh = rides.history.compactMap(\.energyKWh).reduce(0, +)
                        LabeledContent("Rides", value: "\(rides.history.count)")
                        LabeledContent("Distance", value: Units.distance(km, miles: useMiles))
                        if kwh > 0 {
                            LabeledContent("Energy", value: String(format: "%.1f kWh", kwh))
                        }
                    }
                }
            }
            .navigationTitle("Rides")
            .navigationDestination(for: Ride.self) { RideDetail(ride: $0) }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { ConnectionButton() } }
        }
    }
}

private struct ActiveRideCard: View {
    @EnvironmentObject var rides: RideTracker
    @AppStorage("useMiles") private var useMiles = false
    let ride: Ride

    var body: some View {
        VStack(spacing: 12) {
            Text(Units.speed(rides.liveSpeedKmh, miles: useMiles))
                .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
            Grid(horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    metric("Distance", Units.distance(ride.distanceKm, miles: useMiles))
                    metric("Time", Duration.seconds(ride.duration).formatted(.time(pattern: .hourMinuteSecond)))
                }
                GridRow {
                    metric("Energy", ride.energyKWh.map { String(format: "%.2f kWh", $0) } ?? "–")
                    metric("Efficiency", ride.whPerKm.map { Units.efficiency($0, miles: useMiles) } ?? "–")
                }
                GridRow {
                    metric("Charge used", ride.socUsed.map { String(format: "%.1f %%", $0) } ?? "–")
                    metric("Top speed", Units.speed(ride.maxSpeedKmh, miles: useMiles))
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline.monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct RideRow: View {
    @AppStorage("useMiles") private var useMiles = false
    let ride: Ride

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(ride.start.formatted(date: .abbreviated, time: .shortened))
            HStack(spacing: 10) {
                Text(Units.distance(ride.distanceKm, miles: useMiles))
                Text(Duration.seconds(ride.duration).formatted(.time(pattern: .hourMinute)))
                if let e = ride.whPerKm { Text(Units.efficiency(e, miles: useMiles)) }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }
}

private struct RideDetail: View {
    @AppStorage("useMiles") private var useMiles = false
    let ride: Ride

    var body: some View {
        List {
            LabeledContent("Started", value: ride.start.formatted(date: .abbreviated, time: .shortened))
            LabeledContent("Duration", value: Duration.seconds(ride.duration).formatted(.time(pattern: .hourMinuteSecond)))
            LabeledContent("Distance", value: Units.distance(ride.distanceKm, miles: useMiles))
            LabeledContent("Average moving speed", value: ride.plausibleAvgMovingSpeedKmh.map { Units.speed($0, miles: useMiles) } ?? "–")
            LabeledContent("Top speed", value: Units.speed(ride.maxSpeedKmh, miles: useMiles))
            if let e = ride.energyKWh { LabeledContent("Net energy", value: String(format: "%.2f kWh", e)) }
            if let r = ride.regenKWh { LabeledContent("Regenerated", value: String(format: "%.2f kWh", r)) }
            if let w = ride.whPerKm { LabeledContent("Efficiency", value: Units.efficiency(w, miles: useMiles)) }
            if let a = ride.socStart, let b = ride.socEnd {
                LabeledContent("Charge", value: String(format: "%.0f %% → %.0f %%", a, b))
            }
        }
        .navigationTitle("Ride")
    }
}
