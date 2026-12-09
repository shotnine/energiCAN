import SwiftUI

/// Shared planner settings, stored between launches.
private struct PlannerSettings {
    @AppStorage("planner.hours") var hours = 12.0
    @AppStorage("planner.final") var finalPct = 100
    @AppStorage("planner.balance") var addBalanceHour = true
    @AppStorage("planner.slowDown") var slowDown = true
    @AppStorage("planner.capacity") var capacityKWh = 21.5
    @AppStorage(ChargePlanner.chargeEnergyKey) var chargeKWh = ChargePlanner.defaultChargeKWh
    @AppStorage("planner.mains") var mainsVolts = 230.0
    @AppStorage("planner.mode") var modeRaw = ChargePlanner.Mode.ac.rawValue
}

@MainActor
private func plannerInput(
    _ settings: PlannerSettings, charging: ChargeController, signals: SignalStore
) -> ChargePlanner.Input? {
    guard let soc = signals.value(for: .soc) else { return nil }
    let mode: ChargePlanner.Mode = charging.state.session == .dc ? .dc
        : charging.state.session == .ac ? .ac
        : ChargePlanner.Mode(rawValue: settings.modeRaw) ?? .ac
    return ChargePlanner.Input(
        mode: mode,
        socPct: soc,
        slowAtPct: Double(charging.plan.triggerPct),
        slowDown: settings.slowDown,
        finalPct: Double(settings.finalPct),
        capacityKWh: settings.chargeKWh,
        mainsVolts: signals.value(for: .mainsVoltage).flatMap { $0 > 80 ? $0 : nil } ?? settings.mainsVolts,
        packVolts: signals.value(for: .packVoltage) ?? 330,
        slowAmps: mode == .ac ? charging.plan.acAmps : charging.plan.dcAmps,
        maxAmps: mode == .ac ? charging.acCeiling : (charging.dcCeiling ?? 75),
        balanceHours: settings.addBalanceHour ? 1 : 0,
        availableHours: settings.hours
    )
}

private func clock(_ hoursFromNow: Double) -> String {
    guard hoursFromNow.isFinite else { return "—" }
    return Date().addingTimeInterval(hoursFromNow * 3600).formatted(date: .omitted, time: .shortened)
}

/// Summary card on the Charge view.
struct PlannerCard: View {
    @EnvironmentObject var charging: ChargeController
    @EnvironmentObject var signals: SignalStore
    private let settings = PlannerSettings()

    var body: some View {
        NavigationLink {
            ChargePlannerView()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "clock.badge.checkmark").font(.title2).foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Charge planner").font(.headline).foregroundStyle(.primary)
                    Text(summary).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .padding()
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
    }

    private var summary: String {
        guard let input = plannerInput(settings, charging: charging, signals: signals) else {
            return "Finish a charge by a set time."
        }
        let r = ChargePlanner.plan(input)
        let goal = "\(settings.finalPct) % by \(clock(settings.hours))"
        if !r.feasible { return "\(goal): not possible, earliest \(clock(r.earliestHours))" }
        if let a = r.fastAmps { return "\(goal): start at \(a) A" }
        return settings.slowDown ? "\(goal): slow stage only" : "\(goal): already there"
    }
}

struct ChargePlannerView: View {
    @EnvironmentObject var charging: ChargeController
    @EnvironmentObject var signals: SignalStore
    @EnvironmentObject var transport: BLETransport

    @AppStorage("planner.hours") private var hours = 12.0
    @AppStorage("planner.final") private var finalPct = 100
    @AppStorage("planner.balance") private var addBalanceHour = true
    @AppStorage("planner.slowDown") private var slowDown = true
    @AppStorage("planner.capacity") private var capacityKWh = 21.5
    @AppStorage(ChargePlanner.chargeEnergyKey) private var chargeKWh = ChargePlanner.defaultChargeKWh
    @AppStorage("planner.mains") private var mainsVolts = 230.0
    @AppStorage("planner.mode") private var modeRaw = ChargePlanner.Mode.ac.rawValue
    @State private var confirmApply = false

    var body: some View {
        let input = plannerInput(PlannerSettings(), charging: charging, signals: signals)
        let result = input.map(ChargePlanner.plan)
        Form {
            Section("Goal") {
                Stepper(value: $finalPct, in: 50...100, step: 5) {
                    LabeledContent("Charge to", value: "\(finalPct) %")
                }
                Stepper(value: $hours, in: 0.5...24, step: 0.5) {
                    LabeledContent("Finish in", value: "\(ChargePlanner.format(hours: hours)) · \(clock(hours))")
                }
                Toggle("Add 1 h for cell balancing", isOn: $addBalanceHour)
            }

            Section {
                Toggle("Slow down near the top", isOn: $slowDown)
                if slowDown {
                Stepper(value: $charging.plan.triggerPct, in: 50...95, step: 5) {
                    LabeledContent("Slow down at", value: "\(charging.plan.triggerPct) %")
                }
                if (input?.mode ?? .ac) == .ac {
                    Stepper(value: $charging.plan.acAmps, in: 1...charging.acCeiling) {
                        LabeledContent("Slow AC current", value: "\(charging.plan.acAmps) A")
                    }
                } else {
                    Stepper(value: $charging.plan.dcAmps, in: 5...max(5, charging.dcCeiling ?? 75), step: 5) {
                        LabeledContent("Slow DC current", value: "\(charging.plan.dcAmps) A")
                    }
                }
                }
            } header: {
                Text("Stages")
            } footer: {
                Text(slowDown
                     ? "The planner picks the lowest stage-1 current that still finishes on time. These settings are shared with Balance assist."
                     : "One stage at the lowest current that still finishes on time. Applying the plan turns Balance assist off.")
            }

            Section {
                if charging.state.session == .ac || charging.state.session == .dc {
                    LabeledContent("Charger", value: charging.state.session.label)
                } else {
                    Picker("Charger", selection: $modeRaw) {
                        Text("AC").tag(ChargePlanner.Mode.ac.rawValue)
                        Text("DC").tag(ChargePlanner.Mode.dc.rawValue)
                    }
                }
                Stepper(value: $capacityKWh, in: 5...40, step: 0.5) {
                    LabeledContent("Battery capacity", value: String(format: "%.1f kWh", capacityKWh))
                }
                if let est = bikeCapacityEstimate, abs(est - capacityKWh) >= 0.1 {
                    Button(String(format: "Use the bike's estimate (%.1f kWh)", est)) {
                        capacityKWh = (est * 2).rounded() / 2
                    }
                }
                Stepper(value: $chargeKWh, in: 5...40, step: 0.1) {
                    LabeledContent("Charge energy (0–100 %)", value: String(format: "%.1f kWh", chargeKWh))
                }
                if (input?.mode ?? .ac) == .ac {
                    if let v = signals.value(for: .mainsVoltage), v > 80 {
                        LabeledContent("Mains voltage", value: String(format: "%.0f V (measured)", v))
                    } else {
                        Stepper(value: $mainsVolts, in: 100...250, step: 10) {
                            LabeledContent("Mains voltage", value: String(format: "%.0f V", mainsVolts))
                        }
                    }
                }
            } header: {
                Text("Battery and supply")
            } footer: {
                Text("Battery capacity is used for range. Charge energy is what a full 0–100 % charge puts into the pack, about 19.9 kWh measured on real charges; it sets the charge time here and on the Charge screen. AC current is measured at the wall (about 90 % reaches the pack); DC current is measured at the pack. Real charging slows a little near 100 %, so leave some margin.")
            }

            if let input, let r = result {
                Section("Plan") {
                    if let fast = r.fastAmps {
                        stageRow(
                            title: String(format: "%.0f %% → %.0f %%", input.socPct, slowDown ? input.slowAtPct : Double(finalPct)),
                            detail: String(format: "%d A · %.1f kW", fast, r.fastKW),
                            hours: r.fastHours, endsIn: r.fastHours
                        )
                    }
                    if slowDown {
                        stageRow(
                            title: String(format: "%.0f %% → %d %%", max(input.socPct, input.slowAtPct), finalPct),
                            detail: String(format: "%d A · %.1f kW", input.slowAmps, r.slowKW),
                            hours: r.slowHours, endsIn: r.fastHours + r.slowHours
                        )
                    }
                    if r.balanceHours > 0 {
                        stageRow(title: "Balancing", detail: "extra time at the top",
                                 hours: r.balanceHours, endsIn: r.totalHours)
                    }
                    LabeledContent("Total") {
                        Text("\(ChargePlanner.format(hours: r.totalHours)) · done \(clock(r.totalHours))").bold()
                    }
                    if r.feasible {
                        Label("Finishes in time", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Label("Can't finish in \(ChargePlanner.format(hours: hours)). The earliest finish at full current is \(clock(r.earliestHours)) (\(ChargePlanner.format(hours: r.earliestHours))).",
                              systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }

                Section {
                    Button {
                        confirmApply = true
                    } label: {
                        Label("Apply plan to the bike", systemImage: "bolt.badge.checkmark").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canApply(input) || charging.busy)
                    if let status = charging.status {
                        Text(status).font(.footnote).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text(applyFooter(input))
                }
                .confirmationDialog("Apply this charge plan?", isPresented: $confirmApply, titleVisibility: .visible) {
                    Button("Send to bike") { Task { await apply(input, r) } }
                } message: {
                    Text(applySummary(input, r))
                }
            } else {
                Section {
                    Text("Go live with the dongle, or start the demo, to plan from the bike's current charge.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Charge planner")
    }

    // MARK: - Helpers

    private var bikeCapacityEstimate: Double? {
        guard let e = signals.value(for: .residualEnergy), let soc = signals.value(for: .soc), soc >= 10 else { return nil }
        return e / (soc / 100)
    }

    private func canApply(_ input: ChargePlanner.Input) -> Bool {
        let linkUp = transport.isReady || charging.demoMode
        let sessionMatches = (input.mode == .ac && charging.state.session == .ac)
            || (input.mode == .dc && charging.state.session == .dc)
        return linkUp && charging.controlsAvailable && sessionMatches
    }

    private func applyFooter(_ input: ChargePlanner.Input) -> String {
        if !charging.controlsAvailable { return "Turn on charging controls in Settings to apply a plan." }
        if !canApply(input) { return "Plug in and go live to apply the plan. You can still use it as a calculator." }
        return slowDown
            ? "Sets the stage-1 current now, turns on Balance assist for the slow stage, and sets the bike's charge limit."
            : "Sets the charge current now and the bike's charge limit."
    }

    private func applySummary(_ input: ChargePlanner.Input, _ r: ChargePlanner.Result) -> String {
        var lines: [String] = []
        if let a = r.fastAmps { lines.append("Set the \(input.mode.rawValue.uppercased()) current to \(a) A now.") }
        if slowDown {
            lines.append("At \(Int(input.slowAtPct)) %, lower it to \(input.slowAmps) A (Balance assist).")
        } else if charging.plan.enabled {
            lines.append("Turn Balance assist off.")
        }
        lines.append("Set the charge limit to \(finalPct) %.")
        return lines.joined(separator: "\n")
    }

    private func apply(_ input: ChargePlanner.Input, _ r: ChargePlanner.Result) async {
        let dc = input.mode == .dc
        if let a = r.fastAmps {
            let ok = await charging.setCurrent(dc: dc, amps: a)
            guard ok || charging.demoMode else { return }
        }
        charging.plan.enabled = slowDown
        if charging.state.socLimitPct != finalPct {
            await charging.setSocLimit(finalPct, stationary: true)
        }
    }

    private func stageRow(title: String, detail: String, hours: Double, endsIn: Double) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.monospacedDigit())
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(ChargePlanner.format(hours: hours)).font(.body.monospacedDigit()).bold()
                Text("until \(clock(endsIn))").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
